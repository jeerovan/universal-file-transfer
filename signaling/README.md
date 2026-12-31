# GlobalSend website and production signaling

The `global-send` Cloudflare Worker serves the public [GlobalSend site](https://globalsend.jeero.one/) and native GlobalSend clients. The Jeerovan website uses its own v1 Worker. Keep its configuration, browser protocol and deployments separate.

## Public pages

The homepage, privacy policy and support page are script-free. Keep `no-transform` on their HTML responses to prevent automatic analytics injection on the custom domain. After deployment, compare repeated decoded GET bodies at `/`, `/privacy`, `/privacy/`, `/support` and `/support/` with the Worker output. Check HEAD responses and browser console errors too. Verify the support address remains visible and matches the email link after edge processing.

Use [the support page](https://globalsend.jeero.one/support) and [the privacy policy](https://globalsend.jeero.one/privacy) in store listings. The support page offers email help, troubleshooting and an optional public issue tracker. Ordinary GET and HEAD requests for all three pages use `site.mjs` without pairing credentials, room allocation or rate-limit bindings. Requests with an Upgrade header always go through the native checks. Wrangler serves the style sheet and SVGs from `public/` and routes `/v2/*` to the Worker first. Keep this folder limited to intentionally public assets.

Windows and Linux link to [GitHub Releases](https://github.com/jeerovan/universal-file-transfer/releases). Update the upcoming store entries once the listings are published. Review the policy when the app changes data handling, providers, permissions or storage. The globe illustration uses [public-domain Natural Earth land outlines](https://www.naturalearthdata.com/about/terms-of-use/).

From the repository root, use `wrangler dev --local --config signaling/wrangler.jsonc` for a local preview. Check all three pages and a native create/join sequence before and after a production update. Use `wrangler deploy --dry-run --config signaling/wrangler.jsonc` to inspect the bundle. Keep the previous deployment version available for rollback. Use `wrangler rollback <version> --config signaling/wrangler.jsonc` if the rollout breaks pairing. Rolling back to a version without the site will also remove the public pages.

## Routing

A build chooses its own trusted origin. The QR carries a room ID and join capability in addition to its independent random invitation secret. It cannot redirect a peer to another Worker. A usable LAN QR is available before signaling and survives a service outage. Prefer pinned HTTPS. Only ordinary network unreachability or missing LAN endpoints allow WebRTC fallback. A rejected certificate, invalid invitation or rejected pairing ends that attempt.

All app builds default to `wss://globalsend.jeero.one`. The custom domain serves both HTTPS and WebSocket requests. Keep `workers_dev` and `preview_urls` disabled in `wrangler.jsonc` on every deploy. Use the custom domain for all live tests. Only explicitly LAN-only builds pass `--dart-define=UFT_SIGNALING=`.

The 0.1.0 binaries contain the retired hostname. Update both devices for internet pairing. Existing LAN transfers still work offline. A server change cannot update the origin built into an installed app.

## Contract

- Upgrade `/v2/create` over WSS. Older clients receive a random 128-bit room ID and 192-bit QR join capability. Updated clients may instead register `X-UFT-Code` with a derived 22-character room ID, a dot and a 32-character alternative credential. The Worker rejects duplicate reservations and acknowledges support with `code: true` in the invite. It still generates a separate random QR capability. An unused room expires after five minutes.
- Upgrade `/v2/join` with the room ID in `X-UFT-Room` and the capability in the bearer header. Only one guest may join. Credentials never belong in URLs. Both credentials compete for the same waiting slot. A successful typed join includes `code: true` in the host’s `paired` message to select the correct proof key. The six words, QR secret and proof keys stay on the devices. The original v2 exchange and admission ceilings apply to both paths.
- The host sends one data-only offer and the scanner one answer. Each has a limit of 64 direct ICE candidates across SDP and trickle. The Worker accepts text messages up to 16,384 UTF-8 bytes, SDP up to 15,000 ASCII characters and candidates up to 1,024 ASCII characters. It rejects binary frames, unexpected message types, invalid sequences and relay candidates. The app configures only `stun:stun.cloudflare.com:3478`.
- Peers verify HMAC-SHA256 over the room, invitation ID, role, message type and payload using the QR secret. The signed SDP binds the DTLS fingerprint. The Worker never receives that secret. Each peer checks for relay candidate stats before exchanging names on the ordered data channel.
- Close signaling on successful negotiation. The Worker can see network metadata including IP addresses and SDP. It handles neither file offers nor transfer bytes. Review, approval, file data, verification and receipts run over the direct channel. If direct connectivity fails, join a common hotspot and scan a new QR.

Treat a live QR as a credential. Never log or retain it, authorization headers, peer descriptions, ICE candidates or screenshots. Do not expose Worker credentials to Flutter builds.

## Admission and timeouts

These defaults limit service use. Anyone implementing this public protocol can request a room. Multiple users on a carrier or office network may share one address.

| Rolling 60-second limit | Create | Join |
|---|---:|---:|
| Per connecting IP | 12 | 30 |
| Across all locations | 300 | 300 |

The [edge bindings](wrangler.jsonc) first apply approximate limits per Cloudflare location of 60 requests per IP and 300 per route each minute. The separate [Admission coordinator](worker.mjs) applies the rolling limits before contacting a room. A throttled request returns 429. A malformed join returns 400 and an unavailable invitation returns 404. Eight unsuccessful or outstanding joins from an address pause new joins until a charge expires or an outstanding join succeeds. A successful join still counts toward the total join limit.

Each address can hold six waiting rooms at once. Admission reserves a slot before opening the room. Joining, known setup rejection, socket loss or expiry releases it. If cleanup cannot be confirmed, the slot expires after at most 30 seconds of setup plus five minutes of waiting. SQLite stores opaque client and reservation keys, operation type and timestamps. A minute alarm removes expired accounting rows. The budgets cap admissions. They cannot bound all incoming requests or guarantee a billing ceiling.

The app allows 10 seconds for connecting within a 15-second WebSocket upgrade, then 10 seconds for the first reply. A join starts an independent 40-second inactivity window. The timer restarts on acceptance of the offer, the answer or either peer’s first trickled ICE candidate. The Worker closes signaling after at most 90 seconds from join. Each app also enforces 90 seconds from the start of peer setup. Transfer time is independent. Older v2 clients and Workers keep their own shorter deadlines.

The v2 migration adds the SQLite-backed coordinator and leaves existing Room objects in place. Preserve the migration history and both bindings on rollout. To roll back application behavior, retain the coordinator class and binding while restoring the previous request handler. No website change is needed.

## Verification

From the repository root, check the contract with offline, synthetic fixtures. This requires Node with `node:sqlite` (tested with Node 26).

```sh
node --test signaling/worker.test.mjs signaling/site.test.mjs
```

From `app/`, run the Windows test without an endpoint override. Two native peers in one process negotiate through the live GlobalSend Worker and use direct WebRTC without LAN endpoints. This exercises consent, cancellation and byte verification in both directions. It cannot establish whether two independent NATs permit a direct path.

```sh
flutter test -d windows integration_test/internet_test.dart
```

For the physical Android check, install the matching build, leave its pairing screen visible and set `UFT_ADB_DEVICE` to the authorized test device. Replace the test filename above with `internet_android_test.dart`. The test reads the QR in memory, uses a desktop with LAN pairing disabled and accepts only its generated text fixture on Android. It cancels after sending at least one frame, checks the original connection, requests fresh approval and verifies the retry receipt. It leaves the received test file on the phone. It never changes Wi-Fi or cellular settings.

### Android sender regression

Use a dedicated test phone and a unique tag matching `UFTpc` followed by six digits. Create two zero-filled local text fixtures in Downloads. Append `L.txt` to the tag for the 200 MiB file and `S.txt` for the 4,096-byte file. Ensure both names are visible in Android's system Downloads list, MediaStore reports `is_pending=0` for both, and the smaller file contains only zero bytes.

Set `UFT_PICKER_FIXTURE` to that tag in addition to `UFT_ADB_DEVICE`. Run the same Windows test against the GlobalSend production Worker. It checks keyboard focus on the exact fixture before selecting it. The large file should reach **Send file** on Android without a process restart or an offer. The test cancels it locally, sends the small file on the same connection, approves only the expected name and length on Windows and compares all received bytes. Clear the test variables and remove only the synthetic fixtures afterward.

For an independent network check, put the peers on separate connections and share the current internet-capable QR privately. Confirm the direct path in the test results, an approved subset in both directions, cancellation and reuse. If UDP and direct TCP are both restricted, verify the hotspot guidance. A failed direct connection is an expected possible outcome. Keep the Jeerovan website and its Worker out of these checks.

## Windows release check

Finish all Windows integration runs before building the Windows release in the same worktree. They share Flutter engine staging files. From `app/`, build the release package and check that the engine matches the SDK before opening or zipping the bundle.

```powershell
flutter build windows --release
if ($LASTEXITCODE) { throw 'Windows build failed' }
$sdk = Split-Path (Get-Command flutter).Source
$expected = Join-Path $sdk 'cache/artifacts/engine/windows-x64-release/flutter_windows.dll'
$actual = 'build/windows/x64/runner/Release/flutter_windows.dll'
if ((Get-FileHash $expected -ErrorAction Stop).Hash -ne (Get-FileHash $actual -ErrorAction Stop).Hash) {
  throw 'Unexpected Flutter engine in the Windows release'
}
```
