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

All 47 app tests passed on Windows. Both packages passed analysis and the changed Dart files passed formatting checks. The Windows release opened with a listener and matched all 21 files in its ZIP. The A30 package matched the signed debug APK in this table and opened on the pairing screen. These checks did not include an optical scan or manual cancellation on the phone. In those builds, cancelling during an active transfer ended the session. SESSION-27 supersedes that behavior for updated peers.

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

- [x] **GS-PROD-1** follows GS-SIGNAL-1. Deployed the dedicated `global-send` Worker and verified release configuration and live Windows native transfers. Use [GlobalSend production signaling](../signaling/README.md) for all live tests through release. Website v1 remains separate. Baseline `2faa5d5` plus GS-SIGNAL-1 had divergent debug, release and integration defaults. Independent investigator `/root/prod_trace` (1d80b1c04e75), reviewer `/root/prod_blind` (20d7cc92a283) and tester `/root/prod_test` (992b34057efc) recorded the cases under ignored `app/build/gs-prod1/`.

- [x] **GS-SIGNAL-1** follows RTC-01 through RTC-03. Implement and verify [native v2 admission and negotiation limits](../signaling/README.md#admission-and-timeouts) locally. Keep LAN, direct transfers and website v1 unchanged. See [local evidence](#gs-signal-1-local-evidence).

- [x] **SESSION-25** follows SESSION-23 and SESSION-24. Implement the [native signaling contract](../signaling/README.md) on an isolated development Worker. Keep the website and v1 Worker unchanged. See the [Worker review](WORKER-REVIEW.md).
- [x] **RTC-01** Cover room creation, authenticated join, replay, a third peer, a late candidate, expiry before join, join immediately before expiry, dropped socket and cleanup with an injectable clock.
- [x] **RTC-02** Authenticate SDP and incremental ICE. Configure Cloudflare STUN only. Reject relays and verify the peer before exposing file metadata. Show an internet invitation only for a live room. Prefer authenticated HTTPS on LAN.
- [x] **RTC-03** Extend SESSION-03 to native pairing through the development Worker. Transfer an approved subset in each direction on the same ordered data channel. Keep file traffic independent of signaling.
- [ ] **RTC-04** Check mobile-data-only QR creation, live network switching, loss and renewal of an internet-only invitation on physical devices. Repeat offline LAN and hotspot checks with the internet-enabled builds.
- [ ] **RTC-05** Confirm a direct transfer between separate physical networks and the failure message on a restrictive network. Record selected candidate types without network addresses. No TURN provisioning. Complete the remaining failure and platform matrix before release.

### GS-JOIN-1 six-word pairing and wired discovery

Implements PAIR-02 and PAIR-WORDS on top of GS-DOMAIN-1. The home screen shows network availability and time remaining above the QR. A live, compatible internet room adds six words. Typing the full words or their four-letter shortcuts selects the same one-use invitation. Short words are entered in full. A local QR and Nearby continue working without signaling. Phones and tablets retain the camera button. Desktop discovery accepts both Wi-Fi and Ethernet and still requires confirmation on the other device.

Local verification on 2026-12-29 passed 251 Flutter tests, static analysis, 25 Worker tests, concurrent QR and word claims, and delayed room cleanup. Temporary Windows and Debian peers each exercised the native discovery list and pinned HTTPS over Wi-Fi with signaling disabled. A Windows test also submitted words through the form to a matching local peer. With a loopback Worker, Windows WebRTC peers joined by QR and by word shortcuts. Both cases verified consent, selection, transfers in both directions, cancellation from either side, retry on the same peers and SHA-256. The three documentation previews decoded to a non-pairing sample. The Android ARM64 release compiled locally.

The `global-send` production Worker received 100% of traffic on version `b6e232f3-320a-464a-9154-6accef5539d0`. A legacy v2 create and join passed. Temporary Windows peers used the default production address to join by QR and by word shortcuts, then completed the same two-way WebRTC transfer, cancellation, retry and integrity checks. Initial page probes saw a mix of old and new HTML during rollout. Repeating the same requests returned the reviewed HTML and assets, including both privacy URLs, with the expected headers. The retired hostname returned 404.

Hardware follow-up remains open. Both test machines used Wi-Fi. Simulated links covered private Ethernet subnets, simultaneous adapters, removal, fallback and return. Check physical wired discovery and cable removal, then repeat on Apple hardware and the A30 before shipping the client update. All five Android document-copy unit tests passed.

#### GS-NET-1 invitation visibility and session messages

PAIR-WORDS and the return-to-pairing flow share the invitation lifecycle. The countdown hides the words, input and Join together at expiry, during renewal and on network loss. An available local QR and Nearby discovery continue independently. The keyboard closes when entry is unavailable. An unfinished draft can be resumed when the words return.

Network events retire the previous session message before the delayed listener restart. The LAN address poll and signaling fallback also cover changes without a platform event. A routine QR renewal keeps the message. A newer failure supersedes it, and saved files remain accessible until another pairing attempt.

Local checks passed on 2026-12-29. The 253 Flutter tests included offline startup, recovery, signaling loss and the overlap between QR renewal and a network event. When expiry coincides with LAN loss, the replacement listener detects the missing network even if expiry won the race with polling. Tests also covered retaining verified files and keeping a newer error if a delayed refresh is pending. Dart analysis was clean. The Windows test app paired through Nearby with signaling disabled and through typed words with an online invitation. Both paths exercised pinned HTTPS. Physical network switching remains a device check.

#### GS-NET-UPDATE local test installations

On 2026-12-29, Windows and the A30 received GS-NET-1 in place, still at 0.1.1+2. These builds supersede their GS-JOIN-UPDATE entries below. Debian stayed on the earlier build.

| Device | Installed SHA-256 prefix | Observed after update |
| --- | --- | --- |
| Windows | 25-file manifest `3311cb8d709d` | The Start menu opened one responsive instance. Internet pairing showed Join and Nearby without the shortcut hint. All three bundled Microsoft runtimes loaded. |
| A30 | ARM64 APK `eddb5f0e347e` | The signing certificate, first-install record and launcher were unchanged. The phone was asleep, so startup remains unverified. |

#### GS-JOIN-UPDATE local test installations

On 2026-12-29, the A30, Windows and Debian received in-place test builds with the existing 0.1.1+2 version. The published downloads are unchanged. Identify the test builds by the first 12 characters of their SHA-256 digests.

| Device | Verified payload | Observed after update |
| --- | --- | --- |
| A30 | ARM64 APK `0926baf2b092` | Original install record and launcher preserved. Phone asleep, opening deferred. |
| Windows | 25-file manifest `e43d1fb1606d` | Start menu opened one responsive instance with Join, Nearby and internet. All three app-local Microsoft runtimes loaded. |
| Debian | x86_64 AppImage `11924ceda360` | Desktop launcher opened one instance with Join and internet. Running executable and Dart library matched the build. |

The first Debian preflight stopped before replacing any files because the expected digest was missing from the test helper. The local copy matched the Debian build, and repeating the guarded update with the verified digest succeeded. Manual pairing between the three installed builds remains to be tested.

### GS-DOMAIN-1 production hostname

Follow GS-SITE-1 by serving public pages and native v2 signaling through `globalsend.jeero.one`. Keep Worker and preview subdomains disabled in Wrangler. The custom domain was already serving requests and the old address returned 404 before the source change. The 0.1.0 clients contain that old address and require a client update for Internet pairing. LAN-only operation and Jeerovan v1 remain independent.

GS-EDGE-1 closed a production-only difference spotted during rollout. Cloudflare added an analytics script to the HTML, which the existing content security policy blocked. The public responses now include `Cache-Control: public, max-age=300, no-transform`. A regression test covers the header and the full security policy across GET and HEAD, including query strings.

On 2026-12-29, Worker version `d5614188-0d23-4a30-a9ef-7cd66fcd6132` received 100% of production traffic. Both public pages and the trailing-slash policy URL matched the local HTML on fresh and repeated requests. Seven browser layouts passed without external scripts. The former Worker address returned HTTP 404. Native room creation and authenticated join passed. Two Windows test peers used the production service for signaling, then transferred selected files directly in both directions. Consent, cancellation from either end, retry on the same peers and SHA-256 checks passed.

The 0.1.1+2 builds embed `wss://globalsend.jeero.one`. Local upgrades from 0.1.0 passed on Windows x64, Debian x86_64 and the Samsung A30. Both desktop installations opened from the existing launchers and showed internet pairing. The installed Windows payload matched all 27 expected files, including the three signed Microsoft runtimes. The installed AppImage and APK matched their respective SHA-256 digests. The A30 was asleep during the in-place update and retained its original installation record. Its local APK uses the development signing key. The owner will publish the desktop packages on GitHub.

For Android release builds, run `flutter build apk --release --target-platform android-arm64` with normal plugin generation. Using `--no-pub` after Flutter tests reproduced the stale test-only plugin registration documented below. Two consecutive standard release builds produced identical APKs.

### GS-SITE-1 GlobalSend website

The public site and [privacy policy](https://globalsend.jeero.one/privacy) share the `global-send` origin with native pairing. GS-PROD-1 is the prerequisite. The prior Worker returned HTTP 400 for both public paths. Keep the Jeerovan v1 deployment, native room behavior, migrations and admission limits unchanged.

The site lists Android, iOS and macOS as coming soon. Windows and Linux go to GitHub Releases. The privacy contact uses the public GitHub issue tracker with a warning to keep personal information out of posts. Revisit contact details and store links when available.

**Deployed and verified on 29 December 2026.** Cloudflare reported 100% of traffic on version `17ebe0d2-63dd-40d9-89f2-52998e52f263`. The prior version for rollback is `6ecbcd81-e199-4b66-b715-6908b2a0b6dc`. The live homepage, both policy URLs and three assets matched the reviewed bytes. Two native clients completed the authenticated v2 create and join sequence. This was a pairing check without a file transfer.

All 22 Worker tests, two independent challenge tests and eight local verification cases passed. Initial browser probes flagged an incomplete image and canceled favicon requests during rapid navigation. Waiting for each page to settle and checking image decoding on every page passed seven Edge layouts at 320–1,400 pixels in light and dark modes. Keep these checks when changing the branding or routes. The three production checks passed independent evidence review. Local receipts under `app/build/gs-site1/` include the original reports, baseline, candidate audit `787926cd58493734bd9398582ad612ebb1a9b3d1df8dcb1537b95632d0394ab8` and production results. Store-listing setup and in-app links remain separate from the website deployment.

### GS-PROD-1 production rollout

Cloudflare activated version `6ecbcd81-e199-4b66-b715-6908b2a0b6dc` at 100% with dedicated Room and Admission namespaces, and CLIENTS and TRAFFIC limits. After the first live native pass, Wrangler deleted `uft-pairing-dev-281226`. Inventory confirmed its absence and the unchanged production version. The Windows test passed again without an endpoint override, including consent, both directions, cancellation and retry. Both peers ran on one PC. RTC-04 and RTC-05 remain separate physical network checks. Older devices must update their app to pair over the internet. Keep future rollbacks and tests on `global-send`.

### GS-SIGNAL-1 local evidence

At `2faa5d5`, the local Worker fixture admitted the ninth attempt after eight unsuccessful joins and timed out at 45 s despite an offer at 25 s. The new tests cover both regressions. The original 299 s join, stale alarm and delayed ICE checks still pass. The simulator accepted six waiting rooms at one address, denied the seventh, accepted a join while full and allowed one replacement.

Node 26 passed 17 [Worker tests](../signaling/worker.test.mjs) and three independent checks of delayed admission updates, setup expiry and older socket attachments. Flutter passed all 239 tests and analysis. With local Wrangler 4.177.0, the [Windows integration test](../app/integration_test/internet_test.dart) paired two native peers, verified approved file bytes in both directions and retried after cancellation on the same connection. Closing the probe channel before its peer removed a setup warning.

Local review `38aa5241e975af3c045acf2af6a2eab38a0c4371476ed1fe4cc14b51c125611d` passed all 16 cases. Original reports and proof are under ignored `app/build/gs-signal1/`. Investigator `/root/signal_trace` covered GS-I01–08 (a6d9c448ef84), reviewer `/root/signal_blind` covered blind-admission/service/recovery/time/wire (7cb58e2ad6be), tester `/root/signal_tester` covered GS-T01–03 (81820c94ddb4) and `/root/signal_audit` audited the candidate.

This local step preceded GS-PROD-1. Verify regional coordination, contention behind carrier NAT and slow physical connections on GlobalSend. Check the proportion of 429 responses and pairing timeouts without retaining addresses or invitations. RTC-04 and RTC-05 remain open.

### SESSION-25 development evidence

At SESSION-25, an isolated development Worker handled v2. GS-PROD-1 supersedes that configuration. The [current runbook](../signaling/README.md) covers the production default and live tests.

Four Worker test groups exercised the room contract. The local simulator and the Cloudflare development endpoint both completed a two-party exchange and refused replay. An initial Windows run detected media in the default offer. The app now requests data only. Native Windows tests subsequently paired two endpoints, transferred a selected 510,123-byte file in both directions, compared bytes and reused the session. Component tests explicitly closed signaling before channel opening, delivered a late candidate at 4.25 seconds and rejected tampered descriptions and relay candidates. A simulated direct timeout displayed hotspot guidance.

The combined QR test used a real local TLS listener and a counted internet join boundary. Reachable LAN, certificate mismatch and rejected authorization produced zero joins. An unreachable listener produced one join. The Android integration test used the displayed QR in memory and suppressed LAN pairing on the desktop. This exercises WebRTC on the same Wi-Fi. It does not establish cross-network NAT traversal.

Two regressions are retained. Withdrawing a 94-file offer while the manifest was fragmented used to disconnect the session. Ordered packet writes now preserve cancellation and a subsequent offer, with no unapproved binary bytes. The QR reader also handles a non-finite transform in the image detector. The failing patterns are fixed in `qr_test.dart`. An additional local check decoded 650 deterministic internet invitations exactly.

The final Windows test suite passed 150 tests. Static analysis passed for the app and evaluation package. The native Windows data-channel test observed `host / host` at both ends. The final Windows to Galaxy A30 test observed `host / srflx` on Windows, used the real Android approval screen, verified 118,784 bytes and returned to pairing. The test bypassed the camera, left its small text fixture on the phone and did not change SIM data or Wi-Fi settings. The merged Android manifest excludes microphone, Bluetooth and audio-routing permissions. The cold launch monitor timed out after upgrade, but the activity became visible and the subsequent launch and transfer passed.

The existing Windows desktop HTTPS integration passed. Debian passed 27 targeted tests and ran the new Linux build. An overlapping Windows debug test build once put the wrong Flutter engine into the release bundle. Building the release separately restored the expected SDK engine hash. The final test window showed the dual-route QR and nearby devices. Verify the engine before packaging as described in the [runbook](../signaling/README.md).

The independent local audit covered nine component cases. The development artifacts below have separate device evidence. The four synthetic Android receipt files were removed after their paths, creation windows and SHA-256 digests matched. The app kept the phone’s existing files. The website and production Worker were unchanged. Physical cross-network traversal, restrictive networks, iOS and macOS builds remain unverified.

| Development artifact | SHA-256 |
|---|---|
| Windows x64 WebRTC test ZIP | `092df5e61468bed64fafe6b11e1a249d01fc2f89c9238d43bf6b0e060b84fc79` |
| Windows `data/app.so` | `33495eb4f7b82036148af88cff438e975459bc29f40c7b745081a97bdc6e5a5a` |
| Installed Android debug APK | `1941099745c3d6ce07d0081c8a0aaeb80f0d925608ba551c35bf5f07269e6c86` |
| Debian `lib/libapp.so` | `bb58fdfb2e4073c97222bc315150dc2615efab12623b7735c4513a828913ba20` |
| Development Worker source | `5de445eef54a3e62b9426c667b4e09ba6aa491507ea66498b89e15e4ecaeed62` |

### SESSION-26 · Android file selection

- [x] **PICK-01** Fix the Android process death after **Choose files** on the Galaxy A30. The previous sender tests selected files in Dart and missed the native picker. Two Android crash records showed `OutOfMemoryError` during `StandardMessageCodec` serialization of file-selector results. The failed allocations were about 121 and 171 MiB against a 192 MiB growth limit. This happened before the send action.
- [x] **PICK-02** Use the system document picker, stream each Android selection to private cache off the main thread and return paths only. Apply the QR byte limit during the copy. Keep temporary sources for retry and discard late selections from previous sessions. Retain debug-only, redacted picker events. See [Android selection and diagnostics](../app/README.md#android-selection-and-diagnostics).
- [x] **PICK-03** Retest on the installed Android debug APK `8777050b765aa74377a3f32d8b24ff1c94d69e4d033a3cf466586b1ff84f5370`. On the A30, Wi-Fi was off and mobile data enabled. The phone established a WebRTC session with Windows on its existing connection. The Android sender selected a 200 MiB local document, reached **Send file** in the original process and cancelled without offering it. It selected and sent a 4,096-byte document on that same session. Windows accepted the offer and verified every byte. Both returned to pairing. The test removed the two synthetic fixtures and confirmed no picker cache directories remained. No new crash was recorded.

The A30 test used the QR in memory and Android's real document chooser. Injected row taps did not activate documents on this device. The successful harness confirmed keyboard focus on each exact synthetic document before activating it. The signed app code was unchanged during that test adjustment. Recheck with physical touches for provider-specific behavior.

Local checks passed 155 Flutter tests, three native JVM tests and static analysis. The independent component audit for `picker-281226` covered bounded reads, diagnostic redaction, peer loss, transient cache recovery and withdrawal followed by retry. It retained the first failed recovery case. Evidence and the redacted Android crash frames are under `app/build/picker-281226/`. Rerun the [Android sender check](../signaling/README.md#android-sender-regression) when changing the picker or session lifecycle.

### SESSION-27 · Cancel a transfer and keep the pair

- [x] **CANCEL-01** Extend [PAIR-01 and transfer step 4](../PRD.md) after SESSION-26. Either device can stop a current WebRTC or HTTPS batch. Drain queued frames, release blocked workers, remove partial files and keep verified copies accessible. Preserve explicit disconnect and the fallback for older peers.
- [x] **CANCEL-02** Require fresh approval for sender retry. Check cancellation from each peer, both peers at once, verification, delayed data, three concurrent HTTPS requests and a new offer on the same pair.
- [x] **CANCEL-03** Check direct WebRTC using two native Windows endpoints and the isolated development Worker. Check Windows to Galaxy A30 with Wi-Fi disabled on the phone. Windows cancelled a partial send. Android stayed paired, required a new approval and verified the 34,800-byte retry. The test then disconnected explicitly. The initial and revised builds each left one test file on the phone. Both files matched the expected SHA-256.

The six original regression probes reproduced unpairing. A separate concurrent HTTPS probe caught an uncaught cancellation error in the upload stream. The initial audit held the change because slow verification could delay a cancel marker past its deadline, the upload test could stop before a receiver write and the confirmation controls did not receive a state notification. The revised receiver closes each file before queuing its hash check. A regression holds verification before rename while the receiver handles the sender’s cancellation. The LAN tests now stop after actual receiver writes. Keep these cases in `app/test/active_cancel_test.dart`, `app/test/session_test.dart` and both native internet tests.

The revised source passed 165 Flutter tests and static analysis on Windows. The 44 focused checks included four independent cases. A separate loopback HTTPS test cancelled four successive 50,000,001-byte transfers with three requests each. Both devices took turns sending and cancelling, then completed another approved transfer on the original connection. The desktop integration test checked real disconnection and fresh pairing. Debian passed 40 targeted tests and built a separate Linux bundle. The Windows release opened on the pairing screen. Local results are under `app/build/cancel-281226/`, including the first review in `initial-hold/` and the revised checks in `verified/`.

| Local test artifact | SHA-256 |
| --- | --- |
| A30 installed debug APK | `2a345f468b9a7f169e8d65d87b6c6458b51b5c240f887a08b8ff4bef67a669a5` |
| Windows release `data/app.so` | `4a27e0284605a0371d5799141f4bc6d6cf390ecff0c9338bf692b02a2641a24e` |
| Debian release `lib/libapp.so` | `6324e2edfa2e31c2ce0f1a203864ae61ba7cce1f981ef430f04b43c03d4647a4` |

The independent local audit passed all 11 required cases for source digest `14412cebb4c81baf4687c0948a328ae7f6b5f9fa780a2bcb2533f44fb33c7674`. Review digest `cfe5b5888e7c2352539987f1521ddde24d5f65a1fa8beecb4121cd24c8fb83ba` binds the case definitions, roles and evidence for this local check.

- [ ] **CANCEL-04** Retest mobile-initiated cancellation on physical hardware. Investigate intermittent decoding of full-screen Android QR captures separately. Two attempts on one invitation failed before pairing. A fresh invitation succeeded. The test used an in-memory capture, leaving optical scanning unverified.

### SESSION-28 · Check current copies and prepare the sender’s selection

Extends [steps 2 and 3](../PRD.md) after SESSION-27. Keep the same consent and verification rules on HTTPS and WebRTC.

- [x] **HASH-01** Let either device choose files again. Calculate SHA-256 during Android document copying and start ordinary file reads during local selection review. Publish only on Send. Recheck source metadata before reuse and discard abandoned selections safely.
- [x] **HASH-02** Check app saves across pairings and restarts plus existing files under the chosen destination. Only skip matching bytes. Preserve changed files, ignore staging remnants and recover after an interrupted folder history append.
- [x] **HASH-03** Disable matching rows and exclude them from approval. An all-match review offers Done without a download or save receipt. A new offer invalidates pending checks. Approval still expires after one minute.

Windows passed 181 Flutter tests, analysis, native pinned HTTPS, direct WebRTC and the separate WebRTC evaluation test. The 64 targeted checks include seven independent challenges and follow-up regressions. All seven first reproduced on earlier builds and passed after corrections. They cover abandoned partial files, interrupted folder records, Windows edits preserving size and modification time, a listing error followed by a readable match, a delayed attempt to expand approval, a cancellation during the Android metadata check and a filename that looks like a staging token. The picker cache recovery test also reproduced a deletion race and now passes after awaiting the cancelled read. Three Android JVM tests passed and a debug APK built.

In three Windows Flutter component runs on the same 16 MiB fixture the median wait from Send to the metadata offer was 198 ms when hashing began at Send. With the local pass completed during review, its median cost was 197 ms during review and 0.82 ms after Send. This measures how much work moved before Send. It excludes the picker, consent and network transport.

- [x] **HASH-04** Verified both WebRTC directions between Windows and a Samsung A30 using mobile data. The phone opened a 200 MiB local selection without a process restart or an offer, cancelled it and sent a separate 4 KiB fixture. Windows verified the bytes. The A30 stayed paired after a partial cancellation, verified 34,829 bytes on retry and skipped the same offer with zero payload. An additional hardware check restarted the receiving app, established a fresh WebRTC session and offered those bytes under a different name. The A30 again skipped them with zero payload. Wi-Fi and mobile data settings were unchanged.
- [x] **HASH-05** Debian passed 58 targeted checks and an additional test that encountered four real directory access errors before identifying a readable match. Built Linux x64 and Windows x64 for the development signaling environment. Verified the installed A30 debug APK against the built package and checked the running Windows release and its pairing controls.
- [ ] **HASH-06** Verify on physical iOS and macOS devices. Real cellular throughput remains a separate measurement.

### SESSION-29 · Selective compression for direct WebRTC

This implements the [transfer requirements](../PRD.md) using [per-batch negotiation and bounded Zstandard frames](ARCHITECTURE.md#shared-file-blocks). It builds on the verified receipt, duplicate review and cancellation flows.

- [x] **ZSTD-01** Sample approved files, run Zstandard level 1 off the UI thread and keep only blocks saving more than 10%. The [integrated session check](TRANSPORT-EVALUATION.md#integrated-session-check) reproduced the CSV and ZIP payload sizes. HTTPS stays unchanged.
- [x] **ZSTD-02** Use original bytes for the 512 KiB credit window, progress, SHA-256, receipts and duplicate checks. Block assembly, decoded output and frame boundaries are bounded. Independent testing exposed acceptance of a second empty frame. The [regression tests](../app/test/web_rtc_compression_test.dart) now reject that case.
- [x] **ZSTD-03** Windows passed static analysis, 197 Flutter tests, 66 focused checks including six independent challenges, native two-way WebRTC, the separate evaluation session and the desktop HTTPS flow. The native cancellation test now observes the byte counter because a compressed file could finish between polling intervals. Debian passed 80 targeted tests and built a Linux x64 release with the native codec.
- [x] **ZSTD-04** Windows and the A30 paired on a direct WebRTC path with the phone on mobile data. A 522,029-byte synthetic file was cancelled mid-transfer, retried on the same pair, verified and then skipped with zero file bytes. In reverse, the A30 selected a 200 MiB file locally and sent only a separate 4 KiB fixture. Windows verified the bytes.
- [ ] **ZSTD-05** Check packaging and direct transfers on iOS and macOS hardware. Measure sustained throughput separately from the size reductions above.

### SESSION-30 · Simplify the transfer heading

- [x] **LABELS-01** The heading shows the direction using singular or plural wording. The subtitle shows only the peer name and disappears for unnamed devices. Session identifiers still protect action handling, and nearby devices still show the matching code before approval.
- [x] **LABELS-02** Windows passed analysis, 199 app tests, 38 focused checks and the desktop HTTPS flow. Debian passed 36 checks and built the Linux app. The updated Windows build and A30 APK opened on the pairing screen. Light and dark widget renders covered the active transfer layout at 360 × 720. The transfer and disconnect fixtures use synthetic data.

### SESSION-31 · Shared file handling on LAN and internet

Builds on SESSION-29 and the [transfer requirements](../PRD.md). Local review attempt `shared-281226` tracks the original investigation `48c7d563c9c3` and blind review `e7d59df57246`, including earlier `writes-281226` cases for range boundaries, progress and failure cleanup.

- [x] **BLOCK-01** Both transports use [bounded groups](../app/lib/file_blocks.dart) per file range. Raw overrun rejection, uneven tails, mixed WebRTC credit, cancellation with buffered data and retry have [regression coverage](../app/test/web_rtc_compression_test.dart). The first bidirectional test retained a previous receiver callback when reversing direction. Resetting both callbacks and failing immediately on disconnect made each direction independently observable.
- [x] **BLOCK-02** Both transports use [negotiated Zstandard](ARCHITECTURE.md#shared-file-blocks) only after approval. The [HTTPS test](../app/test/lan_blocks_test.dart) checked three ranges, ciphertext size and verified saves in both directions, plus the fixed-length fallback. A [new boundary test](../app/test/file_blocks_test.dart) caught an oversized raw fragment emitting the last group before rejection. The receiver now checks the entire fragment first.
- [x] **BLOCK-03** Independent review held the first build after 211 app tests and 79 focused checks passed. A 262,143-byte file followed by a short read could stall WebRTC write credit. The [new regression](../app/test/web_rtc_compression_test.dart) failed at five seconds and passed after the receiver released previously written credit early. The corrected source `2cce43902123` passed Windows analysis, 212 app tests and 82 focused checks including five independent challenges. The A30 ARM64 release APK `0fd7c1fcbc64` matched the installed hash and updated in place with the same development signer. Windows release code `c5627ae7b695` matched the verified x64 bundle `ba06319dc096`. Both opened on pairing using development signaling. [Prototype measurements](TRANSPORT-EVALUATION.md#a30-lan-direction-and-disk-writes) predate both candidates.
- [x] **BLOCK-04** The separately authorized [cellular size comparison](TRANSPORT-EVALUATION.md#file-size-on-the-direct-internet-path) and [Wi-Fi connection comparison](TRANSPORT-EVALUATION.md#one-versus-three-https-connections-on-the-a30) measured the shared file handling code using temporary instrumented release builds. The uninstrumented packages were checked for startup only. All 14 device transfers verified. The A30 returned to Wi-Fi off and SIM data on with the installed app preserved.

Local review records are under `app/build/shared-281226/`. The `baseline` submissions, first `candidate` hold, `corrected` case union and `revised-windows` and `revised-a30` startup checks are separate. The 18 local cases retain every earlier requirement and add the short-read failure, exact credit boundary and delayed-credit cancellation. The final local review digest is `4fcf9a1449b1c0df09bcce537cf67d5535ac1d975eea1e2e83a4947b8b875a29`. The launch checks establish artifact identity and pairing-screen readiness only.

The follow-up investigation `size-281226` left application source unchanged. The local replay passed 36 tests, including a 52,428,802-byte WebRTC transfer with one end-of-file marker and one verified save. After a fixture adjustment invalidated the original evidence, both independent boundary cases ran again and passed. Device evidence is separate under `direct` and `lan-compare`. The [mobile](../evaluation/results/webrtc-size-a30-20261228.json) and [LAN](../evaluation/results/lan-size-a30-20261228.json) records identify the test builds. A Wi-Fi band change prevented a matched 5 GHz comparison.

### SESSION-32 · Android file selection and approval

PRD step 2 applies to both HTTPS and WebRTC. The receiver still decides before any file bytes leave the sender.

- [x] **PICK-01** Show local names and available sizes during copying, with measured byte progress. Keep Send disabled until the private batch is complete. Discard obsolete results after cancel, background failure, a peer offer or a new pairing.
- [x] **PICK-02** Hash during the existing copy. Use the OS modification timestamp on Android 8.1 and later. Validate the stamp and size at Send, reuse the digest for unchanged copies and rehash changed copies. Preserve one explicit offer per Send.
- [x] **PICK-03** Keep incoming approval controls usable while an interrupted picker finishes. The initial widget challenge reproduced both buttons being disabled. A permanent crossed-offer regression and the unchanged challenge passed after separating picker and approval controls.

On 28 December 2026, the original A30 app first showed the synthetic 64 MiB filename at 830 ms and became ready at 831 ms. The first revision showed the preview at 204 ms but still took 3,231 ms from Send to the local waiting screen. Five private timestamp checks showed Java dropping the milliseconds retained by Dart and the OS. The corrected release showed the filename at 317 ms, became ready at 1,176 ms and reached **Waiting for approval** about 50 ms after Send without another preparation screen. These are single observations from Android accessibility polling, measuring when the phone showed each state. Copy duration varies.

The isolated Windows receiver paired directly over WebRTC, verified the synthetic name, size and SHA-256, declined with zero file bytes received and disconnected. The A30 returned to its pairing screen. The synthetic file and both temporary Android test helpers were removed. No network settings or deployments changed. Android versions below 8.1 and a physical LAN replay of this picker change remain untested.

Local evidence under `app/build/picker-delay-281226/` includes the original and expanded baseline reports, the failed `candidate`, the `corrected` case union, the `fixed-a30` installation check and the `approval-a30` device test. The corrected release in `verified/` has SHA-256 `3001102b97be69d8cfbf8b81f618180c691981595d05108d8588a9e1fd4897a3`. Static analysis passed alongside 219 Flutter tests, 31 focused checks including the three challenges and five native JVM tests.

The independent local review passed all 13 cases with digest `0e9dfd644b7637bc68e9a7db93921b8baa3732f319512348e566791b98cb3d3e`. The Android maintainer should check for a busy picker after cancelling a stalled provider read and for a repeated preparation screen on versions using the older timestamp API. Neither case was measured in the A30 run.

### SESSION-33 · Direct saves and verified replacement

PRD steps 3 and 4 supersede the earlier automatic duplicate skipping in HASH-02 and HASH-03. The sender still computes SHA-256 and the receiver verifies every accepted copy. The receiver no longer reads or updates the desktop folder index. Existing index files and earlier transfer subfolders remain untouched.

- [x] **SAVE-01** Review and accept repeat offers without looking up previous downloads. A directory spy counted one listing on the old code and zero on the new path with 2,000 unrelated files and an identical copy present.
- [x] **SAVE-02** Write accepted files directly into the chosen directory after verification. Replace a same-name regular file without another prompt. Separate same-name items in a batch and avoid occupying a suffix that already belongs to another file. Preserve old contents on cancellation or damage and reject a directory or link as a replacement target.
- [x] **SAVE-03** Windows passed static analysis and 217 app tests. The 60 focused checks include three independent challenges. The native Windows desktop journey exercised pinned HTTPS, repeat saves, stale picker results and subset approval. A separate native WebRTC test covered both directions on Windows.
- [x] **SAVE-04** A separate A30 test app received three explicitly approved 2 KiB files from Windows over direct WebRTC. The second had identical bytes, the third changed bytes under the same name. Each receipt had the expected SHA-256 and the same single direct path. Removed the isolated package and its files. The local development-signed releases were checked for startup separately.

Evidence is under `app/build/save-291226/`. The baseline records include the original failed expectations. The updated component cases, independent tester observations and fingerprints are in `candidate/`. The Windows build regenerated Android’s test registrant in the workspace. After restoring the test version, the original launch record became stale. The replacement `delivery-a30/` check verifies the installed APK against the exact Android release inputs. The Windows launch check is in `install-windows/`. The two local packages and their checksums are in `current/`. No production services were changed.

The independent local review passed all 11 cases with digest `e1773816870b27886e232b1378a3f6733b3c9e4f3bc8344e46632f1efc1e1211`. The Windows tests covered case-insensitive names and occupied suffixes. Other filesystems may treat Unicode names differently. A separate process creating a suffix between the final check and rename remains untested.

### SESSION-34 · One-tap default destinations

Reopen SAVE-02 for discoverability. With just **Accept**, save documents to public Downloads on Android and desktop or Files on iOS. Prefer the phone gallery for supported photos and videos. Keep per-file fallback, verified replacement and access to completed files on cancellation. Leave existing Android private downloads untouched.

The initial source snapshot for `locate-291226` is `c2ddfa07875a12d65987625ed75045865ef4b04abda45c9905561cf6d9d5dcc6`. The cumulative cases under `app/build/locate-291226/media/` include the investigation (`d9ed2f63867da4f05b17f7c7808df46bb3125d9887c26ebf760e9cf1db3ba5e9`) and independent review (`7bcc0251fdbf38108541310ec74a8dffd86166fdcfd6d558ced22a27f57e0e9c`). Check default lookup, stale approval, verified publication and retained receipts independently of device visibility.

- [x] **LOCATION-01** PRD steps 3 and 4 now use one **Accept** action on all five platforms. Test the default and delayed directory lookups, duplicate taps, changed offers, mixed gallery results and retained files. A failed attempt to replace a protected regular file can use a free number. No destination inventory is required.
- [x] **LOCATION-02** Windows passed analysis, 231 app tests, 119 focused and independent checks, and the native pinned HTTPS desktop journey with a temporary Downloads provider. A separate run passed all 16 approval cases after switching the optional Wi-Fi viewer fixture to a per-run filename. The isolated A30 test used a paired in-process channel. Two three-file batches drove the real UI and native storage. The second pass checked replacement, Gallery for a valid PNG, Downloads for a text document and an invalid video, both Android indexes and the photo viewer. An earlier index query had a shell quoting error. Indexing is asynchronous. The second check confirmed visibility, not a timing guarantee.
- [x] **LOCATION-03** After a failing interruption test, separate the iOS Photos permission request from publishing an asset. Recheck cancellation after permission. The test now confirms no insertion after stopping. The iOS Files settings, add-only Photos path and both macOS Downloads entitlements were inspected locally. iOS, macOS, Linux and pre-Android 11 behavior still need native validation.
- [x] **LOCATION-04** The local development builds opened at pairing on Windows and the A30. The Android release was rebuilt with release plugin registration after a debug-only integration plugin caused the first compilation to fail. Its SHA-256 is `d5bd2bc8871b54fa1039532b7f5ab2106b2af82c3fd215d787c2ac755a26baff`. All 24 Windows ZIP members matched the running files. The ZIP SHA-256 is `2e1d228b261839430456df71b7669aa7d11f3c97671b13a857db06841d20e11d`. The two launch records and packages are under `app/build/locate-291226/{install-a30,install-windows,current}`. No production deployment changed.

**Android test incident.** The first test used a different application ID but retained the main Gradle namespace. Before an APK existed the Flutter integration runner resolved that namespace as its cleanup target. Android recorded removal of the main app on 29 December at 09:01. Private files and settings may have been deleted. The app had no retained package record and Android backup was disabled. The owner was informed and approved a fresh installation. Earlier data was not restored. The correction uses a standalone test build with separate namespace, Kotlin packages and provider authorities. Verify the compiled and installed identities before launch or removal. The cold-build regression guards both identities. The separate app and synthetic files were removed. Keep this incident open for any further report of lost data.

All 15 local cases passed independent review in `app/build/locate-291226/review/`. Review digest `42e51912ee84d321c7dd7287f6fa1b5e2dad3f140ac2d84c91e50c5149de0e92` covers the component checks. The final diff has SHA-256 `daff76ee41ccb60ee2711d2fcbe83b3f8e5c94c5349aa5072187038dc3524f0d`. The installation checks are separate. The local review does not establish recovery of earlier data or authorize a production release.

## 4 · Platform confidence

### GS-APPLE-1 · Apple verification · 30 December 2026

Base `172e6f3`, GlobalSend `0.1.3+4`. The independent investigation (`91f7ef70d637`) and blind review (`0fc645c4d26f`) identified the same risk in both receive paths. Verify each approved file after the entire batch finishes on a volume that aliases composed and decomposed names. Include a literal numbered name and a previously occupied suffix. Check macOS Finder separately from opening a document. Keep physical iOS discovery, network changes and Photos permission outcomes separate from simulator and mocked results.

#### GS-APPLE-1-R2 · Verified locally, distribution on hold

The Mac restarted after the external project volume reported I/O errors during a build. The startup filesystem check was clean. Git object verification, patch checks and recovered input hashes passed. This does not establish drive health. Leave the interrupted external build tree out of release decisions. All repeat builds used an isolated internal copy of the recovered worktree.

The independent investigation (`fac714116392`), blind review (`25bb87eabd4a`), adversarial testing (`2efa14fe79da`) and final audit covered the original incidents and later failures. **24 of 26** required cases have matching evidence. The local review checker exits 1 for `rev-ios-capability` and `rev-ios-resume`. No approval digest was issued. The later independent Windows tests supersede the five earlier Finder runs whose peer setup did not match the declared test contract.

**Toolchain and candidate.** Apple Silicon, macOS 27.3, Xcode and command-line SDKs 27.3, SwiftPM 6.4.4, CocoaPods 1.16.2. Both targets use SwiftPM. Flutter 3.50.2 and Dart 3.14.2 meet the lockfile and Dart constraints. The default Flutter 3.41.9 and Dart 3.11.5 do not. The cached WebRTC 150.7871.10 archive matched the package checksum. Offline locked resolution preserved `pubspec.lock`. Follow the [Apple build and paired test steps](../app/README.md#apple-builds-and-transfers).

| Check | Evidence and limits |
|---|---|
| Shared checks | 262 Flutter tests passed, including real one-minute expiry and reuse. The Windows migration and alternate loopback tests skipped on this Mac. Analysis and formatting passed. All 25 Worker and site tests passed locally. Five Android JUnit cases passed earlier in this session. Nine additional independent tests covered delayed folder errors, repeated taps, retired receipts and conflicting filenames. |
| Mac app | Both debug and release launched. The sandbox permits network client and server, read/write Downloads and user-selected files. The release executable and embedded App, Flutter, WebRTC, objective_c and zstd frameworks contain arm64 and x86_64. Only Apple Silicon executed. Desktop tests exercised nearby matching codes, typed words, selection, withdrawal during approval, disconnection and renewal. The native viewer check opened synthetic text. |
| iOS app | Simulator and unsigned arm64 release built. On iOS 18.5 Simulator, the original identity failed a real handshake and attempted internet fallback on three LAN cases. Installing the leaf alongside the PKCS#12 key passed two successive pinned connections, rejected the stale pin and passed all four routing cases. A separate simulator check saved PNG and MP4 to Photos, fell back to Files on denial, exercised clipboard and requested Quick Look. |
| Mac ↔ iOS Simulator | Four alternating rounds on one session per transport. The HTTPS run disabled signaling and decoded the displayed QR. The WebRTC run used six word shortcuts, live signaling and direct host/host ICE. Each direction exercised a 50,000,001-byte file, selective approvals, equivalent Unicode names, overwrite and on-disk SHA-256. The coordinator supplied QR or words and selections. No optical scanning was involved. |
| Physical iPhone ↔ Mac | iPhone 13 Pro Max on iOS 27.3.1 with a temporary development-signed test entry point. An early test coordinator timed out. Xcode then carried only the rendered QR and test status. The first captured invitation refused a connection. On retry the app reported startup renewal. With the refreshed invitation and signaling disabled, the normal Accept action saved 240,000 bytes in Documents, with no desktop folder button. The phone returned the file over the same pinned session. Both hashes matched `6cca582c0400be5a0275245f951a6525ae3695c95103ec3d6c2c80cdececaba6`. Retest the very first visible QR on cold start. |
| Galaxy A30 on SIM data | Wi-Fi stayed off. The existing Android 0.1.3+4 app received 540,000 bytes from the Mac in the earlier run. The physical iPhone later sent 240,000 bytes by direct WebRTC using the Android internet QR with no LAN endpoint. Android Downloads matched SHA-256 `d9691a4f4715cd12ca4330447edc8319bcc0b70212db0755025c9b982934fe4e`. The test removed its documents and the regular iPhone development app was reinstalled in place and launched. |
| Windows ↔ Mac | Separate Windows 11 Dart peers used the existing `172e6f3` checkout. SSH carried test coordination and invitation data. Files used pinned HTTPS. Both directions verified bytes and completion. The signed Mac received a 110,000-byte document. The native Mac picker selected a synthetic 110,000-byte Downloads document for return and Windows verified every byte. The first picker attempt exceeded the fixture deadline. Cancelling left the pair usable. |
| Signed Mac Finder | The initial detached folder opener could silently fail. Both receipt paths now use the native workspace channel. A first Windows helper closed before Done. On repeat Finder displayed the correct Downloads row, and Done returned to the same pair. After a second connection dropped during a 61 MiB file, the 110,000-byte first file remained intact and the incomplete file was absent. The retained home action also brought Finder forward. Both final observations completed within ten seconds. |

**Distribution checklist**

- [x] Locally verify the macOS 12+ and iOS 15+ minimums, version, bundle ID, display name, app privacy resource and framework architectures. The iOS project includes camera, local network, Photos add-only and Files settings. Both targets bundle [file timestamp reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons) for app-local copies and user-granted selections.
- [x] Sign a separate Mac copy with Developer ID Application, secure timestamps and hardened runtime. A hardened ad hoc trial failed WebRTC library validation. Signing the five embedded frameworks and app with one team fixed launch without disabling validation. The release copy excludes debugger attachment. Its main executable SHA-256 is `627614541bb3d0c2de95082adc1f5be3277cdf82a4587ac155a7bad9adf4871b` and App.framework SHA-256 is `c54fc8bebe8fe4a5531a10b17fedcede0544b5da932375bfccbfbd88ba19bde4`.
- [ ] **rev-ios-capability** Deferred to a future discovery update. After Apple approves [multicast](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast), verify the App ID, profiles and signed entitlements before testing discovery on hardware. [Local-network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) applies independently.
- [ ] **rev-ios-resume** Suspend across a real network change and expiry. Confirm old credentials stop working and the fresh invitation pairs. Exercise permission denial and recovery, physical camera, native picker, Photos, reopening, keyboard and rotation. Confirm true internet-disconnected LAN, Ethernet and hotspot transitions and hardware large-file memory use. No new Linux peer or Intel runtime check was available.
- [ ] Before direct Mac distribution, obtain permission to [notarize and staple](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), then test the downloaded candidate on a clean machine. For the [Mac App Store](https://docs.flutter.dev/deployment/macos), [iOS App Store and TestFlight](https://docs.flutter.dev/deployment/ios), confirm team access, App Store Connect records, eligible build numbers, appropriate Apple Distribution identities and profiles. Validate signed archives, aggregate [SDK manifests and signatures](https://developer.apple.com/support/third-party-SDK-requirements/), data disclosures and [export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/). No account, deployment or publication changes were made.

#### GS-APPLE-1 · Store support page · 30 December 2026

After the local Apple checks, the owner authorized the website update. The [support page](https://globalsend.jeero.one/support) now offers direct email, pairing help and file locations. The homepage and privacy policy link to it. The iOS and macOS `0.1.3` drafts both retained the new Support URL after reopening. The owner’s review contacts were unchanged. Neither draft was submitted.

The `support-01` baseline returned 400 at `/support` and sent visitors to GitHub. Investigation (`7ea4865613fb`) and blind review (`293bc2830571`) covered direct visits, repeat requests, navigation and native route isolation. Independent tests (`35ff45368a63`) added concurrent requests and a phone-width browser journey. All seven cases and 27 Worker tests passed. The independent candidate review passed (`ee083c2ebc32`).

Cloudflare routed 100% of `global-send` to `fec4aec2-3342-45b3-999c-079f60da7c7d`. The uploaded bundle matched the reviewed dry run (`751bb53c102f`). Repeated public GETs matched the Worker, HEAD and all three assets passed, and the live support HTML matched independently (`cf88d42a02d1`). Local and live Chromium checks covered 320, 375 and 1280 pixels with no console errors. Synthetic native v2 create and join passed before and after rollout. The [rollback procedure](../signaling/README.md#public-pages) uses `b6e232f3-320a-464a-9154-6accef5539d0`, which lacks the support page. The Apple distribution checks above remain open.

#### GS-APPLE-1 · TestFlight · 30 December 2026

Attempt `gs-flight-0134` used the normal `lib/main.dart` target from the local worktree on `172e6f3`. Both platforms retain `one.jeero.globalsend`, `0.1.3+4` and the locked dependencies. Xcode 27.3 built on internal storage with Flutter 3.50.2. Analysis passed. The staging copy initially missed the ignored Android wrapper. After restoring those inputs, both isolation tests passed and the full Flutter run reported 261 passes and two platform skips.

- [x] **test-macos-category** The primary Mac bundle was missing the App Store category. It now declares Utilities. The independent archive check rejected seven negative controls.
- [x] **inv-macos-signed-export** The first signed installer passed strict signature verification but Apple rejected its root-only embedded profile. Exporting inside a private directory with `umask 022` fixed it. The [package check](../app/README.md#apple-builds-and-transfers) failed on the old export and passed on the new one. Verified installer signing, the app and five universal frameworks, hardened runtime, sandbox file and network permissions, privacy manifest and absence of a debug entitlement. Apple online validation passed.
- [x] Xcode reported a successful macOS upload with version management disabled. The upload was generated from the validated archive. The separate local signed installer is a verification copy. The private internal group has one account and automatic distribution disabled. No public submission or external testing.
- [x] **Local archive control** On the Mac, selected a disposable iPhone 16 Pro simulator running iOS 18.5 from Nearby devices. Compared matching codes, allowed pairing, picked one synthetic text file in iOS Files and accepted it on Mac. Both endpoints reached Done. The Mac saved exactly one 12,728-byte file to Downloads with SHA-256 `22ab18ef731221d4acbe23fe3cb0bf0962d096d08184bf15c39f8330296a73fd`. Opening the receipt showed the original text in TextEdit. This used the ordinary Flutter entry point and the locally signed Mac archive. TestFlight delivery and physical iOS multicast remain separate checks.
- [ ] **inv-ios-signed-export** The original iOS archive compiled unsigned. The explicit profile lacked the [multicast grant](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast). The owner subsequently authorized internal build 4 without discovery and deferred discovery for the initial release. The App Store export still needs a new build number and signing verification.

**Processing correction and internal testing**

The original `gs-flight-0134` export passed local and online validation but Apple rejected it during processing with ITMS-90284. The three Swift package privacy bundles retained Apple Development signatures. Do not reuse the earlier `dist/GlobalSend-0.1.3+4-Apple-Builds/` artifacts for upload.

- [x] **inv-macos-processed**, `gs-bundles-0134`. Limited the team and signing identity to Runner Release using [private build settings](../app/README.md#apple-builds-and-transfers). Ordinary Debug and Release settings stayed unchanged without that file. The new verifier reproduced all three mismatches, rejected ten malformed controls and accepted the corrected package. The app now seals all six original plugin metadata and privacy files without separate signatures. The local candidate passed all six review cases and independent audit. Apple accepted the corrected upload as macOS 0.1.3 (4).
- [x] **inv-ios-processed**, `gs-interim-0134`. Xcode exported iOS 0.1.3 (4) for **TestFlight Internal Only**. In the private staging copy, `TransferPage._newModel` supplies null discovery only on iOS and `Runner.entitlements` is empty. LAN address lookup, QR and signaling remain wired. The normal checkout still requests multicast. Verified the IPA's signing profile and entitlements, arm64 frameworks, usage descriptions and privacy resources. Apple processed it as Internal. This build cannot be promoted to an App Store release.
- [x] Both versions show Testing in GlobalSend Internal, which uses manual distribution and has one tester. Recorded standard encryption outside the operating system and no distribution in France. No external testers or public submission.
- [x] Analysis passed. Normal Flutter suite passed 262 tests with two skips. Separate normal and interim checks passed 9 and 41 cases respectively. A listener fixture first waited for shutdown, then used a loopback address the QR parser rejects. The corrected check waits for publication and pairs on the Mac's private IP. A controlled signaling room verified six-word routing. These host checks do not prove native suspension or live WebRTC.
- [x] **inv-macos-installed** Installed from TestFlight, verified the beta receipt, distribution entitlements and three plugin bundles. The delivered executable had SHA-256 `42bbc2b3cb3febbfb0fcd8b36400063232b2a9891e5d7573408451028f993d57`. Launch and relaunch both reached the normal pairing screen. The copy button put the displayed words on the clipboard.
- [x] **Mac beta receipt control** Paired through Nearby with the normal iOS 18.5 simulator app, compared codes and selected the synthetic text document in Files. Both endpoints reached Done. Verified exactly one Mac Downloads file, matching all 12,728 bytes and SHA-256 `f6bbaeae16802577f8889f09a3a0847daea1513a71f8c6a1a32cfc11669e2ab1`. Opened it through the receipt and verified the marker in TextEdit. The simulator was removed.
- [x] **inv-ios-installed** The owner installed the internal beta from TestFlight on the physical iPhone. Observed the GlobalSend home screen, live QR countdown, Join and Scan QR through iPhone Mirroring. No independent hash of the installed phone binary was available. Clipboard handoff through Mirroring did not populate the join field. The owner paired using the iPhone invitation on the Mac.
- [x] **flight-ios-receive-open**, **flight-macos-receive-open** Sent the same synthetic document from the Mac beta to the physical iPhone. The iPhone verified its length and SHA-256, saved it under On My iPhone → GlobalSend and opened the expected text from the receipt. Removed the Mac source from Downloads, then selected the saved document in iOS Files and returned it in the same session. The Mac received one file with identical bytes and hash, and opened the marker in TextEdit. Closed the test document, removed the verified Mac copy and disconnected the idle test session. Both apps returned to pairing.
- [x] **Post-session invitations** Both betas showed a live QR countdown at 4:31 after disconnect. More than ten minutes later, the iPhone showed 4:17 and the Mac showed 4:10 on refocus, consistent with automatic renewal. No QR payloads or joining words were retained.
- [x] **Android peer setup** Installed and launched GlobalSend 0.1.3 (4) on a Redmi 7 running Android 10 for the owner’s separate-network check. Built the normal arm64 release target with Flutter 3.50.2 and the project’s local debug signing key. The installed APK matched SHA-256 `6fe09d5bd019335eaf905d166d4603b48da1db5c7f00022ad512268e81c6610e`. Preserved the lockfile and phone network settings.
- [x] **iPhone-initiated pairing across separate networks** The owner confirmed that the physical iPhone beta connected to the Redmi 7 using both its six-word invitation and its QR code. The Redmi used cellular data.
- [x] **Transfers across separate networks** The owner confirmed successful file transfers in both directions between the physical iPhone beta and the Redmi 7 on cellular data. The report covers both directions without attributing either transfer to a specific pairing method.
- [x] **Fully offline hotspot transfers** The owner confirmed that the physical iPhone beta and Redmi 7 paired by QR code and transferred files successfully over the Redmi hotspot without internet access. The QR code stayed available and the six-word joining controls disappeared as expected.
- [x] **inv-ios-first-qr** See the 2 January simulator and physical-device checks below. The cold-start test supplied the displayed QR image directly. The separate TestFlight check used the camera.
- [x] **inv-ios-resume** The owner verified renewal on build 5 after switching the backgrounded iPhone app to a cellular-backed hotspot. See the 2 January test below. **inv-ios-nearby** remains deferred until a multicast-enabled build.

Keep the local `dist/GlobalSend-0.1.3+4-TestFlight/` verification exports, archives, checksums and review records private. Xcode re-exported the archives for upload. Local export hashes and Apple-delivered binaries have separate identities.

#### GS-APPLE-1 · Mac App Store review · 30 December 2026

- [x] Attached the corrected macOS 0.1.3 (4) build and selected **Manually release this version**. Reopened the saved version and checked the build, release option, five screenshots, review video, support link, standard EULA and two-Mac review instructions. Verified free pricing and availability in 174 countries or regions, excluding France.
- [x] Completed the shared content rights declaration for licensed third-party material and accepted Apple's calculated 4+ rating without an override. Published the shared App Privacy responses. The Worker briefly retains an IP-derived client identifier and pairing attempt records for abuse prevention. Disclosed Device ID and Product Interaction as linked data for App Functionality with no tracking. The identifier derives from the network address, not a hardware serial number.
- [x] The owner authorized Mac review with manual release. The draft contained one item, macOS App 0.1.3, build 4. App Store Connect confirmed **1 Item Submitted**. At 21:00 IST the macOS Submission page showed **Waiting for Review** for 0.1.3 (4). iOS remained **Prepare for Submission**.
- [x] On 31 December 2026, App Store Connect showed **Rejected**. The single automated App Review message flagged `com.apple.security.network.server` because the analysis could not identify matching functionality. The pairing screen starts [a local HTTPS listener](../app/lib/lan.dart#L503) on OS-assigned ports and [receives discovery datagrams](../app/lib/discovery.dart#L293) on UDP port 48632. Removing the entitlement would break incoming connections.
- [x] Explained the incoming HTTPS listener and UDP discovery in App Review Information, the App Sandbox Information usage field for `com.apple.security.network.server` and a reply to Apple. The review steps use two Macs on the same private LAN. On Mac B, select Mac A under Nearby devices. Mac A receives the request. Compare codes, choose Allow on Mac A, then send a small document from B and accept it on A. This is a suggested review procedure. The prior Nearby test used a Mac and a simulator.
- [x] Resubmitted the same macOS 0.1.3 (4) binary on 31 December 2026 at 08:10 IST. App Store Connect showed the reply in the two-message thread and **Waiting for Review** for both the submission and build. Reopened the version and verified the saved explanations, manual release, five screenshots, preview and review video. iOS remained **Prepare for Submission**.
- [ ] Public release requires separate owner approval. Intel hardware testing remains outstanding.

#### GS-APPLE-1 · iOS App Review notes · 31 December 2026

- [x] Updated App Review Information for iOS 0.1.3. The notes explain how a second device scanning the iPhone's QR code opens an incoming HTTPS connection. They also describe UDP discovery on port 48632, the purpose of `com.apple.developer.networking.multicast`, and the absence of discovery in internal build 4. The review video uses a test peer for discovery.
- [x] Reopened the listing and verified all 23 nonempty lines, the attached iOS review video and the existing sign-in setting. No iOS build was selected or submitted. iOS remained **Prepare for Submission** and macOS remained **Waiting for Review**.

#### GS-APPLE-1 · iOS pairing without discovery · 2 January 2027

- [x] **PAIR-02-iOS** The owner deferred discovery until multicast approval. The normal iOS target now omits both the entitlement and the discovery service. Native local address lookup, the incoming HTTPS listener, QR scanning and internet pairing remain available. Android and desktop retain discovery.
- [x] **First QR** A startup connectivity event scheduled a renewal while the first QR was being prepared. An instrumented simulator run showed the first invitation lasting 48 ms. A loopback regression reproduced an unreachable first QR. The app now withholds an invitation due for replacement and closes a superseded signaling room before showing its words. Later changes still renew unclaimed invitations.
- [x] **Verification** `gs-iosqr-01` on Flutter 3.50.2 passed analysis and 270 Flutter tests with two platform skips. The unsigned iOS release built at 0.1.3 (4). On an iPhone 16 Pro simulator running iOS 18.5, five routing checks passed. With signaling disabled, a synthetic peer in the same process decoded the displayed QR image, paired over pinned HTTPS and sent an approved text file. A separate launch retained one QR through the first 500 ms after decoding and paired through that invitation. These checks did not use a physical camera or verify a signed release.
- [x] **Physical iPhone** `gs-usbqr-01` on iPhone 13 Pro Max, iOS 27.3.1. A development-signed test launcher called the production entry point with signaling disabled. The first displayed QR stayed valid for the 750 ms check. A Mac Dart peer received the PNG through a separate pinned test channel and paired over LAN HTTPS. Approval preceded file bytes. The iPhone saved 35,840 bytes and returned a different 73,728-byte file in the same session. Both checks verified exact bytes and receipts, then removed their synthetic files. USB handled installation and launch. The test automated acceptance and passed the QR image directly, so it did not exercise the camera or manual taps.
- [x] **Test setup and restoration** The Mac peer initially disconnected after approval. The direct Dart launcher could not load the native Zstandard asset. A standalone codec round trip reproduced the failure and passed with `dart run`. Use `dart run` for custom peers that exercise compressed sessions. Both directions then passed without changing the transfer implementation. Reinstalled the regular development build in place with production signaling enabled and multicast omitted. Xcode confirmed 0.1.3 (4) running.
- [x] **iOS archive** Build 4 was internal only. For `gs-ios5-01`, archived commit `bc1dec3` with Flutter 3.50.2, the locked dependencies and an iOS-only `--build-number=5` override. The project default stays at 0.1.3+4. Used standard App Store Connect distribution with automatic build numbering and internal-only restrictions both off.
- [x] **Local distribution checks** The 0.1.3 (5) IPA passed strict signature verification with macOS trust services, matching arm64 Runner UUIDs, the expected bundle ID and usage descriptions, no signed multicast entitlement and an App Store profile. A synthetic device-list profile was rejected. The sandbox initially failed trust evaluation. Xcode required the upload destination for its validation method. Correcting that setting produced a successful online validation. Xcode re-exports the archive for upload. The private local IPA hash does not identify the TestFlight installation.
- [x] **Listing** Saved manual release and verified the iOS notes describe incoming HTTPS, offline QR and six-word pairing. The private demonstration uses a supplied peer, as disclosed in the notes. Trimmed the discovery-only pairing screen from both public previews and validated the video files. Replaced the iPhone and iPad listing previews and retained five screenshots per device. The original clips remain in the Asset Library. Private archive, previews and verification records are under `dist/GlobalSend-0.1.3+5-iOS/`.
- [x] **Upload** Xcode reported success and App Store Connect showed iOS 0.1.3 (5) processing at 09:49 IST on 2 January. The macOS version still showed **Waiting for Review**. Apple Developer showed **Submitted** for the multicast request. Revisit **inv-ios-nearby** separately after approval.
- [x] **TestFlight** Processing completed. App Store Connect listed build 5 without the internal-only label. Recorded standard encryption outside Apple's OS and no distribution in France. Confirmed 174 available storefronts, with France the only exclusion. The GlobalSend Internal group showed build 5 as **Testing** with one tester. The owner installed from TestFlight in place. Xcode reported 0.1.3 (5) on the USB iPhone 13 Pro Max. This is a version check, not a hash of Apple's delivered executable.
- [x] **Physical camera and LAN** The owner scanned the installed Mac app's QR with the iPhone camera and confirmed pairing over Wi-Fi. Sent a 12,647-byte synthetic text file from macOS build 4, then accepted the iPhone's return in the same session. Removed the sender copy before receiving. Both files had SHA-256 `ce78336acc4bc88eb129fa076becd03967c6c2735d0151e08cd65a1251948ec4`. Removed the verified Mac test copy.
- [x] **Build selection** Attached iOS 0.1.3 (5) to the App Store version and saved. The internal-only build 4 was disabled in the selector. Verified manual release and the iOS review notes again.
- [x] **Network change and internet transfer** The owner backgrounded GlobalSend on the iPhone and switched Wi-Fi to an Android hotspot with mobile data on. The Mac stayed on its original network. The owner confirmed a fresh invitation on return and paired using the Mac's six words. Accepted the same synthetic file on the Mac after checking that its destination was absent. The received 12,647 bytes matched the original SHA-256 above. Removed the verified Mac copy. This exercised the separate-network path with the iPhone on Wi-Fi. Native iPhone cellular service was unavailable. No ICE candidate trace was collected.
- [x] **iOS submission** Submitted the single item iOS 0.1.3 (5) for App Review on 2 January 2027 at 10:08 IST. The submission detail confirmed the build and **Waiting for Review**. The version page retained manual release, the EULA and the iOS demo attachment. The separate macOS 0.1.3 (4) submission was still **Waiting for Review**. Neither platform was released.
- [ ] **Next** Check Apple's review decisions for each platform. Keep release manual pending owner authorization. Keep the multicast request separate from this submission.

### GS-STABLE-1 desktop release

Built and installed [GlobalSend 0.1.0](../app/README.md#package-the-x64-desktop-release) from the verified `0.1.0+1` x64 release bundles at `51d8881`. The two unsigned packages and `GlobalSend-0.1.0-SHA256SUMS.txt` are in the ignored top-level `dist/` directory. The existing A30 app matched the production arm64 APK. No Worker changes or publication were made.

| Installed target | Verification | Package SHA-256 |
|---|---|---|
| Windows 11 build 26300 | The Start menu shortcut now launches the installed app. All 24 release files and three signed Microsoft runtime DLLs matched the source manifest after installation and reinstallation. The running process loaded all three locally. | `ec56d818b7cb1006f84cc8dea1a219bc6d458024b7e2bc67384595dcc1172aa0` |
| Debian 12.15 | Stopped the old build-tree instance. The desktop entry launches the installed AppImage under `~/.local/opt/GlobalSend/`. One running instance matched the image and the 22-file Linux manifest. | `a430d3e6da0c05dee3d182e178b424bcd3589b9fefa7a335f20e5aaa246e3ef4` |

The installed apps used their normal file pickers, offers and acceptance screens. Each sender confirmed completion. Each receiver saved one file with the source size and independently verified SHA-256.

| Production test | Route and pairing | Bytes | SHA-256 |
|---|---|---:|---|
| GS-STABLE-I01 · Windows → Debian | LAN HTTPS, Nearby devices and matching-code approval | 246,783 | `0156bccb303ec4c308e249f04dc7f9d25fc111381e594a9d76b08a507d078dd6` |
| win-a30-live · Windows → A30 | Direct WebRTC, fresh phone QR and production signaling | 253,901 | `e53e2ca359e2897c8ec364051e757f4cd9782ae23fd88192e580711171f64b85` |
| deb-a30-live · A30 → Debian | Direct WebRTC, fresh phone QR and production signaling | 179,371 | `e10805ada3e4a60b1cf9dc5d5975d0b8c5970a020707f9a02f073259ddb718f0` |

The A30 had a validated mobile route and Wi-Fi off for both WebRTC transfers. Both desktops imported the QR from a temporary file. On Debian the ordinary display's file chooser lacked keyboard focus, so the phone test ran the installed desktop entry in Xvfb with the same user and home directory. Injected taps on Android document rows did not stage the file. The existing Android picker test's focused D-pad selection worked. Physical picker taps and camera scanning were outside this check. Test files were removed and GlobalSend returned to pairing on the normal desktops and phone.

Keep the release claim scoped to these two x64 desktop targets. Windows 10, Ubuntu, Fedora and clean-machine compatibility remain unverified. Retest any signed or rebuilt package. Retain the Inno version check that only trims trailing spaces and rejects plain and padded beta labels. For Windows delivery compare the expanded application manifest with the signed DLLs and release files. Verify the installer hash separately.

**Local verification passed.** The ignored `app/build/gs-stable1/` directory contains the original investigation, blind review and challenge reports (SHA-256 prefixes `478340180ecd`, `8598115a62eb` and `c64fec669cdd`), the six checks in `candidate/`, the `delivery-win/` and `delivery-deb/` receipts and `cleanup.txt`. The independent audit accepted the local scope under digest `85da12b541095ada5eaaa1dcc3c660f210cab13bb6ebfb30f87c9905c82bdae7`.

### GS-PACK-1 beta verification

The first unsigned local beta `0.1.0-beta.1` used the verified x64 release bundles at `51d8881`. The initial check found neither installer nor AppImage. Both scripts now live under their platform directories as requested.

| Local check | Observed result | Package SHA-256 |
|---|---|---|
| Windows 11 build 26300 · GS-PACK-I01, win-setup-payload, GS-PACK-T01, win-local-install | Installed all 24 files from the verified ZIP. All 13 PE inputs were AMD64. The responsive test process loaded three signed VC143 runtime DLLs from the app directory. Same-version reinstall and uninstall passed with existing shortcuts preserved. | `46624529c37503a428699113607f0081fb28b057bf319a9c8e69a129b09f6b02` |
| Debian 12.15 · GS-PACK-I02, linux-appimage-layout, GS-PACK-T02, linux-local-launch | All 22 files matched the tarball. Desktop entry, icon and libraries resolved. The GlobalSend window opened in normal and extraction modes under Xvfb. | `df21fc8ef6838311e3a0533bc8bdb754bbe0609212ffad7a515882aa1bb31957` |

Keep the packaging regressions in the next verification cycle. With a private build umask, check that the launcher remains executable and the data and metadata remain readable. With a previous AppImage present, omit either Flutter library or the type 2 runtime marker. All three originally reached staging. They now fail before staging and leave the prior image intact. The ten negative fixtures used simulated architecture results. The final image checks used native Linux tools.

Local records are under the ignored `app/build/gs-rc1/` directory. The original investigation, blind review and challenge reports have SHA-256 prefixes `315425f5efe9`, `078c1080b5fb` and `b97f377fc679`. The superseded preflight is retained. Use `candidate/` for the eight-case verification and review. The AppImage build used appimagetool `e8c1169c4af66c3184d7ee110713d4be04befe671fa358e2c1591ee840553b03` and runtime `617aa77314d57c8b8e4fae9c3f0b35af7b30d5529cb69e98f64f92510ed98a46`. Optional AppStream metadata remains absent.

**Local packaging passed independent review.** The auditor accepted the eight cases under review digest `caa0bf490826637d48e97ff2ab735b657e0c002160da5d06a6d3b5da8576f8b5`. The first Windows probe could not find the hidden window through the visible-window API. The corrected test checked the title and responsiveness of the exact process, then closed it normally. The Debian runs shared a temporary home across two virtual displays. Both packages and `SHA256SUMS.txt` were copied to the ignored top-level `dist/` directory and rechecked.

The beta pass tested local startup and file layout. GS-STABLE-1 above supersedes the beta for Windows 11 and Debian 12 and records the installed transfer checks.

### Cross-platform transfer checks

| Pair | What to verify |
|---|---|
| Windows ↔ Android | QR scanner, firewall, offline LAN, hotspot and reverse direction |
| Android ↔ iPhone | Local network permission, mobile switching, foreground transfer |
| iPhone ↔ macOS | Camera permission, storage permissions and save behavior. Verify that a batch with composed and decomposed Unicode spellings of the same name preserves both payloads on volumes that treat the spellings as equivalent. |
| Linux ↔ mobile | Network interfaces, scanning the desktop QR and destination permissions |
| Desktop ↔ desktop | Wi-Fi discovery, matching-code approval, large files and cancellation |

Finish each session with the changed paths, build and test evidence, remaining risks and the next concrete task. Separate simulated, loopback, hardware and internet results.
