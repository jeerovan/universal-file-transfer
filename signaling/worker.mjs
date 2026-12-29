// Native signaling only. The Jeerovan website keeps its own v1 Worker.
const lifetime = 300_000
const negotiation = 40_000
const deny = status => new Response(null, {status})
const random = bytes => btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(bytes))))
  .replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '')

export default {
  async fetch(request, env) {
    const {pathname, search} = new URL(request.url)
    if (request.headers.has('Origin')) return deny(403)
    if (search || request.method !== 'GET' ||
        request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return deny(400)
    const create = pathname === '/v2/create'
    if (!create && pathname !== '/v2/join') return deny(404)
    const room = create ? random(16) : request.headers.get('X-UFT-Room')
    const auth = request.headers.get('Authorization') ?? ''
    if (!room || !/^[\w-]{22}$/.test(room) ||
        (create ? auth : !/^Bearer [\w-]{32}$/.test(auth))) return deny(400)
    const key = request.headers.get('CF-Connecting-IP') || 'local'
    if (!(await env.CLIENTS.limit({key})).success ||
        !(await env.TRAFFIC.limit({key:'rooms'})).success) return deny(429)
    // Forward no client-supplied metadata except an opaque join capability.
    const headers = {Upgrade:'websocket', 'X-UFT-Room':room, Authorization:auth}
    return env.ROOMS.getByName(room).fetch(new Request(request.url, {headers}))
  },
}

function validDescription(sdp) {
  return typeof sdp === 'string' && sdp.startsWith('v=0\r\n') &&
    /^m=application \d+ UDP\/DTLS\/SCTP webrtc-datachannel\r?$/m.test(sdp) &&
    sdp.match(/^m=/gm)?.length === 1 &&
    /^a=fingerprint:sha-256 (?:[a-f\d]{2}:){31}[a-f\d]{2}\r?$/im.test(sdp) &&
    !/\btyp\s+relay\b/i.test(sdp)
}

export class Room {
  constructor(ctx) { this.ctx = ctx }
  now() { return Date.now() }

  async fetch(request) {
    const create = new URL(request.url).pathname === '/v2/create'
    const peers = this.ctx.getWebSockets()
    const host = peers[0]
    const state = host?.deserializeAttachment()
    if (create ? peers.length !== 0 :
        peers.length !== 1 || state.step !== 'waiting' || state.until <= this.now() ||
        request.headers.get('Authorization') !== 'Bearer '+state.join) return deny(404)
    const [client, socket] = Object.values(new WebSocketPair())
    this.ctx.acceptWebSocket(socket)
    const until = this.now() + (create ? lifetime : negotiation)
    if (create) {
      const join = random(24)
      socket.serializeAttachment({step:'waiting', until, join})
      socket.send(JSON.stringify({type:'invite',room:request.headers.get('X-UFT-Room'),join}))
    } else {
      host.serializeAttachment({step:'offer', until, count:0})
      socket.serializeAttachment({step:'paired', until, count:0})
      socket.send('{"type":"joined"}')
      host.send('{"type":"paired"}')
    }
    await this.ctx.storage.setAlarm(until)
    return new Response(null,{status:101,webSocket:client})
  }

  webSocketMessage(socket, data) {
    const state = socket.deserializeAttachment()
    if (state.until <= this.now()) return this.finish(4408)
    const peer = this.ctx.getWebSockets().find(item=>item!==socket)
    if (!peer || typeof data !== 'string' || data.length > 16384) return this.finish(4400)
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
        ++state.count <= 64 && typeof candidate === 'string' && candidate.length <= 1024 &&
        /^candidate:\S+ 1 (udp|tcp) \d+ \S+ \d+ typ (host|srflx|prflx)( [^\r\n]+)?$/i.test(candidate) &&
        !/\btyp\s+relay\b/i.test(candidate)) {
      peer.send(JSON.stringify({type,sig,candidate}))
    } else if (type === state.step && (type === 'offer' || type === 'answer') &&
               validDescription(sdp)) {
      state.step = type === 'offer' ? 'sent' : 'active'
      other.step = type === 'offer' ? 'answer' : 'active'
      peer.serializeAttachment(other)
      peer.send(JSON.stringify({type,sdp,sig}))
    } else {
      return this.finish(4400)
    }
    socket.serializeAttachment(state)
  }

  webSocketClose(socket) {
    return this.finish(socket.deserializeAttachment()?.step === 'ready' ? 1000 : 4401)
  }
  webSocketError() { return this.finish(4401) }
  alarm() {
    // An obsolete waiting alarm can fire just after the join transaction.
    const until = this.ctx.getWebSockets()[0]?.deserializeAttachment().until
    if (until > this.now()) return this.ctx.storage.setAlarm(until)
    return this.finish(4408)
  }
  finish(code) {
    for (const socket of this.ctx.getWebSockets()) {
      socket.serializeAttachment({step:'closed'})
      socket.close(code)
    }
    return this.ctx.storage.deleteAlarm()
  }
}
