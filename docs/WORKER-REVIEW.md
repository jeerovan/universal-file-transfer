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

## GlobalSend signaling service

For the [GS-PROD-1 rollout](IMPLEMENTATION.md#gs-prod-1-production-rollout), the Windows native integration runner paired with the updated Galaxy A30 through the production Worker. The selected ICE pair used host candidates on both ends. Cancellation kept the pair connected. After a fresh acceptance the phone saved 522,029 bytes. The test declined a repeated offer, verified the saved file’s SHA-256 independently, removed the fixture and returned the phone to pairing. This verifies production signaling and a direct path on the available network. A later cross-network run is recorded below.

The installed A30 package matched the Android arm64 APK. All 24 installed Windows files matched the packaged x64 release. The normal Windows app reopened with LAN and internet signaling available. These are local test packages. Android uses the development signing key. The app and deployment checks are recorded in the ignored `app/build/gs-prod1/` directory. Independent source and rollout review `99a3ee80af8b60de1644f4941f5e285b04eb658e28eceea979a8e2bf7e2213e9` covers the ten candidate cases. Two additional device checks are recorded separately.

The Debian desktop launcher now opens the production build. All 22 files in the installed Linux bundle matched the Linux x64 archive (SHA-256 `c798792944c62655ae314ebf0fa5a9e04de09d1198b2acd37f52047e9c765e8a`). One visible GlobalSend window showed the expected icon, pairing QR, nearby devices and internet availability.

### Windows Wi-Fi to Galaxy A30 mobile data

With Wi-Fi disabled on the phone and its cellular route validated, the production test repeated the small cancellation, retry and decline check. A separate timed run used one direct WebRTC session for two incompressible synthetic files. The receiver approved each file and both saved SHA-256 digests matched. The test removed the verified downloads. The three-connection split applies to LAN HTTPS only.

| Payload | Transfer start through verified receipt | Average payload rate |
|---|---:|---:|
| 4,000,000 bytes | 5.385 s | 725 KiB/s (5.94 Mbps) |
| 50,100,000 bytes | 59.307 s | 825 KiB/s (6.76 Mbps) |

These single observations include receiver processing and receipt polling. They exclude preparation and consent. They do not establish a general speed advantage for either size or compare WebRTC against three HTTPS connections. Restrictive-network fallback still needs its own check.

The website checkout at `ca84ddf` matches the snapshot for the v1 Worker and browser pairing script. Its session and transfer tests have moved on. The browser Origin restriction, one-shot exchange and immediate close are still specific to v1. The app uses a [separate v2 Worker](../signaling/README.md) and Cloudflare STUN. It does not impersonate a browser, join website rooms or change existing routes, bindings or deployments. Native and website peers have different pairing and file protocols.

The native service adds incremental ICE, two-party rooms and separate waiting and negotiation deadlines. The two native peers authenticate the signed descriptions and ICE using a secret obtained from the QR. No website keys or Cloudflare credentials are packaged with the app. See [implementation evidence](IMPLEMENTATION.md#3--internet-transport) for current checks. The production address is `wss://global-send.tojeevansingh.workers.dev`. Use this Worker for every live app test through release. The former development Worker is retired.
