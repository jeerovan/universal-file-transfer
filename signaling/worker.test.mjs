import {test} from 'node:test'
import assert from 'node:assert/strict'
import worker, {Room} from './worker.mjs'

// Exercise the actual room class with in-memory Durable Object attachments.
class Socket {
  sent = []
  serializeAttachment(s) { this.data = structuredClone(s) }
  deserializeAttachment() { return structuredClone(this.data) }
  send(s) { this.sent.push(JSON.parse(s)) }
  close(code) { this.code = code }
}
globalThis.WebSocketPair = class { 0 = new Socket(); 1 = new Socket() }
globalThis.Response = class { constructor(body, options) { Object.assign(this, options) } }
const headers = {Upgrade:'websocket'}
function api() {
  let clock = 10000
  const sockets = []
  const state = {
    storage: {
      async setAlarm(at) { state.until = at },
      async deleteAlarm() { delete state.until },
    },
    getWebSockets: () => sockets.filter(s => !s.code),
    acceptWebSocket: s => sockets.push(s),
  }
  const room = new Room(state)
  room.now = () => clock
  const env = {
    ROOMS: {getByName: () => room},
    CLIENTS: {limit: async () => ({success: true})},
    TRAFFIC: {limit: async () => ({success: true})},
  }
  const request = (path, extra={}) => worker.fetch(new Request('https://signal.invalid'+path,{headers:{...headers,...extra}}), env)
  const join = (invite=sockets[0].sent[0]) => request('/v2/join',{'X-UFT-Room':invite.room,Authorization:'Bearer '+invite.join})
  const send = (i, msg) => room.webSocketMessage(sockets[i],JSON.stringify(msg))
  return {sockets,state,room,request,join,send,advance:ms=>clock+=ms}
}
const sig='A'.repeat(43)+'='
const sdp='v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 '+Array(32).fill('AA').join(':')+'\r\n'
const candidate='candidate:1 1 UDP 123 192.0.2.1 40000 typ host'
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
