# Implementation and verification plan

The first goal is one working, offline transfer. A release requires the direct internet path as well. Keep planning and production deployment separate.

## 1 · Offline LAN slice

- [x] **LAN-01** Record the installed Flutter and Dart versions, available targets and any actual toolchain gaps. Confirm the current folder before writing.
- [x] **LAN-02** Inspect the [pinned LocalSend files](../references/README.md). Assess using the upstream tree versus porting the relevant parts. Record the choice and preserve upstream licensing and attribution. Keep the handoff files when initializing the project.
- [x] **LAN-03** Support QR display on every device, scanning on mobile and Wi-Fi selection on desktop. Use real files, a native picker and a temporary destination.
- [x] **LAN-04** Write tests for invitation parsing, expiry, reuse, cancellation, fingerprint mismatch, overlapping subnets and choosing a reachable interface. Inject time and endpoint checks to make failure tests deterministic.
- [x] **LAN-05** Implement one sender-hosted local HTTPS endpoint. Pin its certificate using the QR fingerprint and authenticate the session before exchanging metadata. Keep secrets out of logs. No central discovery, STUN or cloud dependency on this path.
- [x] **LAN-06** Stream one approved file to a temporary destination. Verify length and SHA-256, finalize, send the completion receipt and close the listener. Show progress and support cancellation.
- [x] **LAN-07** Prove a byte-identical transfer with two local endpoints and internet unavailable. Include an automated loopback test with a real TLS connection and a rejection test. Aim for two app instances as well. Record which parts required a physical camera.
- [x] **LAN-08** Show actionable hotspot guidance for disconnected peers. After a network change, rebuild the invite. An invitation created on the previous network must not authorize a new session.

### Evidence · 25 December 2026

LAN-01 through LAN-08 record the original single-file slice. See LAN-09 through LAN-11 below for the current batch extension. Physical-device validation remains open. See [the LAN protocol and port decision](ARCHITECTURE.md#milestone-1-decision-and-wire-format) and [app instructions](../app/README.md).

- **LAN-01** Confirmed the supplied workspace, which began without Git history. Both Windows 11 x64 and Debian 12 x64 used Flutter 3.50.2 and Dart 3.14.2. Windows also has Visual Studio Community 2022 17.14.29 and Android SDK 36.0.0. ADB listed no phone and no Android emulator was available. No Apple build host was used.
- **LAN-02** Adapted the LocalSend v1.19.1 prepare-download, file ID and streamed-writer flow in Dart. The [attribution](../app/THIRD_PARTY_NOTICES.md) and byte-matched upstream Apache license are bundled. All 14 reference snapshots matched their recorded blob prefixes. No Jeerovan service or deployed Worker changed.
- **LAN-03** The desktop integration test checks the QR above **Nearby devices**, decodes the QR in memory and exercises pairing, approval, verified files and receipts. Native file dialog choices are fixtures. The [Wi-Fi check](../app/README.md#wi-fi-integration-tests) selects an advertised peer. `integration_test/preview_test.dart` captures the [desktop screen](desktop-preview.png) using a non-pairing sample.
- **LAN-04 to LAN-06** From `app/`, `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test integration_test` and `flutter analyze --no-pub` passed. `flutter test --no-pub -r expanded` passed all 20 tests on each OS. Coverage includes malformed and expired codes, changed addresses, incorrect pin and token, overlapping endpoints, concurrent claims, replay, rejection, sender and receiver cancellation, same-size corruption, failed destination, empty Unicode file, QR PNG decoding, pre-file pairing, automatic refresh and simulated BGRA camera frames.
- **LAN-07** `dart test/local_peers.dart` and `dart test/local_peers.dart --lan` each ran two Dart processes on Windows. Each receiver checked all 8,388,608 bytes and each sender received a verified-save receipt. Both passed again in a restricted shell where an external HTTPS request to pub.dev failed with curl exit 7. The loopback fixture maps a synthetic private address onto the local test endpoint. The LAN fixture uses the advertised interface.
- **LAN-08** A simulated network event replaced the unclaimed QR and rotated the pin, session ID and token. An active pair survived a repeat event. The listener also polls addresses every two seconds and checks at claim. Actual Wi-Fi switching remains untested.

### Two-machine desktop check

The Windows and Debian Flutter integration apps each acted as sender and receiver. The [test fixture](../app/integration_test/desktop_test.dart) decoded the displayed QR in memory and passed its contents over SSH through private FIFOs. Only pairing used that path. Each app exercised its normal local HTTPS client, pinned certificate, sender approval to offer a file, receiver acceptance and verified save receipt. Both receivers checked all 1,048,576 bytes against the expected fixture. The test bypassed physical cameras and supplied native picker selections. The PCs remained on their existing network. During a repeat run Windows failed to attach the debug runner while a release build was running. Repeating separately passed both directions.

### Original single-file builds

Windows and Debian `flutter build windows --release --no-pub` and `flutter build linux --release --no-pub` passed. All 21 files in the Windows archive matched their release counterparts by SHA-256. The Debian archive was compared to the Linux release bundle before copying. The native Windows window was launched and confirmed responsive. Integration tests use test builds.

Android `flutter build apk --debug --no-pub` passed and `apksigner verify` succeeded. The manifest includes network and camera permissions. Audio recording and shared-storage write permissions introduced by the camera dependency were removed. No physical install or optical scan was performed.

| Original single-file artifact under app/build | Historical SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-QR.zip` | `4859802b4ae832a5b99016fce9f7546246e230a9f20ef476e25cb342395d756d` |
| `Universal-File-Transfer-Debian-x64.tar.gz` | `cf09fdbde862ae44055dbc12a1e657ab76ef91ac626af7a7a29eadd4c10f7286` |
| `app/outputs/flutter-apk/app-debug.apk` | `9c518fb7fbedb221bb7f90875cc7c3eb6cd9c025745326ac0e8365948dd05e67` |

**Open hardware check.** Verify physical camera scanning and real picker dialogs on desktop. Switch actual networks and test an offline hotspot in both directions. Check a Windows PC and Android phone with internet disconnected, including wired plus Wi-Fi, cancellation and byte equality. Check iOS certificate loading and storage and macOS entitlements on Apple hardware. The LAN checks do not establish internet-transfer or release readiness.


Suggested Flutter checks from the implementation package are `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze` and `flutter test`. Use the selected upstream checkout’s documented commands for any Rust, generated code or workspace dependencies. Build or run on available targets. Record commands, results and gaps.

### Transport evaluation · 25 December 2026

- [x] **LAN-EVAL-01** Compare the app's existing HTTPS file path with an offline direct WebRTC prototype using the [product routing requirements](../PRD.md#decisions-from-the-product-discussion). Native release processes on Windows and Debian verified 100 MB twice, 1 GB and 5 GB in the forward direction, plus 10 MB in reverse for each protocol. Both cancelled, cleaned up and then transferred a new file. See the [measurements, procedure and limitations](TRANSPORT-EVALUATION.md).
- [x] **LAN-EVAL-02** Verify both paths without internet using isolated Debian network namespaces. Repeat with outbound UDP blocked. HTTPS worked. The UDP-only data channel timed out before payload. The separate build with direct ICE-TCP verified 1 MB and 100 MB under the same restriction. The ordinary mixed-candidate control selected UDP. Direct WebRTC over TCP also verified 100 MB from Windows to Debian and 10 MB in reverse. The app's 20 tests and the benchmark candidate test passed. All three Flutter configurations passed static analysis.
- [ ] **LAN-EVAL-03** Verify the final receipt during sender shutdown through the real GUI. Immediate-exit benchmark controls reproduced a lost acknowledgement after verified save. Test repeated large transfers on phones and faster networks before considering a LAN routing change.

- [x] **LAN-EVAL-04** Compare [one and three HTTPS connections](PARALLEL-HTTPS.md) for a single file. Both verified 100 MB twice and 1 GB once from Windows to Debian, plus 10 MB in reverse. Three sockets reduced 1 GB verified-save time by 27.8% with a higher observed receiver memory peak. Both modes cancelled and verified a new file. One initial setup failure was retained. All 30 tests passed in the disposable patched copy.
- [ ] **LAN-EVAL-05** Before release, test phone memory, cancellation under contention, one stalled range, an actual older app build and wired or hotspot throughput. Limit all new test files to **1 GB (1,000,000,000 bytes)**.

The [benchmark](../evaluation/README.md) is separate from the app. Keep the current HTTPS default for LAN. The isolated tests do not complete the internet or hardware milestones below.

## 2 · File-transfer completeness

- [x] **LAN-09** Apply the [per-file threshold](../PRD.md#decisions-from-the-product-discussion) and the three-response session limit. Check real pinned HTTPS at the threshold, uneven ranges, single-file compatibility, source corruption, cancellation and cleanup.
- [x] **LAN-10** Support multi-file selection, approval of a subset, decline, aggregate and per-file progress, duplicate names, empty files and verified saves. Reject unapproved downloads and replays.
- [x] **LAN-11** Confirm mixed batches on Windows and Debian with the desktop integration harness and verify both release builds.
- [ ] Add folder selection where platform APIs permit it.
- [ ] Test Unicode and duplicate names, empty files, read-only folders, path traversal, disk full, corruption, interruption and a file larger than the in-memory buffer budget.
- [ ] Confirm bounded memory and backpressure with a deliberately slow writer. Report per-file outcomes and allow retry. Check that a partially received file never appears as completed.
- [ ] Test the same LAN without internet, wired desktop plus phone, hotspot in either direction, guest isolation, expired code and stale IP after rejoining. Record the sender and receiver operating systems for each run.

### Batch verification · 25 December 2026

- **LAN-09** All 32 Flutter tests passed on Windows and on Debian. The Debian run used `unshare -Urn` with only loopback enabled and verified the absence of a public route. Windows also passed static analysis and formatting. Real TLS at 50,000,000 bytes had one active data response. At 50,000,002 bytes it had three, with a length and digest match. The 50,000,001-byte case checks exact range arithmetic. A receiver without the extension used one response. It could not consume a batch invitation. The benchmark keeps `https` for the baseline and uses `https-auto` for the app policy. Its analysis and candidate test passed. No new throughput comparison was run.
- **LAN-10** A nine-entry offer saved eight selected files including an empty file and a duplicate name. Tests cover concurrent cancellation, corrupt input, preservation of earlier verified files, rejected replays and early receipts. The desktop test uses real controls with supplied file-dialog choices. A Flutter assertion exposed a panel background that hid tap feedback. The panel now uses Material.
- **Recovery** Reverse pairing sometimes stopped while polling a pending offer. After the fix a test server dropped one response, then returned the offer on a new pinned connection after exactly one QR claim. Another test exposed intermittent failure reading a generated QR. One of 120 synthetic exports failed initially. All 120 decoded after adding a square grid fallback. A repeatable fixture is in `app/test/qr_test.dart`. An intermediate diagnostic run ended when the foreground runner hit its five-minute timeout. The final run used a background job with a bounded wait.
- **LAN-11** Windows and Debian ran `integration_test/desktop_test.dart` with the same source, supplied file dialogs and an in-memory QR exchange over private SSH pipes. Both apps sent six files and both receivers saved the five chosen via the selection model. Each receiver checked the output count and verified 51,376,258 bytes across five files, including a 50,000,002-byte file and an empty file. Both senders received confirmation. Debian sampled three simultaneous connections to the same app port in each direction. Both integration processes exited 0. A separate Windows test tapped the actual checkboxes and saved exactly one of two files. The two-machine test used the existing LAN. The isolated network test used local endpoints.

### Earlier batch builds

The Windows and Debian release bundles and the Android debug APK built with `--no-pub`. All 21 extracted Windows files matched the release directory by SHA-256. The release window opened and responded. Debian’s archive compared equal to the Linux release directory and its copy on Windows matched the original SHA-256. Android passed `apksigner verify`. The APK below supersedes the original debug APK at the same path. The app integration tests used test builds. Physical mobile checks and Apple builds are still open.

| Earlier batch artifact under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Batch.zip` | `3e6906cbcc0800a99bef60bae3d0dbb708b22bc8f94c3bc85f83a2bfd8b09104` |
| `Universal-File-Transfer-Debian-x64-Batch.tar.gz` | `b3ee3701ce74beaa11e57e8e6752b0e671eb85f64a9e0e0023c0925d35060b62` |
| `app/outputs/flutter-apk/app-debug.apk` | `c558d29c0fa81526b8cf3c6f2a278bb73bd9c04d0c400f794f44bf0722e805fd` |

### Pair before selection · 25 December 2026

- [x] **SESSION-01** Show **Scan QR** below the mobile invitation. Disable local file selection until pairing. Either device may then select a batch. Require the other device to review the list and explicitly accept a nonempty subset.
- [x] **SESSION-02** Maintain one session across offers in either direction, completion and decline. Keep the three-request LAN cap, split files strictly above 50,000,000 bytes and preserve verified saves. Reject replay and wrong certificates. A crossed offer never counts as acceptance. See [the paired protocol](ARCHITECTURE.md#paired-sessions).
- [x] **SESSION-03** Run this workflow over a real ordered WebRTC data channel with local test signaling. The [Windows integration test](../evaluation/integration_test/session_test.dart) connected two native peers through in-memory SDP on a private interface. Both models selected three files and verified just the two accepted files, including an empty file and 800,003 bytes. Neither STUN nor the production Worker was involved.
- [x] **SESSION-04** Verify the test builds for manual use. The Samsung A30 installation matched the signed debug APK by SHA-256. After waking the display, Android reported a running, focused activity. The Windows release opened a responsive window with a local listener. Its Flutter payload matched the verified ZIP. A physical scan and transfer between the A30 and Windows remain manual checks.

- [x] **SESSION-05** Check a full return trip on the physical LAN. The Windows display passed one invitation to the Debian scanner through a private test pipe. Debian sent first. After **Done**, Windows sent back over the same session. Both receivers selected five of six files, checked every byte of the 51,376,258-byte selection and confirmed the count. Each sender received confirmation. The control pipe carried one invitation and a synchronization marker. The app used direct pinned HTTPS for files. This run supplied native picker results and bypassed optical scanning.
- [x] **SESSION-06** Verify the real desktop UI independently on Windows and Debian. Both apps received a single file from the earlier protocol and tested both directions with newer peers. Tests tapped checkboxes on the review screen. Debian exposed a test assumption about concurrent save order. The corrected fixture checks each file by name and exact contents. The [Windows preview](desktop-preview.png) uses an inert sample.

All 42 app tests passed on Windows and in an isolated Debian network namespace with only loopback enabled and no public route. Both Flutter packages passed analysis. The app formatting check and the evaluation candidate test passed. New cases cover sending the mixed batch from either end, three simultaneous whole-file requests, interrupted writes in both directions, changed content, collisions between offers, QR replay, peer identity and a pre-pair selection attempt.

### Session builds

The Windows ZIP matched all 21 release files. The Debian archive matched its release directory and its digest after copying to Windows. The Android debug APK passed signature verification. This replaces the older debug APK in place. No production deployment changed.

| Session artifact under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Session.zip` | `bd9d9e1fdd467908190538957cf2f48bed7a086ff4e0093fafd67607d6bd8da6` |
| `Universal-File-Transfer-Debian-x64-Session.tar.gz` | `8e5dd16fe0d3f39d93d39c842db1cf0e49b89b75967476fcf385ef3206731e06` |
| `app/outputs/flutter-apk/app-debug.apk` | `b4b4c1564b299feb35c497972204e9bfb85094e8d850a4491242c3f3d2cbf2df` |

### Pairing screen update

- [x] **SESSION-07** Simplify the [pairing screen](desktop-preview.png) per the [pairing requirements](../PRD.md). The mobile QR and **Scan QR** remain together. A lock precedes **Encrypted**. The invitation refreshes automatically without manual refresh or QR download controls.
- [x] **SESSION-08** Verified automatic renewal before SESSION-24 restored the visible countdown. The loopback test advances the listener clock by five minutes and checks the new expiry, invitation ID, token and certificate pin. The network-change test checks that an established session stays open.

Windows passed analysis, 43 app tests and the desktop transfer and preview integration tests. The desktop test supplied the camera result. The release window opened with a listener, and all 21 files matched the ZIP. The A30 installation matched the signed debug APK below, which supersedes the previous APK. Android reported the app in focus with the QR, **Scan QR** and **Encrypted** and none of the removed labels. A physical camera scan between the A30 and Windows remains a manual check. The Debian build above predates this update.

| Pairing artifact under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Pairing.zip` | `23ddb708b8bfd8285e3fbcc109d61ae4da4c0e1b551695ce9e0569c03087a92a` |
| `app/outputs/flutter-apk/app-debug.apk` | `e7761b58616a85f0d0b73bb82f7382efc2d92b2124ca154713cd94bc85331df3` |

### Pending offers and session diagnostics

- [x] **SESSION-09** Keep the pair open across preparation cancellation, local source failures, withdrawal and decline. Both the QR display and the scanner can cancel and retry. The Windows desktop test uses real pinned HTTPS and supplies dialog and scan results. It checks sender-only retry, fresh approval and an open folder chooser during withdrawal. The native Windows WebRTC test repeats the cancel and retry sequence in both directions using local signaling.
- [x] **SESSION-10** Track the sender and receiver for each batch. The original implementation included troubleshooting logs, retired in SESSION-22. Tests check a simulated socket loss, private data exclusion, and late accept and decline messages crossing two withdrawals.
- [x] **SESSION-11** Expire only the pending offer after one minute. The controlled clock test checks that review is still open at 59 seconds and expires at 60. The opt-in Windows loopback test also waited one real minute with the existing 20-second WebSocket ping interval. Both endpoints reported expiry and saved nothing. The display then offered a file in the reverse direction and the scanner verified and saved it over the same pairing. Unused QR codes still renew after five minutes.

All 47 app tests passed on Windows. Both packages passed analysis and the changed Dart files passed formatting checks. The Windows release opened with a listener and matched all 21 files in its ZIP. The A30 package matched the signed debug APK in this table and opened on the pairing screen. These checks did not include an optical scan or manual cancellation on the phone. Update both peers before testing. Cancelling during an active transfer still ends the session and removes incomplete files.

| Retry artifact under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Retry.zip` | `2e69022f7e53bc071eac54f8c4be2dd1c074d3ca5156c431a9776f45c3e3525f` |
| `app/outputs/flutter-apk/app-debug.apk` | `9b12ed0286234fd614d3f415d5f213264afe85b4a89fc71cca58c89c61c16e82` |

The one-minute update supersedes the retry builds above. All 47 app tests and the additional real-time check passed. The Windows ZIP matched all 21 release files and the A30 installation matched the signed debug APK.

| One-minute approval artifact under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Approval.zip` | `262668ed7f5625fc406fa16bf000845732e0ec0fff4be96590d0584ff3e3d3be` |
| `app/outputs/flutter-apk/app-debug.apk` | `c9b68095ff5895ee22012a11f0ed1138bc9582a791aef1b99b271730d67b994f` |

### File identity and repeated sends

- [x] **SESSION-12** Use SHA-256 for [content identity](ARCHITECTURE.md#paired-sessions) and independent random IDs for each offered copy. The receiver marks previously verified content during review and forgets it on disconnect. Repeated copies, renamed files and files sharing a name and size require fresh approval.
- [x] **SESSION-13** All 48 app tests passed on Windows. A pinned LAN pair saved two identical entries independently, rejected an old approval ID and saved a repeated offer without overwriting earlier files. The Windows desktop integration test recognized a renamed file, treated changed bytes under the original name as new and checked that the session log omitted the digest. The native WebRTC test exercised both directions with local signaling, including a skipped file and two identical copies with only one approved. Both Flutter packages passed analysis.

The Windows ZIP matches all 21 release files. The A30 installation matches the signed debug APK below. This update supersedes the previous APK. The repeated-send tests above ran on Windows.

| File identity artifact under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Content.zip` | `4a3bd8267fe841d7c78c349e1555ea2107568e992599a0e7377480b2f8a21183` |
| `app/outputs/flutter-apk/app-debug.apk` | `108c82180fda9e911a9f07add0f4dcbd0bb64e3ed7d91766d0e8ff22a2f78048` |

### Automatic QR renewal

- [x] **SESSION-14** The mobile pairing screen offers **Scan QR** directly below the displayed code. Removed manual refresh and QR download. The [Windows preview](desktop-preview.png) uses a non-pairing sample. The desktop integration test decoded the displayed image in memory and verified pairing and transfers without a QR file.
- [x] **SESSION-15** All 49 app tests and static analysis passed. On Windows, the loopback tests simulated both a connectivity event and a lost and restored network address with no event. Unused credentials rotated and the paired-session check passed. Five-minute renewal still works. A physical Wi-Fi switch remains untested.

The Windows ZIP matched all 21 release files. The installed A30 package matched the signed debug APK below.

| Automatic QR artifact under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-AutoQR.zip` | `a57e43bbb9f99290f49f90559478d894c716229a3dcee412fb789146641c9b97` |
| `app/outputs/flutter-apk/app-debug.apk` | `eee38c0a094f360fbbcc09e30ed04b1d826b23ed21da9ee29da47bd8815f237f` |

### Wi-Fi discovery · 27 December 2026

- [x] **SESSION-16** Implement [PAIR-02](../PRD.md) after automatic QR renewal. Discover compatible app instances on connected Wi-Fi. Use a private IPv4 link for announcements and remove stale peers. The [native channel](../app/lib/wifi.dart) identifies Wi-Fi across all five targets.
- [x] **SESSION-17** Implement [PAIR-01 and PAIR-03](../PRD.md) after SESSION-16. Show **Nearby devices** on desktop. Pin TLS, display matching codes and require **Allow** on the receiving device. Continue through the existing bidirectional session and file approval flow.
- [x] **SESSION-18** Verify SESSION-16 and SESSION-17 on Windows, Debian and the Galaxy A30. Windows analysis passed with all 58 tests. The separate local-signaling WebRTC regression passed. The off-Wi-Fi component test supplied an absent Wi-Fi link. A regression with two distinct loopback addresses reproduced the original connection failure and passed after the client bound its source address before TLS.

Windows discovered the physical A30 over Wi-Fi. Both apps displayed the same comparison code before consent. The test tapped **Allow** on Android, verified that both devices offered file selection, then disconnected on Android and checked that its scan button returned. The phone released its UDP socket in the background and reopened it on resume. This run tested pairing and disconnect only. The installed debug APK matched the signed package by SHA-256.

Windows also discovered the Debian app over Wi-Fi. The test used private FIFOs to identify the expected listing, compare the rendered codes and synchronize the return batch. The endpoints came from discovery. Debian approved the Windows request, sent a batch and received the return batch within one session. In each direction the receiver accepted five of six files totaling 51,376,258 accepted bytes, checked the resulting directory and verified every byte. Both senders received confirmation. The test used a virtual display on Linux and supplied native file dialog choices. The Windows test took 5 minutes 44 seconds and Debian took 5 minutes 58 seconds. These debug integration runs include setup and checks.

The Windows archive matched all 20 release files. The Linux archive matched the Debian checksum and contained the executable and AOT library. Both packages exclude the retired desktop camera plugin.

| Wi-Fi build under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-WiFi.zip` | `bcfc6ab16b47ce8273e15f4caf21460162ed38f4c2de3243c059444e48eb134f` |
| `Universal-File-Transfer-Debian-x64-WiFi.tar.gz` | `a740da7bfa7498719369e43f36ee76b240c12448e2a9bb64350969eaeb23837a` |
| `app/outputs/flutter-apk/app-debug.apk` | `036ba8c5f24202b9c2fcbd57a653869c8b940d388c775df8142fc8cd8641467a` |

See the [discovery protocol](ARCHITECTURE.md#optional-wi-fi-discovery) and [hardware test commands](../app/README.md#wi-fi-integration-tests). Physical Wi-Fi switching, simultaneous cellular fallback on an offline WLAN and the two Apple builds remain open. iOS needs the multicast entitlement in the provisioning profile.

### Device names and desktop availability · 27 December 2026

- [x] **SESSION-19** Implement [PAIR-04](../PRD.md) after SESSION-17. Persist the editable public name for each installation. Show the name and platform in the desktop list, pass the name in QR invitations and pinned pairing requests, and display the peer name throughout the active session. Keep aliases out of diagnostics and authentication.
- [x] **SESSION-20** Keep a Debian release running in the active graphical session for manual testing. The earlier virtual-display test had exited, leaving no Debian listener. The Windows integration test twice detected the actual running Debian release by its Wi-Fi announcement and matched the displayed name and platform. The same test separately exercised approval and file transfers with a local named fixture.

All 62 app tests passed and static analysis found no issues. The physical Windows and Android test verified the advertised Android name, the Windows name in the request, matching codes, both names after approval and disconnect. A separate check of the running release windows verified that each desktop listed both the other desktop and the phone. The preview uses a sample name and non-pairing QR. Opening the installed app on the pairing screen is necessary after exiting or restarting the desktop session.

| Named build under app/build | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Names.zip` | `0b06152b136cc087801012027341548469a9fee6cccb405a8f4a4b779661579b` |
| `Universal-File-Transfer-Debian-x64-Names.tar.gz` | `47c7d80778cd49ce1ad009d11623294907f4d2306ed9026e2cc7b42a663e243e` |
| `app/outputs/flutter-apk/app-debug.apk` | `50f10a47c4148440f0d261f641deea2a5e19faf3cf5c441fe6ea2cc4d1b8d6d4` |

### Ivory appearance and mobile layout · 27 December 2026

Attempt `ivory-271226` covers UI-01 through UI-03 in the PRD. The local review directory is `app/build/ivory-271226`. The final source review passed all 18 cases. The original reports, earlier decisions and test receipts remain there for comparison.

| Pre-change submission | SHA-256 |
| --- | --- |
| `baseline/investigator.json` | `7d7faed62de5d3023ecc1d94277f9560080af4120e95dc0d895a67551caa051c` |
| `baseline/reviewer.json` | `9ca4f725eda750fddee2f9ca3b2fbd7865a87906754963d6a838404184b1ae17` |
| `candidate/tester.json` | `e6f1334688f1ae1b2876cd855908459ecf30dbedb2cc4f65e235a25e370b4f3f` |
| `candidate/spec.json` | `01b7b47336db33549f94e8b3d304d965ec9d73aa79a97305fa47f659df117e57` |

- [x] **UI-01** Apply shared system light and dark colors to Flutter surfaces, bars, controls, feedback and the launch resources. The [desktop](desktop-preview.png), [light phone](mobile-ivory-light.png) and [dark phone](mobile-ivory-dark.png) previews were rendered in the Windows engine. All three decoded to the exact inert sample. Android and Linux builds passed. Apple launch assets and source were checked locally.
- [x] **UI-02** Keep the mobile actions below a single scrolling review list. Retain portrait pull-down until upward scrolling or a geometry change. The horizontal drift regression and both keyboard timing cases passed, including rotation from 320 × 568 with large text. Camera refusal and unavailable states used a simulated scanner.
- [x] **UI-03** Keep pairing confirmation distinct from file acceptance. Check a long requester name, selective review of 18 files, empty selection, cancellation, retry and replacement offers. The desktop test used the real local transport and a controlled file picker. No protocol or production service changed.

Windows passed analysis, 91 tests, the desktop integration flow and the three preview checks. Windows displayed the updated Debian instance by name. Windows and the Galaxy A30 showed matching codes, paired after explicit approval and disconnected. The updated Android package matched the installed APK and retained the saved name. The Debian test project passed 35 widget checks, built Linux x64 and opened a listening window in the existing user session. The Windows release opened with its listener active. All 20 files in the Windows ZIP matched the release directory.

The investigator and blind reviewer submitted 15 cases. The adversarial tester added two keyboard timings and a long pairing request. The first audit held the local change because focus reduced file-size contrast below 4.5 to 1. The initial decision remains in `candidate/audit.json` for digest `7977d8ab571c4137910a80c83c6d5606686cd15d97b497c1d8e1daba642ecee0`. The follow-up also caught an indistinct focus cue and a low-contrast unchecked border. The corrected rows keep hover and press feedback, use active text, and show a focus outline without shifting their labels. The two new contrast regressions exercise combined effects in each appearance. See `verified/contrast-challenge.md` and `test/ivory_test.dart` under the app’s review and test directories.

A second audit found that releasing a press after a state change could activate the new button. The hold is in `verified/audit.json` for digest `d4d23f37fd3baf5f3f6838d6c6eae0dfd65233251513da0a07151c010a0cbb60`. The independent tester reproduced all three transitions. Each set of actions now belongs to the visible session, pairing request, direction, stage and batch. A changed identity cancels the old gesture. The callback also checks the identity before the next frame. [Ten regression cases](../app/test/consent_touch_test.dart) verify no stale action and exactly one decision on the next tap. These are component tests with a recording model. The independent rerun is in `gesture-retest.md`.

The final checker returned `reviewed` with exit 0 for `consent/audit.json`, digest `93c855d807d671119d4b4e63bbf6ac3e689a0b515cf69738d1787a4e01a22826`. The investigator `ivory_investigation`, blind reviewer `ivory_blind` and tester `ivory_adversarial` supplied the same 18 cases for all three reviews. The auditors were `ivory_audit`, `ivory_verified_audit` and `ivory_consent_audit` in sequence. This decision covers the local source. The device checks are separate. The Android launch and Debian listener took longer than the initial checks allowed. A repeated launch check on the A30 succeeded, and the named Debian instance appeared in the Windows list after startup. See `consent-phone.txt` and `consent-debian-list.txt`.

| Local test artifact | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Ivory.zip` | `8341a649a78250f7c3d5c6b94bc35ae74d72eadf5652b1a091cf2fbe03a10042` |
| Windows `data/app.so` | `e33f739bbc7fe111018977ac52cf6a47d87497a2005ef35114454947d27f9016` |
| Android `app-debug.apk` | `fc5648618a33086cf443841bbf77387bb65b41a66b55b12f799437ebf3d7b9af` |
| Debian `lib/libapp.so` | `2abcf193715b93c21aee780dfb2ef7259f92ef72f31b564063fad87cb870bf56` |

- [ ] Verify native iOS and macOS startup and live appearance changes on Apple hardware. Confirm physical camera acquisition and scanning on a phone. The rendered QR readback and simulated scanner exercise different parts of that path.

### Automatic return to pairing · 27 December 2026

- [x] **SESSION-20** follows SESSION-19 and UI-03. After an unpaired stop, go directly to the [pairing screen](../PRD.md) and renew the invitation. Preserve in-session retry, completed receipts and access to verified files after a partial transfer.

The pre-change probes in `app/build/home-271226` reproduced the extra screen after a remote close, a close after withdrawal, cancellation during transfer and cancellation by a single-use peer. The same-pair retry and saved receipt controls passed before editing.

The local review of all eight cases passed. The investigator `home_investigation`, reviewer `home_blind` and tester `home_test` supplied the cases. The tester checked that reconnecting before old cleanup finishes preserves the newer selection. The auditor `home_audit` recorded the decision in `candidate/audit.json`. The checker returned `reviewed` with exit 0 for digest `486723f645e04f8c2fac281b4dee046fea879a64b95940e33c269bad29c11cc2`. The shortcut to partially saved files clears when a new pairing attempt starts, even if that attempt fails. The files remain on disk.

The updated app returns directly to pairing when the connection is gone. It starts a new invitation and keeps an interruption message and links to verified files on home. A setup failure uses the existing three-second retry interval. The extra **Pair again** button is gone.

Windows passed static analysis, 104 Flutter tests and the desktop integration workflow. The integration test closed a real encrypted connection while a retry was available and observed a fresh QR without tapping through a result. After the Galaxy A30 disconnected, Android showed **Scan QR** again and Windows resumed discovery with a new invitation. The Android launch monitor initially timed out after installation. The subsequent launch check and pairing test passed. Debian passed 30 targeted tests. The widget test initially stalled during fixture cleanup. The revised fixture checks that cancellation releases the listener and closes its stream.

| Local test artifact | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Home.zip` | `fecaae70e3cb38b984d2056f11ae519d5bd2347892642e148f5ca6fedb4dbe97` |
| Windows `data/app.so` | `0e6d16fe40d2b96ee1c268cca194808327c8414e87104f9d6d90471ade5c6f93` |
| Android `app-debug.apk` | `aa9378b0e4771c516e2c51cd6e54f45cd2cc4f44935ababbda44f8898d7892ea` |
| Debian `lib/libapp.so` | `33c3592878fca69cadcba8dd648a705f7cbe4ce35fa5090348cacbea6c32acd5` |

### Open received files · 27 December 2026

- [x] **SESSION-21** follows SESSION-20 and the [transfer and pairing requirements](../PRD.md). Replace **Share or export** with a tappable row for each verified file, including files retained on home after a partial transfer. Preserve **Show in folder** on desktop, **Done** on completed receipts, pairing, consent and retry.

Each row uses the final file returned by the verified save, including any suffix added to resolve duplicate names. No sender, skipped or unfinished row can launch a viewer. Replacing the receipt invalidates old taps. A missing file or failed handoff shows a dismissible message. Dismissing it keeps the receipt available for retry. There is no new permanent file history.

Android now saves new files in the private `files/received` directory. A non-exported [FileProvider](https://developer.android.com/reference/androidx/core/content/FileProvider) grants temporary read access to the tapped file. Previous files are untouched. iOS uses [Quick Look](https://developer.apple.com/documentation/quicklook/qlpreviewcontroller). Desktops retain folder access and limit individual opens to recognized documents, media and archives. The native handlers use [ShellExecuteExW](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shellexecuteexw), [GIO](https://docs.gtk.org/gio/type_func.AppInfo.launch_default_for_uri.html) and [NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace). A successful handoff means the system accepted the request. Decoding the contents is up to the viewer.

The pre-change probes in `app/build/open-271226` found no launch on a single receipt, no collision-renamed batch row and no individual file on home after cancellation. The corrected app passed static analysis and 116 Flutter tests. The Debian runner initially failed to compile because it used the wrong response functions. The corrected build passed 42 targeted tests. On Windows and Debian the desktop integration test transferred a text file, launched the associated viewer and handled a deleted file. The Linux test used an isolated virtual display. See the [viewer test instructions](../app/README.md#opening-a-verified-file).

Windows discovered the updated Debian app by name. Both verified desktop builds were running and listening at handoff. The independent component audit covered 12 cases, including taps during receipt replacement, repeated taps, late errors, disposal and a saved path replaced by a directory. The local review checker returned `reviewed` with exit 0 for digest `999e4d76b052c8377cc02bbfd979a775b9e87f2f81d2cc8191770d5576f4cd46`. The decision is in `app/build/open-271226/candidate/audit.json`. The native request has no explicit timeout. A system handler that never returns can keep further opens waiting.

Android initially reported a launch timeout after the upgrade. The first transfer reached the image viewer, but the final home-screen check failed and the display was subsequently observed asleep. After adding a bounded retry for an empty Android UI tree, two Windows-to-A30 runs passed on the installed APK with the matching SHA-256 below. Windows selected the generated PNG automatically. The A30 approved pairing, accepted the image and displayed a verified receipt without **Share or export**. Tapping the row invoked Android’s viewer or chooser for the saved file. Back returned to the receipt, **Done** resumed the session and **Disconnect** returned both devices directly to pairing. The integration evidence check passed in `app/build/open-271226/a30`. iOS and macOS builds and native viewer checks still need Apple hardware.

| Local test artifact | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-Open.zip` | `d459a6c0d3fff42154c1147b553142db3014c359530cf42f2c5b8fd6b55d9533` |
| Windows `data/app.so` | `b7dd9b7ec3437b193a4f454863d3c0e7a02d2dae85db97106ef788104fcc20fa` |
| Android `app-debug.apk` | `212c7a558203ef305fc4312a5c2097d02f9a8a9840917ee25a5afb573c1005bd` |
| Debian `lib/libapp.so` | `ce2ab51ae530e5341dabd1d5e814f654e6427e9db03cb295c28e542dea0e2b51` |

### Remove session history · 27 December 2026

- [x] **SESSION-22** follows SESSION-21 and replaces the diagnostic part of SESSION-10. The [product requirements](../PRD.md) keep current roles, transfer status and interruption messages without recording or displaying session logs.

The previous Windows release contained the history and copy actions. Only console output was gated by debug mode. The app no longer builds a session event list, prints those events or exposes the history button, dialog or clipboard action. Lifecycle changes still control discovery. The LAN heartbeat and approval timeout remain independent. Verified files, transfer roles, repeated-file detection, retry and recovery still use the active session state.

The pre-change widget probes detected the unwanted actions on all five layouts during a transfer and after cancellation. The updated app passed 116 Flutter tests on Windows, 42 targeted tests on Debian and the one-minute LAN heartbeat test. The Windows desktop workflow passed withdrawal, retry and receipt checks. The native WebRTC evaluation exercised both directions using local signaling and checked the active roles directly. Both Flutter packages passed analysis.

The A30 received an in-place update. The initial launch monitor timed out, but the pairing screen appeared and the next launch succeeded. The Windows-to-A30 test checked for the absence of the log controls on every sampled app screen through pairing, acceptance, opening a verified image and disconnecting. The installed APK hash matched the local debug build. The integration evidence is in `app/build/nolog-271226/a30`. Windows also detected the updated Debian listener by name.

All five independent local component cases passed. Initial lifecycle fixture failures and the corrected repeat are retained in `app/build/nolog-271226`. The audit decision is in `candidate/audit.json` there. The checker returned `reviewed` with exit 0 for digest `abc61ffcb81b9905c660ea211b92af219de1631b1ac8833b144d2239acf73a65`.

The first Android release attempt with `--no-pub` reused a generated registration for a test-only plugin. Running `flutter build apk --release` regenerated the release plugin list and succeeded with the existing lockfile. The Android release APK is a local test artifact signed with the project’s debug key. All three Android architectures and the Windows and Debian releases retained the expected pairing controls and excluded the log labels and event text checked. iOS and macOS were covered by Flutter layout tests only.

| Local test artifact | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-NoLogs.zip` | `68563dab754099c929111d65e09e0ea043f9b471f8e8375d17d3d94afc64fe1d` |
| Windows `data/app.so` | `7207b7256e7346b323b8427c1dcbb39445f660c546cfc6e0d3297377602854cb` |
| Android `app-debug.apk` | `dcaebdde205327858d4a2599dc3e1c1d46e48b94551df443353dda52c8e8b5c7` |
| Android `app-release.apk` | `3a9794ecab718c26baa67d67cd244b030e29b79346529b12dbb70ac831d5814b` |
| Debian `lib/libapp.so` | `f4cc817ade318cdeb3684e9d931e0c7ecb34fe567bece80ed4f63479b317a556` |

### QR availability · 28 December 2026

- [x] **SESSION-23** follows SESSION-22. Apply the [pairing requirements](../PRD.md) at listener creation, before publishing a QR, during periodic checks and at claim. With no usable local link, show **Turn on a Wi-Fi hotspot** without flashing a loading state on each retry. Preserve desktop Ethernet, Wi-Fi discovery and established sessions. Mobile-data-only invitations still depend on the internet transport milestone.

The Galaxy A30 reproduced the bug with both Wi-Fi and SIM data off. The original app still had a QR when the only private address belonged to a cellular interface. The fixed app showed the hotspot prompt and no QR under the same conditions. Rejoining Wi-Fi restored the QR without reopening the app. With mobile data and client Wi-Fi off, hosting a protected hotspot produced a QR. The test restored Wi-Fi on, hotspot off and SIM data off. Windows paired with the A30 again after restoration. The initial Android launch monitor timed out after the upgrade, then the app appeared and subsequent launches passed.

The tests in `app/build/qr-281226` include the original failure, corrected interface fixtures and separate A30 evidence. Static analysis and formatting passed. Windows passed 126 Flutter tests, the desktop transfer workflow and the local two-way WebRTC evaluation. That evaluation uses local signaling and does not test internet-only pairing. Debian passed 63 targeted tests. Windows detected the updated Debian release by name. Wired Ethernet, mixed Wi-Fi and VPN addresses, same-IP loss and Apple adapter handling were tested using simulated interface lists. Unusual interface names remain a compatibility risk. Native Apple builds and physical wired hardware were not tested.

The independent audit covered eight local cases, including delayed network checks and recovery after socket errors. The checker returned `reviewed` with exit 0 for digest `4bdc0d7f34b4b5076cf20c5f4a0e3a54959cabc37ad37906dd82e1dfa1325d43`. Both A30 integration cases also passed their evidence check.

| Local test artifact | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-QR.zip` | `2615201868d34eab83058ce7305893a974c1048e442fb8ebf5959fea63fde916` |
| Windows `data/app.so` | `f66ab795e106aae628a7afa5c45371cb9902800e320c3d29a309db55469b4cfb` |
| Galaxy A30 `app-debug.apk` | `51298135763c3ab82f5d771d7f7185d84ccdeb4e66f68d12c751dee84f0c465c` |
| Debian `lib/libapp.so` | `e0caf50e4fb36c66d37ff1b7fc149d8752b4b3a7dfb11b50be5dac359ec4bd88` |

- [x] **SESSION-24** follows SESSION-23 and updates the [pairing requirements](../PRD.md). Show the actual invitation countdown, **Share QR** and **Scan QR from file**. Keep automatic renewal, offline guidance, mobile camera scanning and desktop discovery. Check stale taps, invalid or oversized images, cancellation, retry and pairing through a saved image.

The [QR controls](../app/lib/qr_tools.dart) share the exact displayed PNG. The timer follows the listener’s five-minute deadline and the file picker accepts PNG and JPEG images up to 12 MiB and 16 megapixels. Sharing uses a system chooser on Android, Windows and Apple platforms. Linux opens a save dialog for the user to share the PNG manually. Codes stay single-use and expire even if the recipient keeps a copy.

On 28 December 2026, static analysis and formatting passed. Windows passed 133 Flutter tests and the separate delayed-picker challenge. Debian passed 76 targeted tests. Desktop integration on Windows and headless Linux passed with a fixture supplying a QR file to the app. The app decoded the file, established a pinned session and exercised batch transfers. The isolated Linux test reported unavailable desktop portal proxies. Windows detected the running Debian app by name. The Windows release exposed both buttons and a decreasing timer through accessibility.

The Linux release needed more than 24 seconds to appear on a separate virtual display. With a longer startup wait, its native GTK **Save QR to share** dialog wrote a PNG into a private temporary folder. The test checked its PNG signature, removed the file and opened and canceled **Scan QR from file**. The regular Debian instance stayed active throughout.

The Galaxy A30 upgrade preserved app data. The first launch monitor timed out, then the verified APK showed the timer and both controls. The Android share sheet and image picker opened and returned to pairing when canceled. The picker required two Back actions. A subsequent monitored launch succeeded. Windows and the A30 paired through matching codes and returned to their home screens after disconnecting.

The local checker reviewed all ten component cases with exit 0 and digest `35580729aa49a718cfc59ce517ece5bf644647cd78886b627f52cece2f77425a`. The records are under `app/build/qrtools-281226`. No invitation was delivered to an external recipient. Native Apple behavior, forced termination during sharing and third-party handling of the image remain unverified.

| Local test artifact | SHA-256 |
| --- | --- |
| `Universal-File-Transfer-Windows-x64-QRTools.zip` | `3a5e7ff865c0d320c992615609f2dda14f566793c307857039c338c23fee29f3` |
| Windows `data/app.so` | `d9cf1af7e38ba177ba6e1de45fd38278927941642fe9399ac542ef4875030373` |
| Galaxy A30 `app-debug.apk` | `042ef31aec841203332a7d5f25b0bed154541bfa6f58f92e83b141f4e5b70357` |
| Debian `lib/libapp.so` | `506c0c97c2ace3dd0e385d91757806dbe40ac084d1143e5a10697f724fea088b` |

## 3 · Internet transport

- [ ] Implement a versioned signaling contract locally alongside the existing website protocol. See the [Worker review](WORKER-REVIEW.md). Keep website deployments and credentials out of the new project.
- [ ] Cover room creation, authenticated join, replay, a third peer, a late candidate, expiry before join, join immediately before expiry, dropped socket and room cleanup. Use bounded timeouts and an injectable clock.
- [ ] Exchange offer, answer and ICE candidates over signaling. Configure Cloudflare STUN only. Reject relays and verify the peer before exposing file metadata.
- [ ] Complete the internet-only part of SESSION-23. Publish an internet QR only with a usable signaling invitation over mobile data or Wi-Fi. Test signaling loss, expiry and reconnection. Preserve offline Wi-Fi, hotspot and Ethernet pairing throughout.
- [ ] Extend SESSION-03 to the real internet pairing service and the remaining failure suite on an ordered WebRTC data channel. Ensure file data never uses the Worker. After signaling closes, the verified transfer should continue.
- [ ] Test a successful direct connection on separate physical networks and a failed direct connection on restrictive networks. Both outcomes must be clearly reported. No TURN provisioning.

## 4 · Platform confidence

| Pair | What to verify |
|---|---|
| Windows ↔ Android | QR scanner, firewall, offline LAN, hotspot and reverse direction |
| Android ↔ iPhone | Local network permission, mobile switching, foreground transfer |
| iPhone ↔ macOS | Camera permission, storage permissions and save behavior |
| Linux ↔ mobile | Network interfaces, scanning the desktop QR and destination permissions |
| Desktop ↔ desktop | Wi-Fi discovery, matching-code approval, large files and cancellation |

Finish each session with the changed paths, build and test evidence, remaining risks and the next concrete task. Separate simulated, loopback, hardware and internet results.
