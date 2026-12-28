# Connection and transfer design

[Product decisions](../PRD.md) · [Existing Worker](WORKER-REVIEW.md) · [Source map](../references/README.md)

The LAN session and common file workflow are implemented in `app/`. The [WebRTC adapter](../evaluation/lib/session_channel.dart) is tested with native data channels. Native internet signaling remains a design. The website currently requires online pairing even on a shared LAN.

## Milestone 1 decision and wire format

**Selective LocalSend port.** LocalSend v1.19.1 already maps file IDs to sender-side files, prepares a reverse download session and streams the selected bytes to a writer. The file-ID mapping and streaming logic are useful in either direction. Its full app includes discovery, browser sharing, providers, isolate actions and generated Rust bindings. The pinned handoff is incomplete and our pairing, consent, receipt and future WebRTC requirements change the trust and transport boundaries. A separate Flutter package keeps those dependencies out of the first slice. See the [modified implementation](../app/lib/lan.dart), [source map](../references/README.md) and [attribution](../app/THIRD_PARTY_NOTICES.md). This is a distinct native protocol. Compatibility with stock LocalSend or Jeerovan browser clients is not claimed.

**Local invitation.** UTF-8 JSON up to 2,048 characters, version `v=uft/1`, random 16-byte `id`, random 32-byte `token`, `pin` containing SHA-256 of the DER leaf certificate, `exp` in Unix milliseconds and `hosts` containing one to four [address, port] pairs. Binary fields use padded base64url. Version 1 accepts literal RFC 1918 or IPv6 unique-local addresses on ports 1024–65535. It excludes DNS names, link-local and public addresses. The listener signals expiry to the pairing screen, which replaces the unused invitation automatically.

Each invitation gets an in-memory P-256 key and self-signed certificate. The device displaying the QR binds a private HTTPS listener on each advertised interface. The receiver tries direct [Dart TLS sockets](https://api.dart.dev/dart-io/SecureSocket/connect.html) and checks the certificate before giving a connection to HTTP. Redirects, proxy routing and automatic decompression are disabled. No global certificate override is installed. The short paired-device label identifies the same invitation on screen. Possession of the QR authorizes access to metadata, so share the code only with the intended peer.

### Pairing images

The [QR controls](../app/lib/qr_tools.dart) use the listener’s invitation deadline. The countdown only updates the display. The listener owns expiration, single use and network invalidation. Sharing rechecks the invitation and image identity before handing off the displayed PNG. Android grants the chosen target read access through a separate cache-only provider. Windows and Apple targets use the platform share sheet via `share_plus`. Linux uses a user-selected save location. The app discards its temporary copy when the displayed code leaves the screen. An exported copy remains subject to the original listener deadline.

File selection bounds the read at 12 MiB. The [image reader](../app/lib/qr_image.dart) checks image dimensions before decoding on a background isolate. The app validates the decoded invitation before retiring its own QR, then uses the camera’s existing receive and certificate verification path. File selection and QR sharing never create a file offer.

### Optional Wi-Fi discovery

The pairing screen keeps its QR path independently of [discovery](../app/lib/discovery.dart). Like [LocalSend’s UDP announcements](https://github.com/localsend/protocol/blob/main/README.md#31-multicast-udp-default), this is local and needs no directory. The `uft-wifi/1` format is specific to this app. Phones show **Scan QR**. Desktops show a list of compatible app instances.

The native `com.jeerovan.uft/wifi` channel identifies an active Wi-Fi interface and its address and prefix. Android checks Wi-Fi even if cellular supplies the default route. The app requires a private IPv4 address and a matching HTTPS listener. It sends a directed broadcast and, when available, a one-hop multicast on that interface every three seconds (UDP 48632, group `239.255.77.86`). Each announcement carries a version, platform, optional public name, temporary certificate fingerprint and listener port. The receiver uses the datagram source as the endpoint. No QR secret, file data, system hostname or hardware ID is broadcast. Duplicates refresh the entry. The app drops invalid, off-subnet and self announcements, limits the list to 64 entries and removes entries unseen for at least nine seconds on the next poll.

[Device names](../app/lib/device_name.dart) default to a random color and animal and persist in the app support directory. The optional `name` field in discovery and QR packets supplies the listener’s name. The connecting client sends its UTF-8 name as base64url in `X-UFT-Name` during the pinned WebSocket upgrade. Treat both names as public, untrusted display text. Invalid or absent names fall back to the existing labels. Names are excluded from session logs, authorization and credential generation. A stable public name can let nearby observers recognize the same installation across networks.

Selecting a peer binds the client to Wi-Fi, pins its TLS certificate and requests a WebSocket upgrade at `/uft/1/nearby` with the platform and a fresh random 32-byte access credential. The pin in a beacon is public and unauthenticated. Both screens display the first 48 bits of SHA-256 over the UTF-8 string `uft/nearby/1|<pin>|<access>` as three hexadecimal groups. Compare them before tapping **Allow** on the recipient. A single pending request expires in 30 seconds. The host checks its Wi-Fi link, requesting address, invitation lifetime and availability again before claiming the session. A decline leaves the QR usable. File approval still occurs separately.

Discovery stops on pairing, scanning, Wi-Fi loss, mobile backgrounding and disposal. A connectivity change or a replacement QR starts a new check. Android holds its multicast lock only while listening. On iOS, provision the [multicast entitlement and local-network permission](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) before device testing. Wi-Fi discovery currently needs IPv4. QR pairing also supports eligible wired and IPv6 networks.

### Paired sessions

For nearby pairing the desktop that selected the listing takes the scanner role below. The approving peer takes the display role. Either may send files.

The LAN control channel uses Dart WebSocket ping/pong on both peers at a 20-second interval. Review expiry is separate from connection liveness. A missed pong can end the channel. Transfer stalls and missing save confirmations retain their own deadlines. The app derives the visible role and progress from the current transfer. It keeps the latest interruption message and any verified files for recovery without recording a session history.

File content is identified by the full SHA-256 digest computed during preparation and verified from the staged bytes. Each occurrence has a separate random file ID for approval, routing, progress and receipts. This keeps identical copies independently selectable without putting content hashes in URLs. Names are used for display and safe destination naming. After a successful verified save, the receiving session remembers the most recent 1,000 distinct content hashes in memory. A repeated hash adds a review note. It never authorizes, skips or replaces a transfer. Closing the session clears this set.

New app invitations include `session: 1`. The scanner opens `/uft/1/pair` on the advertised endpoint via a certificate-pinned HTTPS WebSocket upgrade. Headers carry the QR bearer secret, `X-Session` and an independent random 32-byte `X-UFT-Access` credential. The listener rechecks the address set and expiry and atomically claims one peer. The encrypted WebSocket carries control messages and liveness checks. No file names or paths appear in the QR. Both devices show the same short session label. The scanner needs no inbound listener.

1. After pairing, either side can select files. `offer` carries a random batch ID and a map of file IDs, names, lengths and SHA-256 digests. Before acceptance no file data is requested. A single batch may be pending. A received offer supersedes local selection or hashing. When two published offers cross, the device displaying the QR wins and the scanner reviews that offer. No automatic acceptance occurs.
2. The receiving user chooses a nonempty subset or declines. `accept` carries unique selected IDs. Unknown IDs, duplicates and unrequested ranges are rejected. The receiver can `decline` and the sender can `withdraw` the pending batch. At the one-minute review deadline either side can send its respective message with `expired: true`. Each operation retires only that batch. A retry has fresh IDs and requires fresh consent. The sender remembers up to 32 withdrawn IDs to ignore replies already in flight. The receiver discards unused staging if acceptance crossed a withdrawal. Both endpoints need this update for withdrawal to preserve the connection.
3. The scanner drives up to three simultaneous pinned HTTPS POSTs to `/uft/1/data/{batchId}/{index}`. Each uses the session bearer credential and an exact `X-Start` offset. When the scanner sends, the request body carries the approved range and the listener answers 204. When the scanner receives, the listener sends `start` after validating acceptance, then the scanner requests each range with an empty body and checks the response offset and length. Only authorized indices can be consumed and each is usable once.
4. The sender reports `sent`. After every selected file has passed the staged-file checks below, the receiver returns `saved` with the digest of the approved selection. The sender validates it and replies `confirmed`. Both peers can now offer another batch in the same session. Loss of the confirmation preserves saved files. Disconnect, cancellation during transfer, malformed messages and transfer errors close the session and discard unfinished files.

The [session state machine](../app/lib/session.dart) also accepts authenticated, reliable ordered WebRTC data channels. Either side can send after the channel opens. The same offer, approval and receipt checks run over that channel. Binary chunks are at most 16 KiB with 512 KiB of unacknowledged bytes. Cumulative credits follow disk writes. The local integration test exchanges SDP in memory. Production Cloudflare signaling and internet discovery are outside this test.

### Earlier single-direction peers

The original download protocol remains available for earlier versions. The device showing the QR sends and the scanner receives. Requests are POSTs under `/uft/1/`. Only batch `accept` carries a body. Authorization is a bearer credential in a header. Responses are marked no-store.

| Action | Requirement and result |
| --- | --- |
| `prepare-download` | Invitation token plus `X-Session`. The first valid claim consumes the invite. Return sessionId and a fresh access credential. A ready offer returns 200 with a `files` map of 1–1,000 opaque file IDs to `fileName`, byte `size` and SHA-256 `hash`. If no file has been offered yet, return 202 without metadata. |
| `offer` | Only the claimed peer can check a pending offer. The waiting receiver polls every 800 ms until it gets the offer, cancels or reaches the two-minute limit. Reuse the pinned connection where possible. A transient network failure permits one retry of the read-only poll. The QR claim and download requests are never replayed. |
| `status` | Claimed peer can check that the sender is still waiting. All subsequent operations use the access credential. |
| `accept` | For a batch, submit the nonempty JSON array of selected IDs once. Reject duplicate or unknown IDs. Only these files become downloadable. |
| `download/{fileId}` | One whole-file response of the advertised length for a small file or a legacy transfer. For a single offer, the first valid download requests acceptance. |
| `download/{fileId}/part/{index}` | One response for the designated range of a negotiated large file. Each index is 0, 1 or 2 and may be claimed once. Check `X-Start` and `Content-Length` for each negotiated download. |
| `decline`, `cancel`, `failed` | Terminate the session. Decline is available before download. Either user can stop an active transfer. |
| `saved` | Only after all selected data has been sent, present the matching hex digest in `X-SHA256`. For one saved file use its hash. For several, hash the compact UTF-8 JSON array of `[id,hash]` pairs in offer order. Acknowledgement closes the session. |

**Capability negotiation.** New receivers include `X-UFT-Transfer: batch-ranges-v1` on `prepare-download`. A supporting sender echoes `transfer: "batch-ranges-v1"` in its JSON. Without agreement the peers use one whole-file request. A legacy claim on a pending batch returns 409 without consuming the invitation. When a legacy receiver paired first, the sender must choose a single file or restart with an updated peer. QR, certificate verification and the existing website and Worker contracts are unchanged.

For older single-use transfers, the wait for files remains two minutes. Once files are offered, this app allows one minute for approval. New sessions start with pairing and wait for either side to select files.

An offline invitation requires an HTTPS listener on a private address belonging to a Wi-Fi or hotspot interface, or to Ethernet on desktop. Internet validation and discovery are independent of this check. A private address on a cellular or VPN interface alone cannot authorize a LAN invitation. The Windows runner supplies active network interface indices from [the system interface table](https://learn.microsoft.com/en-us/windows/win32/api/netioapi/ns-netioapi-mib_if_row2). Other platforms use recognized interface names. Unusual device or adapter names can require additional support. A mobile-data-only invitation depends on the future internet pairing service.

Each unused invitation is valid for five minutes. The app listens to platform connectivity events, rechecks eligibility immediately before displaying the QR, checks every two seconds and rechecks at claim. Network events, changed addresses and expiry close the old listeners and rotate the credentials. With no LAN address, the app keeps the hotspot prompt visible and retries every three seconds. Active pairs are excluded from rotation. If the OS suppresses an event and the eligible address set is unchanged, the invitation still rotates at expiry.

### Scheduling and storage

The sender pre-hashes each source. The scanner queues one job per selected file up to 50,000,000 bytes, including empty files. Above that boundary it queues three non-overlapping ranges with exclusive offsets `floor(size × i / 3)` for boundaries 0 through 3. The threshold applies per file. Three workers share the queue, taking the next job as each finishes. The listener also limits active data requests to three, claims the approved route before opening a file and rejects replays. Data connections can be reused. Control requests can proceed independently, including cancellation.

Write chunks to one random staging file per destination in a fresh transfer directory. Serialize seeks and writes for each file. Each worker waits for its write before reading further. A file is flushed, closed, checked for exact length, reread for SHA-256 and renamed only after its final part finishes. Duplicate names receive distinct paths. On failure, stop remaining downloads, delete unfinished files and keep verified saves. If the final receipt fails, keep all verified files. Retry uses a new invitation and starts at byte zero. Crashes and forced termination can leave staging files.

## LAN transport evaluation

Keep pinned HTTPS as the default LAN transport. The [desktop comparison](TRANSPORT-EVALUATION.md) demonstrated an offline WebRTC data channel after a single authenticated HTTPS signaling exchange. With outbound UDP restricted, the UDP-only build could signal but could not open a channel. Direct ICE-TCP succeeded under the same restriction. Both WebRTC variants still needed authenticated local signaling. The experiment lives in [evaluation/](../evaluation/README.md) and adds no dependency to the app.

Share offer review, progress, staging, integrity verification and receipt handling across transports as the internet path develops. Keep each transport's connection setup and flow control separate. The [three-connection HTTPS experiment](PARALLEL-HTTPS.md) motivated the negotiated LAN extension above. An interrupted transfer still requires a fresh invitation and acceptance.

## Target design

## One scan, two connection paths

~~~mermaid
flowchart TD
  A[Either device opens a local HTTPS listener] --> B[Display a short-lived invitation]
  B --> C[Other device scans and validates invitation]
  C --> D{Verified local endpoint reachable?}
  D -->|Yes| E[Establish authenticated LAN session]
  D -->|No path| F{Both peers can reach signaling?}
  D -->|Identity or invitation rejected| X[Stop and request a fresh invitation]
  F -->|Yes| G[Signaling plus STUN and ICE]
  F -->|No| H[Suggest shared Wi-Fi or hotspot]
  G --> I{Direct WebRTC channel established?}
  I -->|Yes| J[Check peer identity and close signaling]
  I -->|No| K[Explain direct connection failure and offer retry]
  E --> L[Either peer selects and offers files]
  J --> L
  L --> N[Other peer reviews the offer]
  N -->|Accept selected files| M[Stream, verify, save and confirm]
  N -->|Decline| L
  M -->|Stay paired| L
  H -->|Network changed| B
~~~

## Invitation

Either peer may show the QR. The scanner may be on another network with overlapping private addresses. A device name is for display only. Proposed logical fields are listed below. Freeze the actual encoding after testing size and scan reliability.

| Field | Use |
|---|---|
| Version and protocol identifier | Reject unrelated codes and unsupported versions before network access. |
| Session ID, expiry and single-use pairing capability | Bind all operations to the displayed invitation. Enforce expiry and one accepted peer on the listener. |
| Optional device label | Display a short, sanitized name. |
| Local endpoints | A bounded list of live LAN IP addresses and HTTPS ports. Include usable IPv6 where supported. Never include the Wi-Fi password. |
| TLS certificate fingerprint | Pin the local listener’s session certificate before sending the pairing capability or file metadata. |
| Optional internet room ID and pairing identity | Reference a short-lived signaling room. Bind the WebRTC peer identity to the invitation. The service address comes from app configuration. |

Do not embed file listings, public IP guesses, private keys or durable credentials. STUN discovers mapped endpoints for the actual WebRTC connection when needed. Never log the full QR, SDP, invitation, secrets or peer addresses. Use established platform cryptography and reviewed pairing mechanisms. Keep proof of possession separate from the public room ID.

## Connection manager

1. Start the local listener on appropriate local interfaces. A QR must remain available if the signaling service is unavailable. Skip online setup entirely when offline. If internet pairing is offered, the sender can register a pending room in parallel so it can receive a join request. Clearly refresh an invitation when endpoints change. Do not wait for a Worker response before permitting LAN pairing.
2. Validate the scanned format, expiry, address scope and port range. Limit endpoint count and probing time. Try only eligible LAN endpoints. Do not follow redirects or accept arbitrary URLs from the code. The matching certificate determines the intended device. Avoid a global “accept any certificate” override.
3. Prefer the first authenticated LAN connection. A failed candidate on an overlapping subnet receives no metadata or secrets. If identity cannot be established, fail closed. An explicit rejection or identity failure must never trigger a weaker fallback.
4. On ordinary LAN unreachability, try the invitation’s internet path if available. Both sides must reach the signaling service. Avoid treating a Wi-Fi icon, SSID, matching IP prefix or stale QR flag as proof of connectivity. If the sender was offline when the invitation was made, refresh it after network changes.
5. Claim one transport for the session, cancel other attempts and close unused resources. Invalidate the invite after acceptance. Keep the active transfer separate from invitation expiry.
6. On failure, distinguish offline, signaling unavailable, expired, directly unreachable and authentication failure. See the [user messages](../PRD.md#failure-experience). After joining a hotspot, refresh addresses and scan again.

## Online flow

- The existing Worker handles signaling. [Cloudflare STUN](https://developers.cloudflare.com/realtime/turn/) is a separate service at `stun:stun.cloudflare.com:3478`. The linked page also describes TURN, which is excluded here.
- A single QR cannot carry the scanner’s future answer back to the first peer. Use an authenticated, temporary WebSocket session for offer, answer and ICE candidates. Keep application data, file names and file chunks out of signaling.
- Preserve `/v1/create` and `/v1/join` for the website. The proposed native interface uses separate `/v2/create` and `/v2/join` routes. These are proposals, not deployed endpoints. Versioning here is independent of LocalSend's protocol version.
- Keep per-room state minimal, expire unused invites, bound negotiation separately after join, and apply rate and message-size limits. Do not rely on an Origin header as proof of a native client’s identity.
- Use a reliable ordered [WebRTC data channel](https://developer.mozilla.org/en-US/docs/Web/API/WebRTC_API/Using_data_channels). Configure only STUN. Check candidate types and selected pair where available. Reject relay paths and close failed sessions. Normal STUN discovery alone does not prove a connection works.
- Prefer [incremental ICE exchange](https://webrtc.org/getting-started/peer-connections) in v2. This requires changing the message contract on both peers and the Worker. Keep signaling open through negotiation, then close it once both peers have a verified data channel. Keep v1 behavior intact.

## Transfer engine

Use one transfer state machine independent of the transport. Suggested states are `offered → accepted → transferring → verifying → completed` with explicit rejected, cancelled and failed exits. Track files separately so a failed final file cannot erase earlier successes.

**HTTPS on LAN.** The normal LocalSend upload flow has a receiver-hosted server. Our QR display device hosts the endpoint for both uploads and reverse downloads. Study [LocalSend v2.2 section 5](https://github.com/localsend/protocol/blob/62bd3406ec80d62f2ed46269cdc06c4dcc391083/README.md#5-reverse-file-transfer-http-aka-download-api). Its browser flow uses HTTP. For two native clients use pinned HTTPS, explicit selection and authorization per file. Document any changes to the wire format. A successful transfer between our clients does not prove LocalSend interoperability.

**WebRTC over the internet.** Map offer, selection, cancellation, transfer, completion and errors onto bounded control messages and binary chunks. HTTP routes cannot run unmodified over a DataChannel. Respect message-size limits and backpressure. Stream files from disk, bound in-flight data, wait for receiver progress and propagate cancellation in both directions.

**Both paths.** Treat filenames as untrusted. Confine writes to the chosen destination, reject path traversal, resolve collisions, and use temporary files. Compare exact length and SHA-256, then finalize only after verification. Report sender success only after the receiver confirms the save. Keep incomplete data separate and remove it on cancellation unless explicit resume support is added.
