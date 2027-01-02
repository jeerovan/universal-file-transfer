# GlobalSend

Run commands from this directory. Install Flutter, run `flutter pub get`, then `flutter run -d windows` or choose an attached native target from `flutter devices`. Package installation and builds can require internet access. The local transfer itself uses local sockets only.

## Application identity

GlobalSend uses `one.jeero.globalsend` on Android, iOS, macOS, Windows and Linux. Android and Apple platforms treat the new identifier as a separate app. Private settings and app-owned files do not move automatically. Keep the earlier app until you have saved anything you need from it.

On Windows, uninstall the earlier build through Settings before switching IDs. Both installers use the same folder and shortcuts, so the new installer stops if it detects the old registration. On Linux, update pinned shortcuts if they still reference the old desktop entry.

## Transfer files

1. For offline transfers, join the same private network or connect one device to the other’s hotspot. Allow local network access on the trusted network. For transfers across networks, use [internet-enabled builds](#internet-pairing-in-development) on both devices. Keep both apps open.
2. Scan the other device’s QR on a phone or tablet, or enter its six words and press **Join**. On a desktop you can also select a device under **Nearby devices** on Wi-Fi or Ethernet. Compare both screens and tap **Allow** on the other device if the codes match. Decline unexpected requests.
3. Wait for **Device paired** on both screens. Check the other device’s name when shown. On either device, press **Choose files** and pick one or more files. Android shows the selection and progress while copying and calculating SHA-256 in one pass. You can cancel here to discard the selection and stay paired. Other platforms start preparing while you review your selection. Press **Send file** or **Send files** to request approval. Nothing is offered until you press Send.
4. Review the incoming names and sizes, uncheck any files you don’t want, then tap **Accept** or **Decline**. The app uses the default location automatically. Only an operating system permission request may require another tap.
5. After pressing Send, the sender can press **Cancel** and then **Try again** to request fresh approval for the same selection. A decline or one-minute review timeout also leaves both devices paired. The receiver can press **Done** or review the next offer as it arrives. Update both apps to use this behavior.
6. Wait for the receiver to verify each file and for the sender’s confirmation. Tap a saved file on the receipt to open it. If a name was already in use, the row shows the saved copy’s actual name. If the file is missing or no viewer is available, you can dismiss the message and try again. Desktops also offer **Show in folder**. For safety, the desktop app opens only recognized document, media and archive formats.
7. Either device can press **Cancel** during transfer. Both stay paired on current versions of the app. Verified files remain available and unfinished files are removed. **Try again** asks for fresh approval and starts the selection over. Press **Done** to send a new batch in either direction. **Disconnect** ends pairing. An older peer may disconnect on cancellation. When the connection ends, the pairing screen returns automatically with a fresh QR. A network change clears the old status message. You can still tap verified files from an interrupted batch until you start another pairing attempt. The files remain on disk. A completed transfer keeps its receipt.

A LAN session shares up to three HTTPS data connections across the selected files. Files at or below 50 MB (50,000,000 bytes) use one request each. Larger files use three ranges. Offers may include up to 1,000 files. With an older app, the device showing the QR sends and the scanner receives. Update both apps to switch roles within a session.

### Join with six words

While the internet invitation is live, six temporary words, an entry field and **Join** appear below the QR. Tap or click the words to copy all six to the clipboard. Share them privately, just like a QR invitation. A successful pairing consumes both.

On the other device, paste the words or type them in order. For example, `apple river planet garden ocean sun` can be entered as `appl rive plan gard ocea sun`. Use the first four letters or the full word, including all letters of shorter words. Case, spaces and hyphens are handled automatically. Only use the words shown by GlobalSend.

Wi-Fi and a phone’s hotspot work without internet. A desktop on Ethernet can also display a QR for a phone connected to the same LAN. Without a usable local address or a live internet invitation the app suggests a hotspot. Join it from the other device or connect both to the same Wi-Fi. The local QR appears automatically.

### Internet pairing

Debug, profile and release builds use [GlobalSend signaling](../signaling/README.md) at `wss://globalsend.jeero.one`. While the pairing screen is open the app can create a temporary room. Use that same service for every live test through release. For a LAN-only build, pass `--dart-define=UFT_SIGNALING=`.

Wait for **Local network or internet** or **Internet** before giving someone the current words. They renew with the invitation and disappear if signaling drops. A local QR stays available when the listener remains reachable. Existing native QR invitations still work across compatible app versions. The Jeerovan website retains its separate pairing format.

Pinned HTTPS is tried first when available. After pairing, the transfer heading shows the direction and the line below shows the other device’s name when available. Both peers can offer files. The recipient has one minute to approve the selection. File names, contents and receipts stay between devices. The signaling service handles network addresses during negotiation. If direct connectivity is blocked, use a shared hotspot and scan a fresh QR.

After approval the apps automatically try Zstandard on suitable WebRTC transfers. Already compressed photos, videos and archives typically travel unchanged. Progress and speed describe the original file bytes, so a highly compressible file can show a speed above your network rate.

Unused QR codes refresh on network changes or after five minutes. Android and desktop discovery uses connected private IPv4 Ethernet and Wi-Fi subnets and shows each app’s name and platform. Older peers may show a temporary identifier. Open the pairing screen on both devices. Allow the app’s HTTPS listener on trusted networks. Discovery also uses UDP port 48632. Cellular-only connections do not enable discovery. For iPhone and iPad, or if announcements are blocked, scan the QR with a phone. If guest Wi-Fi or a firewall isolates the devices, join a shared hotspot and try again.

### Android receive checks

Use a disposable test device. From `app/`, run `dart tool/prepare_android_check.dart` and build in the generated directory with `flutter build apk --debug --dart-define=UFT_SIGNALING= --target=tool/android_receive_check.dart`. Check the APK, its activity and provider authorities all use `com.jeerovan.uft.locatecheck` before installing. Run only that APK and remove only the verified test package afterward. Do not run Flutter’s integration test command against a phone with a regular installation. On a cold build Flutter can infer the cleanup package from the Gradle namespace before the APK exists and uninstall the wrong app.

### Android selection and diagnostics

Android copies selected documents into temporary app storage using a 64 KiB buffer. Leave enough free space for the selected batch. Each item has its own directory, so repeated names remain independent. No files are offered until you tap **Send**. Cancelling a selection or finishing a transfer releases the private copies. When **Try again** is available, the app retains them until retry or reset.

Debug builds record picker events in the developer console only. To see them with an authorized test phone, use `adb logcat -v brief flutter:I "*:S" | Select-String 'UFT picker'` in PowerShell. The markers identify the active transport and selection outcome. They omit names, paths, document URIs, file contents and pairing credentials. Capture just these markers when diagnosing a failure.

Run `flutter test test/android_selection_test.dart test/selection_test.dart test/selection_cache_test.dart test/content_review_test.dart` from `app/` for early previews, hash reuse, cancellation, delayed results, temporary storage failures and retry. In `app/android/`, run `.\gradlew.bat :app:testDebugUnitTest --tests "*DocumentCopyTest"` for native streaming and validation. The optional Android sender check in `integration_test/internet_android_test.dart` requires a prepared, authorized device and synthetic fixtures. See [the signaling test guide](../signaling/README.md).

## Device names

Select the pencil beside your name on the home screen. Choose a recognizable public name with up to 24 characters and press **Save**. On Android and desktop, other people on the same local network can see it while you are available to pair. On all platforms it appears in the QR invitation and is sent to a paired internet peer. Avoid personal details. Names can be duplicated or imitated, so always check both pairing codes.

The app saves the name locally. Renaming generates a fresh invitation. A previous listing can remain for a few seconds while its announcement expires. A closed app, a mobile app in the background or an app already in a session will drop off the nearby list.

## Sending the same file again

Each acceptance downloads the selected files, even if they were received before. The app does not search existing folders for matching contents. It checks the length and SHA-256 of each download before replacing the previous file. An interrupted or damaged download leaves the previous file intact.

**Where files go**

| Platform | Documents and other files | Photos and videos |
| --- | --- | --- |
| Android | My Files → Downloads | Gallery, in Pictures or Movies |
| iOS | Files → On My iPhone or iPad → GlobalSend | Photos |
| Windows, macOS and Linux | System Downloads folder | System Downloads folder |

Look under each file on the receipt for its location. If the mobile gallery cannot accept a photo or video, look in the document location for that platform. The app requests permission to add to Photos on iOS. Android 10 and earlier may ask for storage permission. On desktop, use **Show in folder** to open the exact destination, including redirected Downloads folders.

The new location applies to new transfers. Files already in the app’s private Android storage or in older `Transfer-*` folders are not moved. Updating in place preserves private data. Uninstalling the app can delete it. A verified file replaces a writable file of the same name. Photos manages its own library entries. If two files in a batch have the same name, the first uses that name and the others get available numbered names. A directory or link at the requested path blocks the save.

## If a transfer stops

Cancelling or letting an offer expire leaves the devices paired. The sender can retry and the receiver reviews the new offer. If the connection closes, check the message on the pairing screen. Open any files already saved, then pair again. If the devices can’t reach each other, try connecting both to the same hotspot.

The app does not keep a session log. A missed WebSocket pong can end the connection. Run `flutter test --no-pub --dart-define=UFT_REAL_TIMEOUT=true test/session_test.dart --plain-name "LAN heartbeat"` for the one-minute loopback check.

### Appearance and phone layout

Flutter follows the system appearance with the color roles in `lib/ivory_theme.dart`. The QR renderer shares the ink and paper values in `lib/ivory_palette.dart`. Keep native startup colors aligned with the two canvas values. Phone actions sit outside the scrolling file list. In portrait, `ReachView` uses the remaining downward drag at the top to move content closer while keeping 360 logical pixels available when space permits.

The [light](../docs/mobile-ivory-light.png) and [dark](../docs/mobile-ivory-dark.png) phone previews use a 390 × 844 Flutter layout on the Windows test engine. To generate the previews, set `UFT_PHONE_PREVIEWS` to an existing output directory and `UFT_PREVIEW_FILE` to a desktop PNG path. Run `flutter test --no-pub -d windows integration_test/preview_test.dart`. The test checks that the rendered code decodes to a non-pairing sample before saving the images.

![Windows pairing screen with a non-pairing sample code](../docs/desktop-preview.png)

## Package the x64 desktop release

Start in `app/` on each build host. Use a clean release tree for the intended revision, run the checks below, then package it. The scripts consume the existing bundle and write to `app/build/distributions/` relative to the repository root. Both package names use `0.1.3` for app version `0.1.3+4`. Update both scripts and the installer version fields together when cutting a new version. Copy verified artifacts out of `app/build/` before running `flutter clean`.

### Windows installer

Use an x64 Visual Studio 2022 developer PowerShell with the C++ tools, the x64 VC143 redistributable files and [Inno Setup](https://jrsoftware.org/isinfo.php) 6.7.1. From a developer shell with `VCToolsRedistDir` set, run

```powershell
flutter build windows --release
if ($LASTEXITCODE) { throw 'Windows build failed' }
$crt = Join-Path $env:VCToolsRedistDir 'x64\Microsoft.VC143.CRT'
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" "/DVCRedistDir=$crt" windows\GlobalSend.iss
if ($LASTEXITCODE) { throw 'Installer build failed' }
```

The per-user installer targets Windows 10 or later with x64 support. It installs the Flutter runner, plugins and data alongside the x64 Microsoft redistributables `msvcp140.dll`, `vcruntime140.dll` and `vcruntime140_1.dll`. Use the redistributable folder from the build toolset. Verify Microsoft signatures, inspect the native imports and check the running app loads these DLLs from the install directory. Recheck on a clean Windows 10 x64 machine before public distribution.

### Linux AppImage

Use an x86-64 Linux host with Flutter's Linux build dependencies, Bash, binutils, coreutils and desktop-file-utils. Obtain the x86-64 [appimagetool](https://github.com/AppImage/appimagetool/releases) and [type 2 runtime](https://github.com/AppImage/type2-runtime/releases) in a local tools directory. Verify their release checksums and make appimagetool executable. With the tools in `$HOME/packaging-tools`, run

```bash
flutter build linux --release &&
APPIMAGETOOL="$HOME/packaging-tools/appimagetool-x86_64.AppImage" \
APPIMAGE_RUNTIME="$HOME/packaging-tools/runtime-x86_64" \
APPIMAGE_EXTRACT_AND_RUN=1 bash linux/build-appimage.sh
```

The AppImage includes the release bundle and uses the host's system libraries, including GTK. Test on each intended distribution. After downloading, run `chmod +x GlobalSend-0.1.3-Linux-x86_64.AppImage`, then launch it. Where FUSE mounting is unavailable, try `./GlobalSend-0.1.3-Linux-x86_64.AppImage --appimage-extract-and-run`.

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

### Apple builds and transfers

Use Flutter 3.50.2 with Dart 3.14.2 to reproduce [GS-APPLE-1](../docs/IMPLEMENTATION.md#gs-apple-1--apple-verification--30-december-2026). The project requires Dart `^3.14.2`. On this Mac, prepend `/Volumes/JS/Apps/flutter-3.50.2/bin` to `PATH` in each test shell. Both Apple targets use Swift Package Manager. Allow time for the first WebRTC download. Keep the locked versions and the upstream checksum.

```sh
flutter pub get --enforce-lockfile
flutter build macos --debug --no-pub
flutter build macos --release --no-pub
codesign --verify --deep --strict build/macos/Build/Products/Release/GlobalSend.app
open build/macos/Build/Products/Release/GlobalSend.app
flutter build ios --simulator --debug --no-pub
flutter build ios --release --no-codesign --no-pub
```

The Mac target requires macOS 12 or newer. iOS requires 15 or newer. The last command only compiles the device bundle. Installing on an iPhone requires a signing identity and profile authorizing the app's entitlements. Keep the team and provisioning material outside the repository.

For Mac App Store archives, keep signing settings on the Runner target. Passing `CODE_SIGN_IDENTITY` and `DEVELOPMENT_TEAM` globally to `xcodebuild` also signs Swift package resources. Xcode can leave those development signatures in a distribution export, causing ITMS-90284 after online validation succeeds.

In a private build copy, put these Release settings in the ignored `macos/Runner/Configs/AppStore.local.xcconfig`, replacing the team placeholder locally. Keep the directory private, use `umask 022` for Xcode and disable automatic version management. A restrictive export mask can leave the embedded profile readable only by root.

```xcconfig
DEVELOPMENT_TEAM[config=Release] = YOUR_TEAM_ID
CODE_SIGN_IDENTITY[config=Release] = Apple Development
ENABLE_HARDENED_RUNTIME[config=Release] = YES
```

Archive the normal Runner Release scheme for generic macOS with automatic signing. Export for App Store Connect, then inspect the signed installer in a fresh private directory. Run from `app/`, with `pkg` set to the installer path and `work` to the private directory.

```sh
pkgutil --check-signature "$pkg"
pkgutil --expand-full "$pkg" "$work/expanded"
python3 -B tool/verify_macos_store.py "$work/expanded/one.jeero.globalsend.pkg/Payload/GlobalSend.app"
```

The check requires the three locked Swift package privacy bundles to be intact and sealed by the app. Review the expected bundle list when dependencies change. Validate with Apple, then confirm processing in TestFlight after upload.

On iPhone and iPad, allow local network access and scan the other device’s QR code for offline transfers. Another phone can also scan the iOS QR. When online, six-word joining uses signaling without a nearby lookup. iOS devices stay off the desktop **Nearby devices** list.

The standard iOS target omits UDP discovery and Apple's [multicast entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast). After approval, verify the App ID and profiles, restore the entitlement and enable discovery together in `TransferPage._newModel`. Update the permission and review text, check the signed app, and test matching-code pairing on a physical device before shipping.

Run the following tests on an idle Mac with a private LAN address and a booted iPhone simulator. Set `SIMULATOR_ID` to its identifier from `flutter devices`. For a clean checkout, the Android isolation unit test also needs the ignored Gradle wrapper. If missing, restore only `gradlew`, `gradlew.bat` and `gradle/wrapper/gradle-wrapper.jar` under `android/` from the matching Flutter SDK's `bin/cache/artifacts/gradle_wrapper/`.

```sh
flutter test --no-pub -d macos --dart-define=UFT_WIFI_CHECK=true integration_test/desktop_test.dart
flutter test --no-pub -d macos --dart-define=UFT_CODE_CHECK=true integration_test/desktop_test.dart
flutter test --no-pub -d "$SIMULATOR_ID" integration_test/dual_route_test.dart
```

The dual-route suite first opens two successive TLS listeners, pairs with each and rejects a stale certificate pin. The other cases use the native interface list. A wrong pin or declined QR must never trigger an internet join. Only the unreachable route tries that fallback. On a cold launch, record whether the first visible QR renews while the network is settling. Keep a separate test for scanning the first visible invitation immediately.

For the paired run, start macOS first. Wait for `Apple test ready for simulator`, then run the second command in a separate terminal from the same directory. Use the same available loopback port in both commands and leave the Flutter test runner free until both finish.

```sh
flutter test --no-pub -d macos --dart-define=GS_APPLE_TEST_PORT=52371 integration_test/apple_transfer_test.dart
flutter test --no-pub -d "$SIMULATOR_ID" --dart-define=GS_APPLE_TEST_PORT=52371 integration_test/apple_transfer_test.dart
```

The default run disables signaling. To exercise the live direct WebRTC route, add `--dart-define=GS_APPLE_WEBRTC=true` to both commands. That fixture omits local endpoints and checks the selected ICE candidates. Loopback carries the QR image or word shortcuts and synchronizes steps. File bytes and receipts use the paired session. The test supplies synthetic selections and writes to temporary subdirectories of Downloads and Documents. It does not exercise a camera or native file dialog.

Integration tests replace the debug entry point. Rebuild ordinary app bundles before manual testing. Check both Mac bundles with `codesign --verify --deep --strict`. If a previous test's nested framework fails verification, quit that test, move its generated Debug app aside and rebuild. Preserve user data and shared caches.

For a local hardened Mac check, sign all embedded frameworks and the app with the same Developer ID Application identity. Use the five release entitlements, keep library validation enabled and verify all architectures. Recheck WebRTC loading, a picker send, Downloads and both Finder receipt actions on the signed build. A locally launched copy still needs [notarization and a Gatekeeper check](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) before direct distribution.

### Opening a verified file

The desktop integration test checks which saved rows can be opened and verifies the missing-file dialog. Set the test process environment variable `UFT_OPEN_CHECK=1` to also launch the system text viewer with a generated file. On Linux use `-d linux` with a graphical session and an associated text viewer.

With the same flag, the Android Wi-Fi test below sends a generated PNG to the test phone. It checks the receipt, taps the saved row, looks for the Android viewer or chooser and returns to the paired session. Use an idle, unlocked test device. After the check, remove the generated `UFT-viewer-*.png` shown on the receipt from Gallery or Downloads.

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
