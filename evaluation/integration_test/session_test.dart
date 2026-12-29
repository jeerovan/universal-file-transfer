import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:uft_evaluation/rtc.dart';
import 'package:uft_evaluation/session_channel.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'two native ordered channels run the shared file consent flow in both directions',
    (tester) async {
      await tester.pumpWidget(const SizedBox());
      final root = await Directory.systemTemp.createTemp('uft-channel-');
      addTearDown(() => root.delete(recursive: true));
      final address = (await localAddresses()).firstWhere(
        (a) => !a.contains(':'),
      );
      final peers = <RTCPeerConnection>[];
      final channels = <RTCDataChannel>[];
      final models = [TransferModel(), TransferModel()];
      addTearDown(() async {
        for (final m in models) {
          m.dispose();
        }
        for (final pc in peers) {
          await pc.close();
          await pc.dispose();
        }
      });
      Future<void> until(bool Function() ready) async {
        final end = DateTime.now().add(const Duration(seconds: 40));
        while (!ready() && DateTime.now().isBefore(end)) {
          await tester.pump(const Duration(milliseconds: 30));
        }
        expect(
          ready(),
          isTrue,
          reason: models.map((m) => m.stage.name).join(','),
        );
      }

      for (var i = 0; i < 2; i++) {
        final pc = await createPeerConnection({
          'iceServers': <Object>[],
          'sdpSemantics': 'unified-plan',
        });
        peers.add(pc);
        channels.add(
          await pc.createDataChannel(
            'files',
            RTCDataChannelInit()
              ..ordered = true
              ..negotiated = true
              ..id = 0
              ..binaryType = 'binary',
          ),
        );
      }
      // Local test signaling. No deployed Worker, STUN or relay is involved.
      for (var i = 0; i < 2; i++) {
        final pc = peers[i];
        final desc = i == 0 ? await pc.createOffer() : await pc.createAnswer();
        await pc.setLocalDescription(desc);
        await until(
          () =>
              pc.iceGatheringState ==
              RTCIceGatheringState.RTCIceGatheringStateComplete,
        );
        final sdp = localSdp((await pc.getLocalDescription())!.sdp!, address);
        await peers[1 - i].setRemoteDescription(
          RTCSessionDescription(sdp, desc.type),
        );
      }
      await until(
        () => channels.every(
          (c) => c.state == RTCDataChannelState.RTCDataChannelOpen,
        ),
      );
      for (var i = 0; i < 2; i++) {
        await models[i].attachChannel(
          attachDataChannel(channels[i], initiator: i == 0),
          'paired',
        );
        expect(models[i].stage, Stage.paired);
      }
      final data = Uint8List.fromList(List.generate(800003, (i) => i % 251));
      final file = await File(p.join(root.path, 'payload.bin'))
          .writeAsBytes(data);
      final skip = await File(p.join(root.path, 'skip.txt'))
          .writeAsString('Skip');
      final empty = await File(p.join(root.path, 'empty.txt')).create();
      final renamed = await file.copy(p.join(root.path, 'renamed.bin'));
      for (var i = 0; i < 2; i++) {
        final sender = models[i], receiver = models[1 - i];
        final inbox = await root.createTemp('peer-');
        await sender.selectFiles([file, skip, empty]);
        await sender.send();
        await until(() => receiver.stage == Stage.review);
        await sender.stop();
        await until(() => receiver.stage == Stage.stopped);
        expect(models.every((m) => m.paired), isTrue);
        expect(sender.canRetry, isTrue);
        expect(receiver.canRetry, isFalse);
        expect(sender.sending, isTrue);
        expect(receiver.sending, isFalse);
        await sender.send();
        await until(() => receiver.stage == Stage.review);
        expect(receiver.items.length, 3);
        expect(sender.bytes, 0);
        expect(receiver.savedFiles, isEmpty);
        receiver.choose(receiver.items[1], false);
        await receiver.accept(inbox);
        await until(() => models.every((m) => m.stage == Stage.complete));
        expect(receiver.savedFiles.length, 2);
        expect(await receiver.savedFiles.first.readAsBytes(), data);
        expect(await receiver.savedFiles.last.length(), 0);
        expect(await receiver.savedFiles.first.parent.list().length, 2);
        expect(sender.selected.length, 2);
        final original = receiver.savedFiles.first;
        for (final model in models) {
          model.reset();
        }
        await sender.selectFiles([file, skip, renamed]);
        await sender.send();
        await until(() => receiver.stage == Stage.review);
        expect(receiver.selected.length, 3);
        expect(sender.bytes, 0);
        expect(original.parent.path, inbox.path);
        receiver.choose(receiver.items[1], false);
        await receiver.accept(inbox);
        await until(() => models.every((m) => m.stage == Stage.complete));
        expect(sender.selected.length, 2);
        expect(receiver.bytes, data.length * 2);
        expect(receiver.savedFiles.first.path, original.path);
        expect(
          receiver.savedFiles.last.path,
          p.join(inbox.path, 'renamed.bin'),
        );
        expect(await receiver.savedFiles.last.readAsBytes(), data);
        expect(await File(p.join(inbox.path, 'skip.txt')).exists(), isFalse);
        expect(await inbox.list().length, 3);
        expect(await original.readAsBytes(), data);
        for (final model in models) {
          model.reset();
        }
      }
      debugPrint('RTC native two-way selected batch verified');
    },
  );
}
