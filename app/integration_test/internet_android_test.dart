// Run on a desktop with UFT_ADB_DEVICE set and the Android app on home.
// ADB reads the displayed QR in memory and taps only the named test offer.
// The desktop has no LAN endpoints in this test. All bytes travel via WebRTC.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/internet.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

import 'android_peer.dart';
import 'android_picker.dart';
import 'direct_pair.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final device = Platform.environment['UFT_ADB_DEVICE'];
  testWidgets(
    'Direct WebRTC with an authorized Android test device',
    (tester) async {
      await tester.pumpWidget(const SizedBox());
      final phone = AndroidPeer(device!, tester);
      late RTCPeerConnection peer;
      expect(signalingOrigin, 'wss://global-send.tojeevansingh.workers.dev');
      final service = InternetPairing(
        signalingOrigin,
        peerFactory: (config) async =>
            peer = await createPeerConnection(config),
      );
      final model = TransferModel(
        addresses: () async => [],
        openRoom: service.open,
      );
      final temp = await Directory.systemTemp.createTemp('uft-rtc-');
      addTearDown(() async {
        model.dispose();
        await temp.delete(recursive: true);
      });
      await phone.shell(['input', 'keyevent', '224']);
      final home = await phone.screen();
      expect(
        home.contains('One-time invitation QR code') &&
            home.contains('Scan QR') &&
            (home.contains('Internet') ||
                home.contains('Local network or internet')),
        isTrue,
        reason: 'Phone online QR',
      );
      final capture = await Process.run('adb', [
        '-s',
        device,
        'exec-out',
        'screencap',
        '-p',
      ], stdoutEncoding: null).timeout(const Duration(seconds: 12));
      expect(capture.exitCode, 0);
      final code = readCode(capture.stdout as Uint8List);
      debugPrint('RTC phone QR decoded in memory');
      await model.receive(code);
      if (!model.paired || !model.webRtc) {
        fail(
          'RTC failed to pair: ${model.lastStop?.message ?? model.stage.name}',
        );
      }
      await checkDirectPair(peer);
      debugPrint('RTC native phone paired');
      final tag = Platform.environment['UFT_PICKER_FIXTURE'];
      if (tag != null) {
        await checkAndroidPicker(phone, model, temp, tag);
        return;
      }
      final name = 'UFT-WebRTC-${DateTime.now().millisecondsSinceEpoch}.txt';
      final payload = 'GlobalSend WebRTC file test.\n' * 18000;
      final file = await File(p.join(temp.path, name))
          .writeAsString('$name\n$payload');
      await model.selectFiles([file]);
      final pair = model.pair;
      // Progress precedes enqueueing. Let the first compressed block go out
      // and cancel before the second, even on a fast connection.
      void cancelAfterFirstBlock() {
        if (model.stage != Stage.transferring || model.bytes <= 256 * 1024) {
          return;
        }
        model.removeListener(cancelAfterFirstBlock);
        unawaited(model.stop());
      }

      model.addListener(cancelAfterFirstBlock);
      for (final target in [Stage.stopped, Stage.complete]) {
        await model.send();
        expect(model.stage, Stage.review);
        final offer = await phone.screen();
        expect(
          offer.contains(name) && offer.contains('Accept'),
          isTrue,
          reason: 'RTC phone consent prompt for just this fixture',
        );
        expect(model.bytes, 0);
        await phone.tap(offer, 'Accept');
        final end = DateTime.now().add(const Duration(seconds: 30));
        while (model.paired &&
            model.stage != target &&
            DateTime.now().isBefore(end)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(model.stage, target);
        expect(model.paired && model.webRtc && model.pair == pair, isTrue);
        if (target == Stage.stopped) {
          final stopped = await phone.screen();
          expect(stopped.contains('Transfer cancelled'), isTrue);
          expect(stopped.contains('Try again'), isFalse);
          expect(model.canRetry, isTrue);
          await checkDirectPair(peer);
          debugPrint(
            'RTC Android stayed paired after partial transfer cancellation',
          );
        }
      }
      final receipt = await phone.screen();
      expect(receipt.contains(name) && receipt.contains('Done'), isTrue);
      debugPrint(
        'RTC verified Android receipt after explicit consent, ${await file.length()} bytes',
      );
      await phone.tap(receipt, 'Done');
      model.reset();
      await model.selectFiles([file]);
      await model.send();
      final duplicate = await phone.screen();
      expect(duplicate.contains('Already on this device'), isFalse);
      expect(duplicate.contains(name) && duplicate.contains('Accept'), isTrue);
      expect(model.bytes, 0);
      await phone.tap(duplicate, 'Decline');
      for (var i = 0; i < 100 && !model.canRetry; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(model.canRetry, isTrue);
      expect(model.bytes, 0);
      await phone.tap(await phone.screen(), 'Done');
      expect((await phone.screen()).contains('Choose files'), isTrue);
      debugPrint(
        'RTC Android offered the same file again and declined before download',
      );
      model.reset();
      await model.stop();
      expect(model.paired, isFalse);
      expect((await phone.screen()).contains('Scan QR'), isTrue);
      debugPrint('RTC disconnected, Android back on home');
    },
    skip: device == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
