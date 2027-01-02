// Run on macOS first, then on an iPhone simulator on the same Mac. The
// loopback connection passes the invitation and synchronizes test steps.
// All offers, file bytes and receipts go through the normal transfer session.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/device_name.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/internet.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/main.dart' show MainApp, TransferPage;
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/received_file.dart';
import 'package:universal_file_transfer/transfer_model.dart';

import 'direct_pair.dart';

const _port = int.fromEnvironment('GS_APPLE_TEST_PORT');
const _internet = bool.fromEnvironment('GS_APPLE_WEBRTC');
const _route = _internet ? 'WebRTC' : 'HTTPS';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Apple peers transfer both ways over $_route',
    (tester) async {
      final mac = Platform.isMacOS;
      expect(mac || Platform.isIOS, isTrue);
      final work = await Directory.systemTemp.createTemp('gs-apple-');
      addTearDown(() => work.delete(recursive: true));
      final peers = <RTCPeerConnection>[];
      if (_internet) {
        // Omit LAN endpoints so two engines on this Mac must use WebRTC.
        final service = InternetPairing(
          signalingOrigin,
          peerFactory: (config) async {
            final peer = await createPeerConnection(config);
            peers.add(peer);
            return peer;
          },
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ivoryTheme(Brightness.light),
            home: TransferPage(
              createModel: () => TransferModel(
                openRoom: service.open,
                addresses: () async => [],
                discovery: mac
                    ? WifiDiscovery(readLinks: () async => [])
                    : null,
                names: DeviceNames(() async => work),
                publish: publishReceivedFile,
              ),
            ),
          ),
        );
      } else {
        // MainApp without a room factory is the LAN-only app.
        await tester.pumpWidget(const MainApp());
      }
      final model = tester
          .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
          .map((widget) => widget.listenable)
          .whereType<TransferModel>()
          .single;
      Future<void> wait(bool Function() ready, String label) async {
        final limit = DateTime.now().add(const Duration(seconds: 45));
        while (!ready() && DateTime.now().isBefore(limit)) {
          if (model.lastStop != null || model.stage == Stage.stopped) break;
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(ready(), isTrue, reason: '$label at ${model.stage.name}');
      }

      await wait(() => model.qr != null, 'invitation');
      if (!mac) expect(model.discovery, isNull);
      expect(model.internetOnly, _internet);
      expect(model.joiningCode != null, _internet);
      expect(find.text('Join'), _internet ? findsOneWidget : findsNothing);
      expect(find.text(mac ? 'Nearby devices' : 'Scan QR'), findsOneWidget);

      final loopback = InternetAddress.loopbackIPv4;
      final Socket peer;
      if (mac) {
        final server = await ServerSocket.bind(loopback, _port);
        addTearDown(server.close);
        debugPrint('Apple test ready for simulator');
        peer = await server.first.timeout(const Duration(minutes: 3));
      } else {
        peer = await Socket.connect(
          loopback,
          _port,
          timeout: const Duration(seconds: 10),
        );
      }
      addTearDown(peer.destroy);
      final lines = StreamIterator(
        peer
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      Future<String> next() async {
        expect(
          await lines.moveNext().timeout(const Duration(seconds: 60)),
          isTrue,
        );
        return lines.current;
      }

      Future<void> sync(String step) async {
        peer.writeln(step);
        await peer.flush();
        expect(await next() == step, isTrue);
      }

      if (_internet) {
        if (mac) {
          expect(await model.joinByCode(await next()), isNull);
        } else {
          final words = model.joiningCode!.split(' ');
          expect(words.length, 6);
          peer.writeln(
            words.map((w) => w.length > 4 ? w.substring(0, 4) : w).join(' '),
          );
          await peer.flush();
        }
      } else if (mac) {
        await model.receive(readCode(base64Decode(await next())));
      } else {
        final image =
            tester.widget<Image>(find.byType(Image)).image as MemoryImage;
        peer.writeln(base64Encode(image.bytes));
        await peer.flush();
      }
      await wait(() => model.paired, _route);
      expect(model.webRtc, _internet);
      if (_internet) await checkDirectPair(peers.single);
      final pair = model.pair;
      final inbox = await (await receiveDirectory()).createTemp('gs-apple-');
      addTearDown(() => inbox.delete(recursive: true));
      final other = await work.createTemp('other-');
      final first = File(p.join(work.path, 'caf\u00e9.txt'));
      final second = File(p.join(other.path, 'cafe\u0301.txt'));
      final skip = await File(p.join(work.path, 'skip.txt'))
          .writeAsString('skip');
      final large = File(p.join(work.path, 'range.bin'));
      final block = Uint8List.fromList(List.generate(100000, (i) => i % 251));
      final out = await large.open(mode: FileMode.write);
      try {
        for (var i = 0; i < 500; i++) {
          await out.writeFrom(block);
        }
        await out.writeByte(42);
      } finally {
        await out.close();
      }
      await sync('paired');
      for (var round = 0; round < 4; round++) {
        final sending = round.isEven == mac;
        if (sending) {
          await first.writeAsString('first $round');
          await second.writeAsString('second $round');
          await model.selectFiles([first, second, if (round < 2) large, skip]);
          await model.send();
        } else {
          await wait(() => model.stage == Stage.review, 'approval');
          expect(model.bytes, 0);
          expect(model.items.map((item) => item.size), [
            7,
            8,
            if (round < 2) 50000001,
            4,
          ]);
          model.choose(model.items.last, false);
          await model.accept(inbox);
        }
        await wait(() => model.stage == Stage.complete, 'verified receipt');
        expect(model.pair == pair && model.paired, isTrue);
        expect(model.webRtc, _internet);
        if (!sending) {
          expect(model.savedFiles, hasLength(round < 2 ? 3 : 2));
          for (final item in model.selected) {
            final digest = await sha256.bind(item.saved!.openRead()).first;
            expect(digest.toString(), item.contentHash);
          }
          expect(await _inboxFile(inbox, first).readAsString(), 'first $round');
          expect(await _inboxFile(inbox, skip).exists(), isFalse);
        }
        debugPrint('Apple $_route round $round verified, sending=$sending');
        model.reset();
        await sync('done $round');
      }
    },
    skip: _port == 0,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}

File _inboxFile(Directory folder, File source) =>
    File(p.join(folder.path, p.basename(source.path)));
