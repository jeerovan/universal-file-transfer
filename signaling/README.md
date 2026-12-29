# Native development signaling

This standalone Cloudflare Worker is for app-to-app tests. The Jeerovan website and its v1 Worker have a separate browser contract. No website configuration, browser Origin workaround, account token or TURN credential belongs in this directory.

## Routing

A build chooses its own trusted origin. The QR carries a room ID and join capability in addition to its independent random invitation secret. It cannot redirect a peer to another Worker. A usable LAN QR is available before signaling and survives a service outage. Prefer pinned HTTPS. Only ordinary network unreachability or missing LAN endpoints allow WebRTC fallback. A rejected certificate, invalid invitation or rejected pairing ends that attempt.

The current debug origin is `wss://uft-pairing-dev-281226.tojeevansingh.workers.dev`. This is a development service. Both peers must use the same origin. A release build needs the explicit `UFT_SIGNALING` Dart define to use it. Omit the define for a LAN-only release or set it to an empty value for a LAN-only debug build.

## Contract

- Upgrade `/v2/create` over WSS. Receive a fresh `invite` with a 128-bit room ID and 192-bit join capability. An unused room expires after five minutes.
- Upgrade `/v2/join` with the room ID in `X-UFT-Room` and the capability in the bearer header. Only one guest may join. Credentials never belong in URLs. An accepted join starts a separate 40-second signaling limit. The app bounds its own connection attempt to 30 seconds.
- The host sends one data-only offer and the scanner one answer. Each can trickle up to 64 direct ICE candidates. The Worker limits message size and rejects binary frames, unexpected message types and relay candidates. The app configures only `stun:stun.cloudflare.com:3478`.
- Peers verify HMAC-SHA256 over the room, invitation ID, role, message type and payload using the QR secret. The signed SDP binds the DTLS fingerprint. The Worker never receives that secret. Each peer checks for relay candidate stats before exchanging names on the ordered data channel.
- Close signaling on successful negotiation. The Worker can see network metadata including IP addresses and SDP. It handles neither file offers nor transfer bytes. Review, approval, file data, verification and receipts run over the direct channel. If direct connectivity fails, join a common hotspot and scan a new QR.

Treat a live QR as a credential. Never log or retain it, authorization headers, peer descriptions, ICE candidates or screenshots. Do not expose Worker credentials to Flutter builds.

## Local checks

From the repository root, run the Worker tests with Node. With Wrangler available, run the simulator in a separate terminal.

```sh
node --test signaling/worker.test.mjs
wrangler dev --local --config signaling/wrangler.jsonc --ip 127.0.0.1 --port 8798
```

From `app/`, run the Windows test. Only the loopback address permits plain WebSockets. This test uses two real native peers within one process, excludes LAN endpoints and transfers accepted files both ways. STUN is still configured. A passing run does not demonstrate traversal between two independent NATs.

```sh
flutter test -d windows integration_test/internet_test.dart
flutter test -d windows --dart-define=UFT_SIGNALING=wss://uft-pairing-dev-281226.tojeevansingh.workers.dev integration_test/internet_test.dart
```

For the physical Android check, install the matching build, leave its pairing screen visible and set `UFT_ADB_DEVICE` to the authorized test device. Replace the test filename above with `internet_android_test.dart`. The test reads the QR in memory, uses a desktop with LAN pairing disabled and accepts only its generated text fixture on Android. It cancels after sending at least one frame, checks the original connection, requests fresh approval and verifies the retry receipt. It leaves the received test file on the phone. It never changes Wi-Fi or cellular settings.

### Android sender regression

Use a dedicated test phone and a unique tag matching `UFTpc` followed by six digits. Create two zero-filled local text fixtures in Downloads. Append `L.txt` to the tag for the 200 MiB file and `S.txt` for the 4,096-byte file. Ensure both names are visible in Android's system Downloads list, MediaStore reports `is_pending=0` for both, and the smaller file contains only zero bytes.

Set `UFT_PICKER_FIXTURE` to that tag in addition to `UFT_ADB_DEVICE`. Run the same Windows test against the isolated development Worker. It checks keyboard focus on the exact fixture before selecting it. The large file should reach **Send file** on Android without a process restart or an offer. The test cancels it locally, sends the small file on the same connection, approves only the expected name and length on Windows and compares all received bytes. Clear the test variables and remove only the synthetic fixtures afterward.

For an independent network check, put the peers on separate connections and share the current internet-capable QR privately. Confirm the WebRTC label, an approved subset in both directions, cancellation and reuse. If UDP and direct TCP are both restricted, verify the hotspot guidance. A failed direct connection is an expected possible outcome. Keep the existing production deployment out of these checks.

## Windows release check

Finish all Windows integration runs before building the Windows release in the same worktree. They share Flutter engine staging files. From `app/`, build the development package and check that the engine matches the SDK before opening or zipping the bundle.

```powershell
flutter build windows --release --dart-define=UFT_SIGNALING=wss://uft-pairing-dev-281226.tojeevansingh.workers.dev
if ($LASTEXITCODE) { throw 'Windows build failed' }
$sdk = Split-Path (Get-Command flutter).Source
$expected = Join-Path $sdk 'cache/artifacts/engine/windows-x64-release/flutter_windows.dll'
$actual = 'build/windows/x64/runner/Release/flutter_windows.dll'
if ((Get-FileHash $expected -ErrorAction Stop).Hash -ne (Get-FileHash $actual -ErrorAction Stop).Hash) {
  throw 'Unexpected Flutter engine in the Windows release'
}
```
