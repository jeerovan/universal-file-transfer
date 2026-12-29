import test from 'node:test'
import assert from 'node:assert/strict'
import worker from './worker.mjs'

const fetchPage = (path, options) =>
  worker.fetch(new Request('https://globalsend.jeero.one' + path, options), {})

test('public landing and policy load without any signaling bindings', async () => {
  const paths = ['/', '/privacy', '/privacy/']
  for (const path of [...paths, ...paths.map(path => path + '?source=app')]) {
    const response = await fetchPage(path, {headers: {Origin: 'https://example.org'}})
    assert.equal(response.status, 200)
    assert.match(response.headers.get('content-type'), /^text\/html; charset=utf-8/i)
    assert.equal(response.headers.get('cache-control'), 'public, max-age=300, no-transform')
    assert.equal(response.headers.get('content-security-policy'),
      "default-src 'none'; style-src 'self'; img-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'")
    assert.equal(response.headers.get('referrer-policy'), 'no-referrer')
    const html = await response.text()
    const canonical = 'https://globalsend.jeero.one' + (path.startsWith('/privacy') ? '/privacy' : '/')
    assert.ok(html.includes(`<link rel="canonical" href="${canonical}">`))
    assert.match(html, /<html lang="en">/)
    assert.match(html, /<title>[^<]*GlobalSend/)
    assert.doesNotMatch(html, /<script|<iframe|<form/i)
    const head = await fetchPage(path, {method: 'HEAD'})
    assert.equal(head.status, 200)
    assert.equal(head.body, null)
    assert.deepEqual([...head.headers], [...response.headers])
  }
})

test('both desktop links go directly to Releases and future stores are identified', async () => {
  const html = await (await fetchPage('/?ref=example')).text()
  const links = [...html.matchAll(/<a [^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/g)]
  for (const platform of ['Windows', 'Linux']) {
    const targets = links.filter(([, , label]) => label.includes(platform))
    assert.deepEqual(targets.map(([, url]) => url), ['https://github.com/jeerovan/universal-file-transfer/releases'])
  }
  for (const label of ['Google Play', 'App Store', 'iOS', 'macOS', 'Coming soon']) assert.ok(html.includes(label))
  assert.ok(links.some(([, url]) => url === '/privacy'))
  assert.ok(!html.includes('ref=example'))
})

test('pairing instructions cover both versions and protect the six words', async () => {
  const home = await (await fetchPage('/')).text()
  assert.match(home, /six words/i)
  assert.match(home, /Wi-Fi or Ethernet/i)
  assert.match(home, /Internet/)
  const policy = await (await fetchPage('/privacy')).text()
  assert.match(policy, /six words/i)
  assert.match(policy, /Wi-Fi or Ethernet/i)
  assert.match(policy, /device name is included/i)
})

test('privacy covers discovery, peer content, local storage, providers and control', async () => {
  const policy = await (await fetchPage('/privacy')).text()
  for (const term of ['device name', 'Wi-Fi', 'Cloudflare', 'IP address', 'STUN', 'camera', 'temporary', 'delete', 'Contact']) {
    assert.ok(policy.includes(term), term)
  }
})

test('pages never become WebSocket routes or a fallback for native requests', async () => {
  for (const path of ['/', '/privacy', '/privacy/']) {
    assert.equal((await fetchPage(path, {headers: {Upgrade: 'websocket'}})).status, 404)
    assert.equal((await fetchPage(path, {method: 'POST'})).status, 400)
  }
  for (const path of ['/v2/create', '/v2/join', '/privacy/other', '/unknown']) {
    const response = await fetchPage(path)
    assert.ok(response.status >= 400)
    assert.equal(response.body, null)
  }
})
