# GlobalSend · Product requirements

## Outcome

A person can send a file or a set of files to a second device without signing in, searching a list of nearby strangers or uploading to cloud storage. The app chooses the route. The user knows which device will receive the files, which network is in use and whether the transfer completed.

Target Flutter clients on Android, iOS, Windows, macOS and Linux. Start with two desktop instances for repeatable tests and prioritize Android to Windows for the first physical-device check. Both are proposed development choices. No platform is dropped.

## Decisions from the product discussion

- Pair before choosing files. All devices display a QR. Mobile devices scan. Desktops can initiate pairing from a list of nearby app instances. Once paired, either device can send a batch. Use the same file workflow over local HTTPS and direct WebRTC. QR pairing must work without discovery.
- Prefer authenticated direct HTTPS on an existing LAN, including Ethernet and hotspots. This must work with no internet.
- Share up to three simultaneous HTTPS downloads across a LAN session. Send each file of at most 50 MB (50,000,000 bytes) whole. Split larger files into three contiguous ranges when both peers support it. Schedule multiple approved files on the same three connections, regardless of their combined size. Retain single-file transfers with older peers.
- When a LAN route is absent or unreachable, use a live native invitation to negotiate direct WebRTC through a separate Jeerovan Cloudflare Worker and STUN. Preserve website v1 behavior. A rejected invitation or a failed certificate check ends the attempt. Show whether the current QR supports local pairing, internet pairing or both in internet-enabled builds.
- Bound public v2 signaling use on the server. Reserve separate capacity for creating and joining rooms, throttle unsuccessful joins and limit waiting rooms per address. Do not require attestation, installation IDs or public IP matches. Allow slow pairing to continue while it makes progress, subject to a hard deadline. Keep offline pairing and established direct sessions independent of these limits.
- **No TURN, file relay or cloud file storage, including as a fallback.** A failed direct connection is a valid result. Do not proxy files through the pairing service.
- When the devices cannot reach each other, offer retry and explain how to use a hotspot. Do not assume the user has a VPN.
- Follow LocalSend’s transfer workflow, reusing implementation where appropriate. Compatibility with unmodified LocalSend clients has not been requested or verified.
- No mandatory account or persistent user directory. Keep transfers local to the two endpoints.

## Main journey

1. **Pair.** Show network status and time remaining above a large QR whenever a usable invitation exists. Offline Wi-Fi, hotspots and wired desktop LAN remain eligible for local pairing. Without either route show **Turn on a Wi-Fi hotspot**. With a live internet room, show six private words under the QR without a heading. Enter the other device’s words and press **Join**. Keep **Scan QR** at the bottom on phones and tablets and **Nearby devices** on desktops. Show a lock followed by **Encrypted**. Selecting a nearby device requires matching comparison codes and one **Allow** tap. A declined or ignored request must leave the recipient available. Authenticate the peer before enabling file selection.
2. **Select and send.** Either device may select one or more files, including previous sends. Let the sender review names and available sizes while the app prepares hashes locally. On Android, show the selection and progress during the private copy. Calculate each hash in that pass. Enable **Send** once the batch is ready. For an unchanged prepared copy, Send requests approval directly. Send only metadata before acceptance. Permit one outstanding batch at a time.
3. **Review.** Identify the local sender and receiver for each offer, regardless of which device scanned. Let the recipient accept all files, a nonempty subset, or decline. Always offer repeat downloads. Show one **Accept** button. Resolve the system destination automatically. Never inventory or hash previous saves or the destination. Explain where files will go and that a writable same-name file may be replaced without another prompt. Cancelling preparation, withdrawing an offer, declining or reaching the one-minute approval deadline keeps both devices paired. Only the sender can retry the selection. Every retry requires fresh approval, even if a previous destination or permission request is still pending.
4. **Transfer.** Use the sending or receiving heading to show direction. Beneath it, show only the other device’s name when available. Keep connection types and session codes out of the paired view. Show per-file and overall progress, speed and cancellation. Stage files separately. After verifying each file's size and SHA-256, use the platform destination and replace an allowed same-name regular file automatically. Use Downloads on Windows, macOS, Linux and Android. Use the app’s Documents directory in Files on iOS. On phones prefer the gallery for supported photos and videos and fall back to the document destination on rejection. Show the final destination per saved file. Leave private files from earlier versions in place. Preserve unrelated files, directories, links and the old copy of an unfinished file. Confirm the verified save to the sender. Either device can cancel a batch in progress over paired HTTPS or WebRTC. Keep the session connected, discard unfinished files and preserve verified saves. Only the sender can retry the selection, with fresh approval. Let the recipient tap any verified file to open the exact saved copy. Show its final name. Omit **Share or export**. If opening fails, give a clear message or an app chooser and allow another attempt. **Done** returns to the paired session, where either side can send again.
5. **Return to pairing.** When a session ends or a transfer stops without a live pair, return directly to the home screen and renew the QR. Show the reason for an interruption there until the network changes or a new pairing starts. QR expiry alone keeps the message. Keep access to verified files from a partial batch. Preserve completed receipts and the sender’s retry option while paired.

## Failure experience

| Condition | Suggested message and actions |
|---|---|
| No reachable LAN and one or both devices offline | “Connect both devices to the same Wi-Fi, or turn on a hotspot on one device and join it from the other. Scan the new code when it appears.” Offer network settings and retry. |
| Signaling unavailable | “The pairing service is unavailable. Try again or use the same Wi-Fi.” Keep LAN available. |
| Direct WebRTC connection fails | “We couldn’t connect the devices directly. A VPN, firewall or network restriction may be blocking the connection. Try another network or a hotspot.” Offer retry. |
| Invitation expired, already used or cancelled | “Ask the sender for a new QR code.” |
| Identity mismatch | “We couldn’t verify this device. Scan a fresh code from the sender.” End the attempt. |
| Storage full, file changed, integrity failure or disconnect | Identify the affected file and cause when known. Keep verified files. Offer retry for incomplete files. |

## Release criteria

- A LAN transfer succeeds with internet disabled on both devices, including a phone on Wi-Fi paired with a wired computer. No external account, STUN or signaling is needed.
- Matching Wi-Fi names alone never establish trust. Client isolation, duplicate private addresses and changed networks produce understandable outcomes.
- A successful internet transfer uses direct WebRTC. Confirm that no selected ICE candidate is a relay and signaling can close before file transfer finishes.
- After approval, paired native apps should use the same file handling over LAN HTTPS and direct WebRTC. Group small writes up to 256 KiB per active range. Negotiate Zstandard and compress only when it saves more than 10%. Keep poorly compressible blocks and transfers to older peers raw. Measure progress, speed and integrity against the original file. Reject malformed blocks without saving the file.
- A blocked direct path ends in actionable guidance. No TURN URL, fallback proxy, background file upload or misleading success.
- Cancel, reject, partial selection, duplicate names, zero-byte files, Unicode filenames, low storage and damaged payloads have explicit tests. Large file handling uses bounded memory.
- Identify file content by its full SHA-256 digest. Renaming a file preserves its content identity. Changing its bytes changes that identity even if the name and size stay the same. Verify every accepted copy. Keep same-name entries in one batch distinct without overwriting unrelated numbered copies.
- **UI-01** Use the system light or dark Ivory appearance throughout the app, including launch surfaces, focus, selection, errors and feedback. Keep the QR dark on a light field with clear margins. Maintain contrast and preserve camera and user content.
- **UI-02** On phones, group the current task with a reachable primary action. Keep actions usable at narrow widths, with large type, during rotation and with the keyboard open. Allow a direct portrait pull at the top to bring the heading within reach. Retain that space until the user scrolls up or geometry changes. Keep bottom controls fixed and turn reach off in landscape.
- **UI-03** Show the matching-code request, role, selected files, progress and results distinctly. Preserve approval gates, the native Back gesture, cancellation and retries. A press applies only to the request or offer shown when it began. A replacement requires a fresh tap. Appearance changes must preserve pending edits, selections and connection state.
- **PAIR-01** One pairing permits sending in both directions. Cover either peer sending first, selection, decline, simultaneous offers, cancellation and disconnect. The device hosting a hotspot may be the receiver.
- **PAIR-02** On Android and desktop, advertise and detect nearby instances on connected Wi-Fi and Ethernet, including when a phone also has cellular data. Stop discovery on local network loss, pairing and mobile backgrounding. Remove stale peers and resume on return. Never advertise QR credentials, system hostnames or file metadata. Keep the list off mobile screens and the camera off desktop screens.
- **PAIR-02-iOS** Defer iPhone and iPad discovery until Apple approves multicast and a signed build passes device testing. Keep QR display and scanning, offline LAN transfers and online six-word pairing available without discovery. Either device can send once paired.
- **PAIR-WORDS** Generate six random English words using the BIP-39 vocabulary. Accept full words, their unique four-letter prefixes and shorter words in full. Show the six words, input and **Join** together only while the online invitation is valid. Hide all three during renewal or loss of connectivity. Replace words when the online invitation changes and expire both entry methods together. Keep QR secrets and words off the Worker and out of discovery. QR sharing and importing from a file are retired.
- **PAIR-04** Give each installation a locally saved, editable public name. Explain visibility when renaming. Show names in the desktop list, the pairing request and the active LAN session. Names must survive QR renewal and restart. Support unnamed older peers and keep certificate and code verification independent of the name.
- **PAIR-03** A nearby listing grants no access. Check the selected peer’s certificate and require matching-code confirmation before establishing a session. Keep file acceptance separate from pairing. Test desktop to desktop and desktop to mobile.
- Show the current transfer role and actionable errors. Do not collect, print, display or export a session log in any app build.

## Scope boundaries

Optical file transfer through animated QR frames, flashlight messaging, clipboard sync, calling, translation, whiteboards, mandatory Bluetooth discovery and automatic hotspot provisioning are outside the first release. QR carries pairing information only. Resuming from a byte offset and remote invitation links are later options. Retry from the beginning is acceptable for the first slice.
