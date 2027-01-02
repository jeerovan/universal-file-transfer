# GlobalSend

[Website](https://globalsend.jeero.one/) · [Windows and Linux downloads](https://github.com/jeerovan/universal-file-transfer/releases) · [Support](https://globalsend.jeero.one/support) · [Privacy policy](https://globalsend.jeero.one/privacy)

Pair once to transfer files directly between devices. Use HTTPS on a reachable local network, direct WebRTC across networks, and clear hotspot instructions when neither works. File contents never go through an application relay.

**Project state · 29 December 2026**
The [Flutter app](app/README.md) targets Android, iOS, Windows, macOS and Linux. It prefers pinned HTTPS on a reachable LAN. Internet-enabled builds add a one-time [native signaling room](signaling/README.md) to the same QR. Without a route over the LAN, devices can negotiate direct, encrypted WebRTC. If that fails, connect both devices to a hotspot and scan again. See the [milestone checks](docs/IMPLEMENTATION.md) for tested targets and remaining hardware work.

## Start here

1. Open [NEXT_SESSION.md](NEXT_SESSION.md) for the current handoff.
2. Read [PRD.md](PRD.md) for user flows, decisions and acceptance criteria.
3. Review [Architecture](docs/ARCHITECTURE.md) for QR pairing, route selection and the LocalSend integration.
4. Use [Implementation plan](docs/IMPLEMENTATION.md) for milestones and checks.
5. See [Worker review](docs/WORKER-REVIEW.md) and the [source index](references/README.md) before porting any code.

## Pair and transfer

The pairing screen shows network availability and a countdown above the QR. Scan it on a phone or tablet. With a live internet invitation, the other person can also enter the six words below the QR and press **Join**. Keep the QR and words private. [Pairing instructions](app/README.md#join-with-six-words) cover shortcuts and automatic renewal.

On Windows, macOS and Linux, you can also choose a GlobalSend device under **Nearby devices** on the same local network over Wi-Fi or Ethernet. Compare the codes and tap **Allow** on the other device only if both match. QR pairing works independently of discovery.

On iPhone and iPad, scan the other device’s QR code to pair offline, or use the six words while online. Another phone can also scan your QR code. This release keeps iPhones and iPads off the **Nearby devices** list.

Use the pencil beside your device name to rename it. The app saves it locally and includes it in your QR code. On Android and desktop, nearby users can also see it while you’re available to pair.

After pairing, either device can send files. The other device reviews each batch and accepts all or a subset. LAN uses up to three HTTPS connections and splits files above 50 MB. WebRTC uses an ordered data channel with bounded, acknowledged writes. Both paths group disk writes, use [selective compression](docs/ARCHITECTURE.md#shared-file-blocks) when supported and verify each original file before saving it. Neither LAN pairing method needs internet access.

The interface follows the system’s light or dark appearance. On phones, pull down at the top of a portrait screen to bring the heading closer. Scroll up to return it. The main controls stay near the bottom while you review files.

<img src="docs/mobile-ivory-light.png" width="260" alt="Light Ivory phone layout with a sample QR and Scan QR button"> <img src="docs/mobile-ivory-dark.png" width="260" alt="Dark Ivory phone layout with the same sample QR and Scan QR button">

![Windows pairing screen with a sample QR, six words, Join and Nearby devices](docs/desktop-preview.png)

## Code organization

The application lives in `app/`. The reference snapshots remain outside the build. [Architecture](docs/ARCHITECTURE.md) records the selective LocalSend port and native protocols. The [desktop benchmark](evaluation/README.md) compares [HTTPS and WebRTC on a LAN](docs/TRANSPORT-EVALUATION.md). Native pairing uses the separate [GlobalSend Worker](signaling/README.md). The website continues to use its own v1 Worker.

No Cloudflare login or deployment configuration is needed to start. Run `flutter pub get` and `flutter run -d windows` from `app/` to try the Windows client.

## App icons

Keep [logo.svg](logo.svg) and the square [logo.png](logo.png) in sync. From `app/`, run `dart tool/generate_icons.dart` to resize the PNG for the shared header, Android, Windows and the Apple icon catalogs. The Linux window uses the bundled header image. A Linux desktop entry can use the SVG as its icon. The [preview test](app/README.md#appearance-and-phone-layout) regenerates the screenshots with a non-pairing QR code.
