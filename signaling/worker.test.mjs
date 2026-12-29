import {test} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {DatabaseSync} from 'node:sqlite'
import worker, * as signal from './worker.mjs'

// Exercise the actual room class with in-memory Durable Object attachments.
class Socket {
  sent = []
  serializeAttachment(s) { this.data = structuredClone(s) }
  deserializeAttachment() { return structuredClone(this.data) }
  send(s) { this.sent.push(JSON.parse(s)) }
  close(code) { this.code = code }
}
globalThis.WebSocketPair = class { 0 = new Socket(); 1 = new Socket() }
globalThis.Response = class { constructor(body, options) { Object.assign(this, options);this.headers=new Headers(options.headers) } }
const headers = {Upgrade:'websocket','CF-Connecting-IP':'192.0.2.11'}
test('production config isolates native rooms and admission on global-send',()=>{
  const config=JSON.parse(readFileSync(new URL('wrangler.jsonc',import.meta.url),'utf8'))
  assert.equal(config.name,'global-send')
  assert.equal(config.workers_dev,false)
  assert.deepEqual(config.routes,[{pattern:'globalsend.jeero.one',custom_domain:true}])
  assert.equal(config.preview_urls,false)
  assert.equal(config.observability.enabled,false)
  assert.deepEqual(config.migrations.flatMap(m=>m.new_sqlite_classes),['Room','Admission'])
  assert.deepEqual(config.durable_objects.bindings.map(b=>[b.name,b.class_name]),
    [['ROOMS','Room'],['ADMISSION','Admission']])
  assert.deepEqual(config.ratelimits.map(b=>[b.name,b.simple.limit,b.simple.period]),
    [['CLIENTS',60,60],['TRAFFIC',300,60]])
  assert.equal(new Set(config.ratelimits.map(b=>b.namespace_id)).size,2)
})
function api() {
  let clock = 10000
  const db = new DatabaseSync(':memory:')
  const storage = {
    sql: {exec(query,...args) {
      const rows = db.prepare(query).all(...args)
      return {one:()=>{assert.equal(rows.length,1);return rows[0]}}
    }},
    async setAlarm(at) { storage.alarm = at },
    async getAlarm() { return storage.alarm ?? null },
  }
  let gate
  const rooms = new Map()
  const env = {
    ADMISSION: {
      idFromName:key=>'opaque:'+key,
      getByName(key) {
        assert.equal(key,'v2')
        gate ??= new signal.Admission({storage})
        gate.now = () => clock
        return gate
      },
    },
    ROOMS: {getByName(id) {
      if (!rooms.has(id)) rooms.set(id, makeRoom())
      return rooms.get(id)
    }},
    CLIENTS: {limit: async () => ({success: true})},
    TRAFFIC: {limit: async () => ({success: true})},
  }
  function makeRoom() {
    const sockets = []
    const state = {
      storage: {
        async setAlarm(at) { state.until = at },
        async deleteAlarm() { delete state.until },
      },
      getWebSockets: () => sockets.filter(s => !s.code),
      acceptWebSocket: s => sockets.push(s),
    }
    const room = new signal.Room(state,env)
    room.now = () => clock
    room.sockets = sockets
    return room
  }
  const first = () => rooms.values().next().value
  const request = (path, extra={}) => worker.fetch(new Request('https://signal.invalid'+path,{headers:{...headers,...extra}}), env)
  const join = (invite=first().sockets[0].sent[0],extra={}) => request('/v2/join',{'X-UFT-Room':invite.room,Authorization:'Bearer '+invite.join,...extra})
  const send = (i, msg) => first().webSocketMessage(first().sockets[i],JSON.stringify(msg))
  return {get sockets(){return first().sockets}, get room(){return first()}, get state(){return first().ctx},
    rooms,env,request,join,send,advance:ms=>clock+=ms,restart:()=>gate=undefined,storage}
}
test('one room accepts either its QR or code once, including after hibernation',async()=>{
  for (const useCode of [true,false]) {
    const a=api()
    const room='c'.repeat(22), join='b'.repeat(32)
    const extra={'X-UFT-Code':room+'.'+join}
    assert.equal((await a.request('/v2/create',extra)).status,101)
    const qr=a.sockets[0].sent[0]
    assert.equal(qr.room,room)
    assert.notEqual(qr.join,join)
    assert.equal(qr.code,true)
    assert.equal((await a.request('/v2/create',extra)).status,409)
    assert.equal((await a.join({room,join:'q'.repeat(32)})).status,404)
    assert.equal(a.sockets[0].sent.length,1)
    a.restart()
    const code={room,join}
    assert.equal((await a.join(useCode?code:qr)).status,101)
    assert.deepEqual(a.sockets[0].sent[1],useCode?{type:'paired',code:true}:{type:'paired'})
    assert.equal((await a.join(useCode?qr:code)).status,404)
  }
})

test('opt-in room identifiers are strictly bounded, expire and retain the v2 limits',async()=>{
  const a=api()
  const room='r'.repeat(22), join='t'.repeat(32)
  const value=room+'.'+join
  for (const bad of ['',room, value+'a',value.replace('.',':'),'X.'+join]) {
    assert.equal((await a.request('/v2/create',{'X-UFT-Code':bad})).status,400)
  }
  assert.equal(a.rooms.size,0)
  assert.equal((await a.request('/v2/create',{'X-UFT-Code':value})).status,101)
  a.advance(300_000)
  assert.equal((await a.join({room,join})).status,404)
  const b=api()
  await b.request('/v2/create',{'X-UFT-Code':value})
  for(let i=0;i<8;i++) assert.equal((await b.join({room,join:'w'.repeat(32)})).status,404)
  assert.equal((await b.join({room,join})).status,429)
  assert.equal((await b.join({room,join},{'CF-Connecting-IP':'other'})).status,101)
})

test('failed joins have a separate rolling budget and do not consume the invitation',async()=>{
  const a=api()
  await a.request('/v2/create')
  const invalid={...a.sockets[0].sent[0],join:'z'.repeat(32)}
  for(let i=0;i<8;i++) assert.equal((await a.join(invalid)).status,404)
  assert.equal((await a.join()).status,429)
  assert.equal((await a.request('/v2/create')).status,101)
  a.restart()
  a.advance(59999)
  assert.equal((await a.join()).status,429)
  a.advance(1)
  assert.equal((await a.join()).status,101)
})
const sig='A'.repeat(43)+'='
const sdp='v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 '+Array(32).fill('AA').join(':')+'\r\n'
const candidate='candidate:1 1 UDP 123 192.0.2.1 40000 typ host'
test('edge rejections stop before accounting or opening a room',async()=>{
  const a=api()
  const paths=[]
  a.env.TRAFFIC.limit = async({key})=>{ paths.push(key); return {success:false} }
  assert.equal((await a.request('/v2/create')).status,429)
  assert.equal((await a.request('/v2/join')).status,429)
  assert.deepEqual(paths,['/v2/create','/v2/join'])
  assert.equal(a.rooms.size,0)
  assert.equal(await a.storage.getAlarm(),null)
})
test('a burst at many locations leaves separate capacity for guests',async()=>{
  const a=api()
  const burst=Array.from({length:302},(_,i)=>a.request('/v2/create',address(1+Math.floor(i/2))))
  const results=await Promise.all(burst)
  assert.equal(results.filter(r=>r.status===101).length,300)
  assert.equal(a.rooms.size,300)
  assert.equal((await a.join()).status,101)
})
test('accounting alarm removes expired rows and stops when no reservations remain',async()=>{
  const a=api()
  await a.request('/v2/create')
  await a.request('/v2/join')
  const gate=a.env.ADMISSION.getByName('v2')
  const count=()=>a.storage.sql.exec('SELECT count(*) AS n FROM attempts').one().n
  assert.equal(count(),2)
  a.advance(60000)
  a.storage.alarm=null
  await gate.alarm()
  assert.equal(count(),1)
  assert.ok(a.storage.alarm)
  await a.room.webSocketClose(a.sockets[0])
  a.advance(60000)
  a.storage.alarm=null
  await gate.alarm()
  assert.equal(count(),0)
  assert.equal(await a.storage.getAlarm(),null)
})
test('SDP and trickled direct ICE share a 64 candidate budget per sender',async()=>{
  const a=api()
  await a.request('/v2/create')
  await a.join()
  const inline=sdp+'a='+candidate+'\r\n'
  await a.send(0,{type:'offer',sdp:inline,sig})
  for(let i=0;i<63;i++) await a.send(0,{type:'ice',candidate,sig})
  assert.equal(a.sockets[1].sent.at(-1).candidate,candidate)
  await a.send(1,{type:'answer',sdp:inline,sig})
  await a.send(1,{type:'ice',candidate,sig})
  assert.equal(a.sockets[0].sent.at(-1).candidate,candidate)
  await a.send(0,{type:'ice',candidate,sig})
  assert.equal(a.sockets[1].sent.length,65)
  assert.equal(a.sockets[0].code,4400)
})
test('strict signed content, byte ceilings and state checks precede forwarding',async()=>{
  const offer=JSON.stringify({type:'offer',sdp,sig})
  for(const raw of [
    new Uint8Array(10), 'null', '{', offer.padEnd(16385),
    JSON.stringify({type:'offer',sdp:sdp+'a=é'.repeat(4200),sig}),
    JSON.stringify({type:'offer',sdp:sdp+'a=candidate:broken\r\n',sig}),
    JSON.stringify({type:'offer',sdp:sdp+('a='+candidate+'\r\n').repeat(65),sig}),
    JSON.stringify({type:'offer',sdp:sdp+'a=foo\0\r\n',sig}),
    JSON.stringify({type:'offer',sdp:sdp+'a=x'.padEnd(15001),sig}),
    JSON.stringify({type:'answer',sig,sdp}), '{"type":"ready"}',
    JSON.stringify({type:'ice',sig,candidate}),
  ]){
    const a=api()
    await a.request('/v2/create')
    await a.join()
    await a.room.webSocketMessage(a.sockets[0],raw)
    assert.equal(a.sockets[0].code,4400)
    assert.equal(a.sockets[1].sent.length,1)
  }
  const a=api()
  await a.request('/v2/create')
  await a.join()
  await a.room.webSocketMessage(a.sockets[0],offer.padEnd(16384))
  assert.deepEqual(a.sockets[1].sent.at(-1),{type:'offer',sig,sdp})
  await a.send(1,{type:'answer',sig,sdp})
  await a.send(0,{type:'ready'})
  await a.room.webSocketClose(a.sockets[0])
  assert.equal(a.sockets[1].code,1000)
})
test('progress renews both timeouts but never exceeds 90 seconds after join',async()=>{
  const a=api()
  await a.request('/v2/create')
  a.advance(299000)
  await a.join()
  const joined=a.state.until-40000
  a.advance(25000)
  await a.send(0,{type:'offer',sig,sdp})
  a.advance(20000)
  await a.room.alarm()
  assert.equal(a.sockets[0].code,undefined)
  assert.equal(a.state.until,joined+65000)
  await a.send(0,{type:'ice',candidate,sig})
  await a.send(1,{type:'answer',sig,sdp})
  a.advance(35000)
  await a.send(1,{type:'ice',candidate,sig})
  await a.room.alarm()
  assert.equal(a.state.until,joined+90000)
  a.advance(10000)
  await a.send(0,{type:'ready'})
  assert.deepEqual(a.sockets.map(s=>s.code),[4408,4408])
})
test('duplicate or malformed traffic cannot renew the negotiation window',async()=>{
  const a=api()
  await a.request('/v2/create')
  await a.join()
  await a.send(0,{type:'offer',sig,sdp})
  await a.send(0,{type:'ice',candidate,sig})
  a.advance(30000)
  await a.send(0,{type:'ice',candidate,sig})
  a.advance(10000)
  await a.room.alarm()
  assert.equal(a.sockets[0].code,4408)
})
test('waiting slots survive restart, release once on join, close, expiry and interrupted setup',async()=>{
  for (const cause of ['join','close','error','expiry','rejected','lost']) {
    const a=api()
    const create=()=>a.request('/v2/create')
    for(let i=0;i<5;i++) assert.equal((await create()).status,101)
    const both=await Promise.all([create(),create()])
    assert.deepEqual(both.map(r=>r.status).sort(),[101,429])
    a.restart()
    a.advance(15000)
    assert.equal((await create()).status,429)
    assert.equal((await a.request('/v2/create',address(88))).status,101)
    if(cause==='join') await a.join()
    if(cause==='close'||cause==='rejected'){
      await a.room.webSocketClose(a.sockets[0])
      await a.room.webSocketClose(a.sockets[0])
    }
    if(cause==='error') await a.room.webSocketError(a.sockets[0])
    if(cause==='expiry'){a.advance(285000); await a.room.alarm()}
    if(cause==='lost') a.advance(315000) // no lifecycle callback
    if(cause==='rejected'){
      const rooms=a.env.ROOMS
      a.env.ROOMS={getByName:()=>({fetch:async()=>({status:503})})}
      assert.equal((await create()).status,503)
      a.env.ROOMS=rooms
    }
    assert.equal((await create()).status,101,cause)
    if(!['expiry','lost'].includes(cause))assert.equal((await create()).status,429,cause)
  }
})
test('malformed joins consume the failed allowance, with no room creation',async()=>{
  const a=api()
  const attempts=await Promise.all(Array.from({length:10},()=>a.request('/v2/join')))
  assert.equal(attempts.filter(r=>r.status===400).length,8)
  assert.equal(attempts.filter(r=>r.status===429).length,2)
  assert.equal(a.rooms.size,0)
})
const address = n => ({'CF-Connecting-IP':'192.0.2.'+n})
test('coordinated rolling ceilings reserve join capacity across independent rooms', async()=>{
  const a=api()
  const create=i=>a.request('/v2/create',address(Math.floor(i/5)+1))
  for(let i=0;i<299;i++) assert.equal((await create(i)).status,101)
  a.restart()
  const race=await Promise.all([create(300),create(301)])
  assert.deepEqual(race.map(r=>r.status).sort(),[101,429])
  assert.equal(a.rooms.size,300)
  const invites=[...a.rooms.values()].map(room=>room.sockets[0].sent[0])
  for(let i=0;i<300;i++) assert.equal((await a.join(invites[i],address(Math.floor(i/5)+1))).status,101)
  assert.equal((await a.join(invites[0],address(88))).status,429)
  a.advance(60000)
  assert.equal((await create(500)).status,101)
})
test('successful joins clear pending charges but retain per-address join rate',async()=>{
  const a=api()
  for(let i=1;i<=31;i++) {
    await a.request('/v2/create',address(i+40))
    const invite=[...a.rooms.values()].at(-1).sockets[0].sent[0]
    assert.equal((await a.join(invite)).status,i===31?429:101)
    if(i===31) assert.equal((await a.join(invite,address(81))).status,101)
  }
  assert.equal((await a.request('/v2/create')).status,101)
})
test('only twelve creations per address per minute even when rooms close',async()=>{
  const a=api()
  for(let i=0;i<12;i++){
    assert.equal((await a.request('/v2/create')).status,101)
    const room=[...a.rooms.values()].at(-1)
    await room.webSocketClose(room.sockets[0])
  }
  assert.equal((await a.request('/v2/create')).status,429)
  assert.equal((await a.request('/v2/create',address(82))).status,101)
  a.advance(60000)
  assert.equal((await a.request('/v2/create')).status,101)
})
test('native routes only, no Origin, no URL secrets', async()=>{
  const a=api()
  for (const path of ['/v1/create','/v1/join','/v2/create?key=bad','/v2/join']) {
    assert.ok((await a.request(path)).status >= 400)
  }
  assert.equal((await a.request('/v2/create',{Origin:'https://example.invalid'})).status,403)
})
test('authenticated join just before expiry, third peer rejected, late ICE and cleanup', async()=>{
  const a=api()
  assert.equal((await a.request('/v2/create')).status,101)
  const host=a.sockets[0], invite=host.sent[0]
  assert.equal(invite.type,'invite')
  assert.equal((await a.join({...invite,join:'z'.repeat(32)})).status,404)
  a.advance(299000)
  assert.equal((await a.join()).status,101)
  assert.equal((await a.join()).status,404)
  a.advance(1500)
  await a.room.alarm() // obsolete invitation alarm
  await a.send(0,{type:'offer',sdp,sig})
  await a.send(1,{type:'answer',sdp,sig})
  a.advance(4250)
  await a.send(1,{type:'ice',candidate,sig})
  assert.equal(host.sent.at(-1).candidate,candidate)
  await a.send(1,{type:'ready'})
  assert.equal(host.code, undefined)
  await a.send(0,{type:'ready'})
  assert.equal(host.code,1000)
  assert.equal(a.state.until,undefined)
  assert.equal((await a.join()).status,404)
})
test('expiry, socket loss and negotiation timeout reclaim both sockets',async()=>{
  for(const event of ['expired','lost','timeout']){
    const a=api()
    await a.request('/v2/create')
    if(event==='expired'){
      a.advance(300000)
      assert.equal((await a.join()).status,404)
      await a.room.alarm()
    }else{
      await a.join()
      if(event==='lost')await a.room.webSocketClose(a.sockets[0])
      else {a.advance(60000);await a.room.alarm()}
    }
    assert.ok(a.sockets.every(x=>x.code>=4000))
    assert.equal(a.state.until,undefined)
  }
})
test('reject file data, replay, media and relay candidates',async()=>{
  for (const msg of [
    {type:'file'}, {type:'offer',sig,sdp},{type:'ice',sig,candidate:candidate.replace('host','relay')},
    {type:'ice',candidate,sig,file:'bad'}, {type:'ice',candidate:'x'.repeat(1100),sig},
    {type:'answer',sdp:sdp+'m=audio 0\r\n',sig}, {type:'answer',sdp:sdp+'a='+candidate.replace('host','relay')+'\r\n',sig},
  ]) {
    const a=api()
    await a.request('/v2/create')
    await a.join()
    await a.send(0,{type:'offer',sig,sdp})
    await a.send(msg.type==='answer'?1:0,msg)
    assert.equal(a.sockets[0].code,4400)
    assert.equal(a.state.until,undefined)
  }
})
