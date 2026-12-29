// The Jeerovan website keeps its own v1 Worker.
import {siteResponse} from './site.mjs'

const lifetime = 300_000
const negotiation = 40_000
const maxNegotiation = 90_000
const minute = 60_000
const setup = 30_000
const deny = status => new Response(null, {status})
const random = bytes => btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(bytes))))
  .replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '')

// One coordinator for all locations. No address, QR credential or SDP in storage.
function admission(env, action, body) {
  return env.ADMISSION.getByName('v2').fetch(new Request('https://internal/'+action,
    {method:'POST',body:JSON.stringify(body)}))
}

export class Admission {
  constructor(ctx) {
    this.storage = ctx.storage
    this.sql = ctx.storage.sql
    this.sql.exec(`CREATE TABLE IF NOT EXISTS attempts (
      id TEXT PRIMARY KEY, client TEXT, kind TEXT, at INTEGER, pending INTEGER)`)
    this.sql.exec('CREATE INDEX IF NOT EXISTS recent ON attempts(kind,at)')
    this.sql.exec('CREATE INDEX IF NOT EXISTS waiting ON attempts(client,kind,pending)')
  }
  now() { return Date.now() }

  async fetch(request) {
    const {id,client,lease} = await request.json()
    const kind = new URL(request.url).pathname.slice(1)
    if (kind === 'complete') {
      this.sql.exec('UPDATE attempts SET pending=0 WHERE id IN (?,?)',id,lease??id)
      return new Response(null,{status:204})
    }
    const alarm = await this.storage.getAlarm()
    const now = this.now()
    // No await between checking and reserving. Count in-flight joins as
    // unsuccessful until the room accepts, including concurrent attempts.
    const create = kind==='create'
    const {total,own} = this.sql.exec(`SELECT count(*) AS total, sum(client=?) AS own
      FROM attempts WHERE kind=? AND at>?`,client,kind,now-minute).one()
    if (total>=300 || own>=(create?12:30)) return deny(429)
    const {pending} = this.sql.exec(`SELECT count(*) AS pending FROM attempts
      WHERE client=? AND kind=? AND pending>?`,client,kind,now).one()
    if (pending>=(create?6:8)) return deny(429)
    // A code-capable host supplies its own opaque room ID. Never replace a
    // reservation or release the first host's slot on a duplicate create.
    if (create && this.sql.exec('SELECT count(*) AS n FROM attempts WHERE id=?',id).one().n) return deny(409)
    const until = now+(create?setup+lifetime:minute)
    this.sql.exec('INSERT INTO attempts VALUES(?,?,?,?,?)',id,client,kind,now,until)
    if (alarm===null) await this.storage.setAlarm(now+minute)
    return new Response(null,{status:204,headers:{'X-Until':String(until)}})
  }

  async alarm() {
    const now = this.now()
    this.sql.exec('DELETE FROM attempts WHERE at<=? AND pending<=?',now-minute,now)
    if (this.sql.exec('SELECT count(*) AS n FROM attempts').one().n) {
      await this.storage.setAlarm(now+minute)
    }
  }
}

export default {
  async fetch(request, env, ctx) {
    const {pathname, search} = new URL(request.url)
    if (!request.headers.has('Upgrade') && (request.method === 'GET' || request.method === 'HEAD')) {
      const page = siteResponse(pathname, request.method)
      if (page) return page
    }
    if (request.headers.has('Origin')) return deny(403)
    if (search || request.method !== 'GET' ||
        request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return deny(400)
    const create = pathname === '/v2/create'
    if (!create && pathname !== '/v2/join') return deny(404)
    const code = request.headers.get('X-UFT-Code')
    const auth = request.headers.get('Authorization') ?? ''
    const key = request.headers.get('CF-Connecting-IP') || 'local'
    if (!(await env.CLIENTS.limit({key})).success ||
        !(await env.TRAFFIC.limit({key:pathname})).success) return deny(429)
    if (create && auth) return deny(400)
    if (code !== null && (!create || !/^[\w-]{22}\.[\w-]{32}$/.test(code))) return deny(400)
    const room = create ? (code?.slice(0,22) ?? random(16)) : request.headers.get('X-UFT-Room')
    const lease = room?.length===22 ? env.ADMISSION.idFromName('room:'+room).toString() : undefined
    const id = create ? lease : random(16)
    const client = env.ADMISSION.idFromName('client:'+key).toString()
    const permit = await admission(env,create?'create':'join',{id,client})
    if (permit.status!==204) return deny(permit.status)
    if (!create && (!room || !/^[\w-]{22}$/.test(room) ||
        !/^Bearer [\w-]{32}$/.test(auth))) return deny(400)
    // The typed code and the independent keys for signing never leave the apps.
    const headers = {Upgrade:'websocket', 'X-UFT-Room':room, Authorization:auth}
    if (create) {
      if (code) headers['X-Code-Join'] = code.slice(23)
      headers['X-Lease'] = id
      headers['X-Until'] = permit.headers.get('X-Until')
    }
    const response = await env.ROOMS.getByName(room).fetch(new Request(request.url, {headers}))
    if (create ? response.status!==101 : response.status===101) {
      const update = admission(env,'complete',{id,lease})
      if (ctx) ctx.waitUntil(update)
      else await update
    }
    return response
  },
}

function directCandidate(value) {
  return typeof value==='string' && value.length<=1024 && !/[^\x20-\x7e]/.test(value) &&
    /^candidate:\S+ 1 (udp|tcp) \d+ \S+ \d+ typ (host|srflx|prflx)( .+)?$/i.test(value) &&
    !/\btyp\s+relay\b/i.test(value)
}

function descriptionCount(sdp) {
  if (typeof sdp!=='string' || sdp.length>15000 || !sdp.startsWith('v=0\r\n') ||
      !/^m=application \d+ UDP\/DTLS\/SCTP webrtc-datachannel\r?$/m.test(sdp) ||
      sdp.match(/^m=/gm)?.length!==1 ||
      !/^a=fingerprint:sha-256 (?:[a-f\d]{2}:){31}[a-f\d]{2}\r?$/im.test(sdp) ||
      /\btyp\s+relay\b/i.test(sdp)) return -1
  let count = 0
  for (const line of sdp.split(/\r?\n/)) {
    if (line && !/^[a-z]=[\x20-\x7e]+$/.test(line)) return -1
    if (line.startsWith('a=candidate:') &&
        (!directCandidate(line.slice(2)) || ++count>64)) return -1
  }
  return count
}

export class Room {
  constructor(ctx,env) { this.ctx = ctx; this.env = env }
  now() { return Date.now() }

  async fetch(request) {
    const create = new URL(request.url).pathname === '/v2/create'
    const peers = this.ctx.getWebSockets()
    const host = peers[0]
    const state = host?.deserializeAttachment()
    const auth = request.headers.get('Authorization')
    const byCode = !!state?.codeJoin && auth === 'Bearer '+state.codeJoin
    if (create ? peers.length !== 0 :
        peers.length !== 1 || state.step !== 'waiting' || state.until <= this.now() ||
        (!byCode && auth !== 'Bearer '+state.join)) return deny(404)
    const until = this.now() + (create ? lifetime : negotiation)
    if (create && until>Number(request.headers.get('X-Until'))) return deny(503)
    const [client, socket] = Object.values(new WebSocketPair())
    this.ctx.acceptWebSocket(socket)
    if (create) {
      const join = random(24)
      const codeJoin = request.headers.get('X-Code-Join')
      socket.serializeAttachment({step:'waiting', until, join, codeJoin, lease:request.headers.get('X-Lease')})
      socket.send(JSON.stringify({type:'invite',room:request.headers.get('X-UFT-Room'),join,
        ...(codeJoin ? {code:true} : {})}))
    } else {
      const deadline = until-negotiation+maxNegotiation
      host.serializeAttachment({step:'offer', until, deadline, count:0})
      socket.serializeAttachment({step:'paired', until, deadline, count:0})
      socket.send('{"type":"joined"}')
      host.send(byCode ? '{"type":"paired","code":true}' : '{"type":"paired"}')
    }
    await this.ctx.storage.setAlarm(until)
    return new Response(null,{status:101,webSocket:client})
  }

  webSocketMessage(socket, data) {
    const state = socket.deserializeAttachment()
    if (state.until <= this.now()) return this.finish(4408)
    const peer = this.ctx.getWebSockets().find(item=>item!==socket)
    if (!peer || typeof data !== 'string' || data.length > 16384 ||
        new TextEncoder().encode(data).length > 16384) return this.finish(4400)
    let message
    try { message = JSON.parse(data) } catch { return this.finish(4400) }
    const {type,sig,sdp,candidate} = message ?? {}
    const other = peer.deserializeAttachment()
    if (type === 'ready' && Object.keys(message).length === 1 && state.step === 'active') {
      if (other.step === 'ready') return this.finish(1000)
      socket.serializeAttachment({...state,step:'ready'})
      return
    }
    if (typeof sig !== 'string' || !/^[\w-]{43}=$/.test(sig) ||
        Object.keys(message).length !== 3) return this.finish(4400)
    if (type === 'ice' && ['sent','active','ready'].includes(state.step) &&
        ++state.count <= 64 && directCandidate(candidate)) {
      peer.send(JSON.stringify({type,sig,candidate}))
    } else if (type === state.step && (type === 'offer' || type === 'answer')) {
      state.count = descriptionCount(sdp)
      if (state.count<0) return this.finish(4400)
      state.step = type === 'offer' ? 'sent' : 'active'
      other.step = type === 'offer' ? 'answer' : 'active'
      peer.send(JSON.stringify({type,sdp,sig}))
    } else {
      return this.finish(4400)
    }
    // Each description and the first direct candidate per side are milestones.
    // The existing alarm rechecks the attachment, even after hibernation.
    if (state.deadline && (type!=='ice' || !state.trickled)) {
      if (type==='ice') state.trickled = true
      state.until = other.until = Math.min(state.deadline,this.now()+negotiation)
    }
    peer.serializeAttachment(other)
    socket.serializeAttachment(state)
  }

  webSocketClose(socket) {
    return this.finish(socket.deserializeAttachment()?.step === 'ready' ? 1000 : 4401,socket)
  }
  webSocketError(socket) { return this.finish(4401,socket) }
  alarm() {
    // An obsolete waiting alarm can fire just after the join transaction.
    const until = this.ctx.getWebSockets()[0]?.deserializeAttachment().until
    if (until > this.now()) return this.ctx.storage.setAlarm(until)
    return this.finish(4408)
  }
  async finish(code,closing) {
    let lease = closing?.deserializeAttachment()?.lease
    for (const socket of this.ctx.getWebSockets()) {
      lease ??= socket.deserializeAttachment()?.lease
      socket.serializeAttachment({step:'closed'})
      socket.close(code)
    }
    await this.ctx.storage.deleteAlarm()
    if (lease) await admission(this.env,'complete',{id:lease})
  }
}
