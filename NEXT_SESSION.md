# Continue GlobalSend

## Current handoff · 2 January 2027

The original Apple builds used `172e6f3` with the changes recorded in [GS-APPLE-1](docs/IMPLEMENTATION.md#gs-apple-1--apple-verification--30-december-2026). Keep the shared version `0.1.3+4`, `one.jeero.globalsend` and the existing lockfile. Follow the [Apple build commands](app/README.md#apple-builds-and-transfers) with Flutter 3.50.2 and Dart 3.14.2. Build on healthy storage from a clean output directory. The original build on the external drive was interrupted by I/O errors. After reboot the worktree and Git objects checked out, and the fresh Apple builds and tests ran on internal storage.

**Mac App Store** — Resubmitted macOS 0.1.3 (4) on 31 December 2026 at 08:10 IST. App Store Connect confirmed **Waiting for Review**. After the automated rejection, we explained `com.apple.security.network.server` in the reply, App Review Information and App Sandbox Information. The same build retains incoming LAN pairing, transfers and discovery. See the [submission record and reproduction steps](docs/IMPLEMENTATION.md#gs-apple-1--mac-app-store-review--30-december-2026). Check Apple's next response before taking further action. Manual release remains selected. Do not release the app without the owner's approval. iOS remains at **Prepare for Submission**.

See the [TestFlight record](docs/IMPLEMENTATION.md#gs-apple-1--testflight--30-december-2026). Apple processed macOS and iOS 0.1.3 (4). Both show Testing in GlobalSend Internal with one tester and manual distribution. The first Mac upload failed processing with ITMS-90284 even after online validation. Use [Runner-only signing and the installer check](app/README.md#apple-builds-and-transfers). The latest private artifacts are in `dist/GlobalSend-0.1.3+4-TestFlight/`.

The installed Mac and physical iPhone betas transferred a 12,728-byte text file in both directions during one session. The owner joined from the Mac with the iPhone invitation. Both receipts opened the file, and the returned bytes matched. The Mac beta also passed Nearby pairing with a discovery-enabled iOS simulator.

With the Redmi 7 on cellular data, the owner confirmed that the physical iPhone beta paired using both six words and QR scanning. File transfers succeeded in both directions across separate networks. On the fully offline Redmi hotspot, QR pairing and file transfers also succeeded, and the six-word controls disappeared as expected.

On 2 January, the first QR on a cold launch paired a physical iPhone 13 Pro Max with a Mac. That test supplied the displayed image directly. The owner then installed iOS 0.1.3 (5) through TestFlight and used the camera to scan the Mac's QR. The installed Mac and iPhone transferred a 12,647-byte synthetic file both ways in the same session with matching SHA-256.

The owner deferred iOS discovery until multicast approval. The standard iOS target now supports QR and six-word pairing without UDP discovery. See [the iOS release plan](docs/IMPLEMENTATION.md#gs-apple-1--ios-pairing-without-discovery--2-january-2027). Multicast approval can wait until the discovery update.

**iOS App Store** — Submitted 0.1.3 (5) on 2 January 2027 at 10:08 IST. App Store Connect confirmed **Waiting for Review** for both platforms. The iOS archive uses commit `bc1dec3` and an iOS-only build-number override. The owner verified invitation renewal and six-word pairing after moving the iPhone to an Android hotspot. The separate-network transfer to the Mac matched the original SHA-256. The iOS listing has corrected previews and incoming HTTPS review instructions. See the [iOS verification record](docs/IMPLEMENTATION.md#gs-apple-1--ios-pairing-without-discovery--2-january-2027).

Check each App Review decision. Both platforms use manual release. Do not release without the owner's authorization. The multicast request still showed **Submitted** on 2 January. The shared version remains 0.1.3+4.

All platforms show status and expiry above the current QR. [Six-word pairing](app/README.md#join-with-six-words) appears with a live internet room. Enter the words or four-letter shortcuts and press **Join**. Offline, scan the QR over Wi-Fi or a hotspot.

Each installation has an editable public name. The latest desktop check uses the regular Debian application in the user’s graphical session. The earlier headless integration test exits after testing, which removes its entry from nearby lists. Keep both apps on their home screen for manual discovery. See [device names](app/README.md#device-names) and the [desktop checks](app/README.md#optional-windows-and-debian-test).

The app in `app/` pairs before file selection. Phones show a QR above **Scan QR**. Desktops show a QR above **Nearby devices**. Android and desktop advertise and listen on connected Wi-Fi and Ethernet. Nearby pairing requires matching codes and **Allow** on the other device. Either device can send after pairing. **Cancel** stops the current batch on updated peers. **Done** leaves the session open. Start with [current evidence and open hardware checks](docs/IMPLEMENTATION.md) and [run instructions](app/README.md). Keep live optical scanning, native file dialogs, a physical network switch, Apple signing and Windows ↔ Android with internet disconnected on the hardware checklist. Leave the Jeerovan website and deployed v1 Worker unchanged.

Read the [transport evaluation](docs/TRANSPORT-EVALUATION.md) and SESSION-25 through SESSION-34 in the [implementation plan](docs/IMPLEMENTATION.md) before extending the transfer engine. The app prefers pinned HTTPS locally and can use direct WebRTC with the [GlobalSend Worker](signaling/README.md) for native v2 signaling. Test the save receipt during process shutdown before changing how the app closes a session.

**Accept** saves the selected files to their [default locations](app/README.md#sending-the-same-file-again) after verification. The Mac Downloads and iPhone Documents checks passed. Verify native Photos permission outcomes, camera and picker access on a physical iPhone. Follow the [isolated Android test instructions](app/README.md#android-receive-checks) to protect existing app data.

The [one versus three HTTPS comparison](docs/PARALLEL-HTTPS.md) used an earlier prototype. The app now shares three HTTPS request slots across approved files and splits each file strictly above 50,000,000 bytes into three ranges when supported. The original experimental patch is historical. Limit new test files to 1 GB (1000 decimal MB) each.

## Original project kickoff prompt

This prompt records the original milestone. Use the current handoff above to resume development.

> Continue Universal File Transfer in this directory. Read README.md, PRD.md, docs/ARCHITECTURE.md, docs/IMPLEMENTATION.md, docs/WORKER-REVIEW.md and references/README.md. Inspect the existing files before changing anything. Treat the Jeerovan and LocalSend snapshots as reference material.
>
> Implement milestone 1 now. Check the Flutter toolchain, evaluate the pinned LocalSend base and choose the least disruptive way to reuse its transfer flow. Explain the decision briefly and proceed. Preserve the handoff and attribution. Build an offline sender-hosted HTTPS transfer with single-use QR pairing, certificate pinning, file approval, progress, cancellation, verified save and clear hotspot guidance. Include QR image import for desktops without cameras. Prove it with a real file and tests on available targets. Do not stop at a plan or a UI mockup.
>
> Keep Android, iOS, Windows, macOS and Linux in scope. LAN must work without internet. The later internet path uses Jeerovan signaling and Cloudflare STUN for direct WebRTC only. Never add TURN, file relays, cloud storage or a required account. Leave the existing website, v1 Worker and production deployments unchanged. Report tested commands, results, missing hardware coverage and the next task.
