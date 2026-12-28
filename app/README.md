# Universal File Transfer

Run commands from this directory. Install Flutter, run `flutter pub get`, then `flutter run -d windows` or choose an attached native target from `flutter devices`. Package installation and builds can require internet access. The local transfer itself uses local sockets only.

## Transfer files

1. Join the same private network or connect one device to the other’s hotspot. Allow local network access on the trusted network. Keep both apps open.
2. Pair by scanning the other screen with **Scan QR** on a phone, or use **Scan QR from file** on any device to open a PNG or JPEG. You can also select a device under **Nearby devices** on a desktop. For nearby requests, compare the codes and tap **Allow** on the other device if they match. Decline unexpected requests.
3. Check the paired label on both devices. On either device, press **Choose files**, pick one or more files and press **Send file** or **Send files**. The app reads each source once to prepare its SHA-256 digest.
4. The other device reviews file names and sizes, unchecks any files to skip, then accepts or declines. Each transfer uses a fresh folder. Desktop recipients choose its parent. Mobile devices save files in the app’s private storage.
5. While preparing or waiting for approval, the sender can press **Cancel** and then **Try again** to send the same selection for fresh approval. A decline or one-minute review timeout also leaves both devices paired. The receiver can press **Done** or review the next offer as it arrives. Update both apps to use this behavior.
6. Wait for the receiver to verify each file and for the sender’s confirmation. Tap a saved file on the receipt to open it. If a name was already in use, the row shows the saved copy’s actual name. If the file is missing or no viewer is available, you can dismiss the message and try again. Desktops also offer **Show in folder**. For safety, the desktop app opens only recognized document, media and archive formats.
7. Press **Done** to send another batch in either direction. **Disconnect** ends pairing. Cancelling after transfer starts closes the session and removes incomplete files. When the connection ends, the pairing screen returns automatically with a fresh QR. You can tap verified files from an interrupted batch there until you start another pairing attempt. The files remain on disk. A completed transfer keeps its receipt.

The session shares three HTTPS data connections across all selected files. Files at or below 50 MB (50,000,000 bytes) use one request each. Larger files use three ranges. Offers may include up to 1,000 files. With an older app, the device showing the QR sends and the scanner receives. Update both apps to switch roles within a session.

### Share a pairing code

**Share QR** opens the system share sheet with the current PNG. Linux opens a save dialog so you can send the saved image yourself. Only share it privately with the device you intend to pair. Anyone with the image and access to the network can attempt to pair until the invitation is used, replaced or expires. Sharing leaves the countdown unchanged. If the code changes, send the new image. **Scan QR from file** accepts a PNG or JPEG up to 12 MiB and 16 megapixels.

Wi-Fi and a phone’s hotspot work without internet. A desktop on Ethernet can also display a QR for a phone connected to the same LAN. Without a usable local address, **Turn on a Wi-Fi hotspot** replaces the QR. Join the hotspot from the other device or connect both to the same Wi-Fi. The code appears automatically. This build does not yet support pairing over mobile data alone.

Unused QR codes refresh on network changes or after five minutes. Wi-Fi discovery uses the private IPv4 subnet and shows each app’s name and platform. Older peers may show a temporary identifier. Open the pairing screen on both devices. Allow UDP port 48632 and the app’s HTTPS listener on trusted networks. Wired and cellular-only connections do not enable discovery. If announcements are blocked, scan the QR with a phone. If guest Wi-Fi or a firewall isolates the devices, join a shared hotspot and try again.

## Device names

Select the pencil beside your name on the home screen. Choose a recognizable public name with up to 24 characters and press **Save**. Other people on the same Wi-Fi can see it while you are available to pair. It also appears in the QR invitation. Avoid personal details. Names can be duplicated or imitated, so always check both pairing codes.

The app saves the name locally. Renaming generates a fresh invitation. A previous listing can remain for a few seconds while its announcement expires. A closed app, a mobile app in the background or an app already in a session will drop off the nearby list.

## Sending the same file again

**Received earlier this session** means the offered SHA-256 matches a file this device verified and saved during the current pairing. A renamed copy can match. Different contents under the same name do not match. You can accept each copy separately. The app saves a fresh copy and keeps your earlier files.

The app remembers up to 1,000 distinct verified hashes in memory per pairing. Disconnecting clears them.

## If a transfer stops

Cancelling or letting an offer expire leaves the devices paired. The sender can retry and the receiver reviews the new offer. If the connection closes, check the message on the pairing screen. Open any files already saved, then pair again. If the devices can’t reach each other, try connecting both to the same hotspot.

The app does not keep a session log. A missed WebSocket pong can end the connection. Run `flutter test --no-pub --dart-define=UFT_REAL_TIMEOUT=true test/session_test.dart --plain-name "LAN heartbeat"` for the one-minute loopback check.

### Appearance and phone layout

Flutter follows the system appearance with the color roles in `lib/ivory_theme.dart`. The QR renderer shares the ink and paper values in `lib/ivory_palette.dart`. Keep native startup colors aligned with the two canvas values. Phone actions sit outside the scrolling file list. In portrait, `ReachView` uses the remaining downward drag at the top to move content closer while keeping 360 logical pixels available when space permits.

The [light](../docs/mobile-ivory-light.png) and [dark](../docs/mobile-ivory-dark.png) phone previews use a 390 × 844 Flutter layout on the Windows test engine. To generate the previews, set `UFT_PHONE_PREVIEWS` to an existing output directory and `UFT_PREVIEW_FILE` to a desktop PNG path. Run `flutter test --no-pub -d windows integration_test/preview_test.dart`. The test checks that the rendered code decodes to a non-pairing sample before saving the images.

![Windows pairing screen with a non-pairing sample code](../docs/desktop-preview.png)

## Checks

```sh
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze --no-pub
flutter test --no-pub --concurrency=1
dart test/local_peers.dart
dart test/local_peers.dart --lan
flutter test --no-pub -d windows integration_test/desktop_test.dart
```

The two-process checks pipe a QR PNG to a child process, write 8 MiB and compare every byte. The first maps a test QR address to loopback. The second uses real private interfaces. The desktop test launches the production entry point with file-dialog choices supplied by a fixture and a peer using the transfer library. For Linux use `-d linux`. The LAN checks require a usable private address. Neither substitutes for a separate phone and computer with internet disconnected.

### Opening a verified file

The desktop integration test checks which saved rows can be opened and verifies the missing-file dialog. Set the test process environment variable `UFT_OPEN_CHECK=1` to also launch the system text viewer with a generated file. On Linux use `-d linux` with a graphical session and an associated text viewer.

With the same flag, the Android Wi-Fi test below sends a generated PNG to the test phone. It checks the receipt, taps the saved row, looks for the Android viewer or chooser and returns to the paired session. This leaves one small image in the app’s private storage. Use an idle, unlocked test device.

### Wi-Fi integration tests

On a Wi-Fi desktop, add `--dart-define=UFT_WIFI_CHECK=true` to the desktop integration test to discover a second local instance, compare codes and exercise acceptance. The default test still covers QR pairing with supplied camera data.

For a physical Android check, open the app on an unlocked, authorized test phone with Wi-Fi and ADB. Set `UFT_ADB_DEVICE` to its serial in the test process environment and run `flutter test --no-pub -d windows integration_test/wifi_android_test.dart`. The test selects only the Android entry matching the phone’s Wi-Fi address, checks both screens in memory, taps **Allow** on a match and disconnects. This test assumes the Wi-Fi interface is named `wlan0`.

### Optional Windows and Debian test

For manual testing, build and launch the Linux app in the active graphical session. From the project root run `cd app`, `flutter pub get`, `flutter build linux --release`, then `./build/linux/x64/release/bundle/universal_file_transfer`. Leave it on the pairing screen. A test under a virtual display exits on completion and stops advertising. An installed or closed app will not appear in the list.

Set `UFT_DESKTOP_WIFI_PEER` in the Windows integration test environment to the Wi-Fi address of a running Linux app to check its name and platform in the Windows list. This test uses the address only to identify the expected listing. The app still needs to receive the announcement.

Only the integration test accepts an out-of-band scan. On Debian create a private `/tmp/uft-check-XXXXXXXX` directory with two mode-600 FIFOs named `pair1` (invitation) and `pair2` (synchronization before the return batch). Set `UFT_PAIR_PIPE` to the resulting absolute path for both test processes. The Windows test uses `UFT_PEER` for its SSH destination and `UFT_KNOWN_HOSTS` for a verified host-key file. Set up noninteractive SSH authentication outside the app. Never put passwords or invitation text in command arguments.

Start the desktop integration test on both machines. The default fixture passes the decoded QR through the private SSH pipe. For Wi-Fi discovery, also create a mode-600 FIFO named `pair3` and add `--dart-define=UFT_WIFI_CHECK=true` on both machines. The fixture exchanges the expected certificate fingerprint and comparison code in memory. Windows must discover the matching Linux endpoint over Wi-Fi. Debian taps **Allow** only on a match.

Debian sends first and Windows sends back over the same session. Each app offers six files in turn. The receiver checks the advertised sizes, selects five, uses the approval button and verifies every saved byte, including an uneven 50,000,002-byte file. The sender requires a receipt. Production builds do not read these test variables.

See [architecture](../docs/ARCHITECTURE.md), [verification status](../docs/IMPLEMENTATION.md) and [LocalSend attribution](THIRD_PARTY_NOTICES.md).
