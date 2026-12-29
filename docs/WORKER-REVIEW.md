# Jeerovan Connect · Reuse assessment

Review date 25 December 2026. Source checkout `~/Documents/GitHub/jeerovan.github.io` at `e6311f7e8d96dac29188e98ed2ebbd2a2e49db9e`. The [reference index](../references/README.md) links to local snapshots.

## What exists

Wrangler reported the production Worker `jeerovan` at version prefix `7cfb8f43` with 100% traffic, deployed 23 December 2026. The deployed allowed browser origin was `https://jeerovan.github.io`. The two published browser pairing scripts matched the checkout. Deployment metadata was checked without a byte-for-byte comparison of the Worker bundle.

- Production signaling uses `wss://jeerovan.tojeevansingh.workers.dev`. The disposable development service is `jeerovan-dev`. The existing production service is shared by several website features.
- [Worker](../references/jeerovan-v1/_workers/Jeerovan/worker.mjs.txt) lines 17–33 check browser origin, WebSocket upgrade, path, subprotocol and rate limits. Lines 36–91 implement a two-member Durable Object room and its cleanup.
- `/v1/create` issues a random single-use 12-character invitation. The peer calls `/v1/join` with the invitation in the WebSocket subprotocol. A five-minute alarm expires the room. One data-only SDP offer and one answer are permitted. The room rejects relay candidates and closes after the answer.
- [Pairing UI](../references/jeerovan-v1/assets/js/connect/pair.js.txt) lines 113–120 encode a web invitation with a `#join=` fragment. It contains no local endpoints. [Browser session](../references/jeerovan-v1/assets/js/connect/session.js.txt) lines 21–30 and 63–104 handle matching verification digits and mutual approval. Lines 106–140 configure STUN and exchange descriptions.
- File data moves over WebRTC after signaling closes. The [file transport](../references/jeerovan-v1/assets/js/transfer/files.js.txt) demonstrates receiver consent, chunking, bounded send-ahead, progress and cancellation. Its message format is project-specific.

## Findings to carry forward

| Issue | Observed behavior | Recommended change |
|---|---|---|
| Offline LAN | Creating or joining any existing web session requires the Worker. | Start the native LAN listener independently and include authenticated endpoints in the QR. |
| Native clients | The production origin check is specific to the website. | Keep that policy. Give native clients a separately authenticated, versioned path. |
| Late ICE | The browser stops gathering for its one-shot SDP after four seconds. A simulated candidate arriving at 4.25 seconds was omitted. | Handle incremental candidates in v2 and test delayed arrivals. |
| Expiry race | A simulated join at 299 seconds succeeded, but the offer at 300.05 seconds closed both sockets with 4408. | Separate the invitation lifetime from the bounded negotiation window once a peer joins. |
| Shared deployment | Changing the existing wire protocol can affect calls, screen sharing, clipboard, whiteboard, translation and web file transfers. | Run existing v1 regressions alongside new tests. Keep local development isolated from production. |

## Evidence and limits

During the original review, `tests/connect.cjs` and `tests/transfer.cjs` passed with an ephemeral local Worker and headless Edge using normal network access for STUN. Coverage included third-device rejection, invitation reuse, non-signaling message rejection, QR pairing, mutual approval, signaling closure, file byte comparisons and cancellation. Earlier restricted-network transfer testing timed out.

That evidence covers the existing browser implementation. For the complete website harness see `_workers/Jeerovan/README.md` in the original checkout.

## Native development service

The website checkout at `ca84ddf` matches the snapshot for the v1 Worker and browser pairing script. Its session and transfer tests have moved on. The browser Origin restriction, one-shot exchange and immediate close are still specific to v1. The app uses a [separate v2 Worker](../signaling/README.md) and Cloudflare STUN. It does not impersonate a browser, join website rooms or change existing routes, bindings or deployments. Native and website peers have different pairing and file protocols.

The native service adds incremental ICE, two-party rooms and separate waiting and negotiation deadlines. The two native peers authenticate the signed descriptions and ICE using a secret obtained from the QR. No website keys or Cloudflare credentials are packaged with the app. See [implementation evidence](IMPLEMENTATION.md#3--internet-transport) for current checks.
