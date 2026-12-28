# Continue Universal File Transfer

## Current handoff · 28 December 2026

All platforms now show a countdown for active invitations and support [sharing the current QR and scanning a saved image](app/README.md#share-a-pairing-code). Linux uses a save dialog to prepare the PNG for sharing. These invitations still require a reachable LAN.

Each installation has an editable public name. The latest desktop check uses the regular Debian application in the user’s graphical session. The earlier headless integration test exits after testing, which removes its entry from nearby lists. Keep both apps on their home screen for manual discovery. See [device names](app/README.md#device-names) and the [desktop checks](app/README.md#optional-windows-and-debian-test).

The LAN app in `app/` pairs before file selection. Phones show a QR above **Scan QR**. Desktops show a QR above **Nearby devices**. Both advertise and listen only on connected Wi-Fi. Nearby pairing requires matching codes and **Allow** on the other device. Either device can send after pairing. **Done** leaves the session open. Start with [current evidence and open hardware checks](docs/IMPLEMENTATION.md) and [run instructions](app/README.md). Keep live optical scanning, native file dialogs, a physical network switch, Apple signing and Windows ↔ Android with internet disconnected on the hardware checklist. Leave the Jeerovan website and deployed v1 Worker unchanged.

Read the [LAN transport evaluation](docs/TRANSPORT-EVALUATION.md) before extending the transfer engine. The same session model ran over native ordered WebRTC channels in `evaluation/integration_test/session_test.dart`. The adapter lives in `evaluation/lib/session_channel.dart`. Local test signaling is separate from the native internet signaling milestone. Direct WebRTC worked over UDP and TCP. Keep the working HTTPS LAN default and test the save receipt during process shutdown before changing how the app closes a session.

The [one versus three HTTPS comparison](docs/PARALLEL-HTTPS.md) used an earlier prototype. The app now shares three HTTPS request slots across approved files and splits each file strictly above 50,000,000 bytes into three ranges when supported. The original experimental patch is historical. Limit new test files to 1 GB (1000 decimal MB) each.

## Original project kickoff prompt

Open the root of the Universal File Transfer repository as the workspace. Paste the following prompt into the new session.

> Continue Universal File Transfer in this directory. Read README.md, PRD.md, docs/ARCHITECTURE.md, docs/IMPLEMENTATION.md, docs/WORKER-REVIEW.md and references/README.md. Inspect the existing files before changing anything. Treat the Jeerovan and LocalSend snapshots as reference material.
>
> Implement milestone 1 now. Check the Flutter toolchain, evaluate the pinned LocalSend base and choose the least disruptive way to reuse its transfer flow. Explain the decision briefly and proceed. Preserve the handoff and attribution. Build an offline sender-hosted HTTPS transfer with single-use QR pairing, certificate pinning, file approval, progress, cancellation, verified save and clear hotspot guidance. Include QR image import for desktops without cameras. Prove it with a real file and tests on available targets. Do not stop at a plan or a UI mockup.
>
> Keep Android, iOS, Windows, macOS and Linux in scope. LAN must work without internet. The later internet path uses Jeerovan signaling and Cloudflare STUN for direct WebRTC only. Never add TURN, file relays, cloud storage or a required account. Leave the existing website, v1 Worker and production deployments unchanged. Report tested commands, results, missing hardware coverage and the next task.
