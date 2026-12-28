# Universal File Transfer

Pair once to transfer files directly between devices. Use HTTPS on a reachable local network, direct WebRTC across networks, and clear hotspot instructions when neither works. File contents never go through an application relay.

**Project state · 28 December 2026**
The [Flutter app](app/README.md) supports QR-paired LAN transfers of individual files and batches for Android, iOS, Windows, macOS and Linux. See the [milestone checks](docs/IMPLEMENTATION.md) for tested targets and remaining hardware work. The shared workflow has also been tested over direct WebRTC data channels using local test signaling. Internet pairing through the native signaling service is still planned. The existing Jeerovan Connect website and deployed v1 Worker are separate projects.

## Start here

1. Open [NEXT_SESSION.md](NEXT_SESSION.md) for the current handoff.
2. Read [PRD.md](PRD.md) for user flows, decisions and acceptance criteria.
3. Review [Architecture](docs/ARCHITECTURE.md) for QR pairing, route selection and the LocalSend integration.
4. Use [Implementation plan](docs/IMPLEMENTATION.md) for milestones and checks.
5. See [Worker review](docs/WORKER-REVIEW.md) and the [source index](references/README.md) before porting any code.

## Pair and transfer

With a usable local connection, the app shows a QR code and its remaining lifetime. Use **Share QR** to share the current invitation privately and **Scan QR from file** to open a saved PNG or JPEG. On Android and iOS, **Scan QR** also opens the camera. [Pairing instructions](app/README.md#share-a-pairing-code) cover automatic renewal and the Linux save dialog.

On Windows, macOS and Linux, you can also choose a Universal File Transfer device under **Nearby devices** on the same Wi-Fi. Compare the codes and tap **Allow** on the other device only if both match. QR pairing works independently of discovery.

Use the pencil beside your device name to rename it. The name stays on this installation and is visible to nearby users while pairing. Keep the app open on both devices for discovery.

After pairing, either device can send files. The other device reviews each batch and accepts all or a subset. The app shares up to three HTTPS connections across the batch, splits files above 50 MB and verifies each file before saving it. Neither LAN pairing method needs internet access.

The interface follows the system’s light or dark appearance. On phones, pull down at the top of a portrait screen to bring the heading closer. Scroll up to return it. The main controls stay near the bottom while you review files.

<img src="docs/mobile-ivory-light.png" width="260" alt="Light Ivory phone layout with a sample QR and Scan QR button"> <img src="docs/mobile-ivory-dark.png" width="260" alt="Dark Ivory phone layout with the same sample QR and Scan QR button">

![Windows home screen showing a non-pairing sample QR](docs/desktop-preview.png)

## Code organization

The application lives in `app/`. The reference snapshots remain outside the build. [Architecture](docs/ARCHITECTURE.md) records the selective LocalSend port and native LAN protocol. The separate [desktop benchmark](evaluation/README.md) compares [HTTPS and WebRTC on a LAN](docs/TRANSPORT-EVALUATION.md). Reserve `signaling/` for future local Worker development.

No Cloudflare login or deployment configuration is needed to start. Run `flutter pub get` and `flutter run -d windows` from `app/` to try the Windows client.
