import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/internet.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

import 'direct_pair.dart';

// The UI throttles notifications and a compressed transfer may finish between
// two pumps. Observe the real byte counter before the next block is queued.
class _Host extends TransferModel {
  _Host({required super.openRoom}) : super(addresses: () async => []);

  void Function(int)? onPartial;
  @override
  set bytes(int value) {
    super.bytes = value;
    if (stage == Stage.transferring && value > 0 && value < size) {
      onPartial?.call(value);
    }
  }
}

class _Probe implements PairingRoom {
  _Probe(this.room);
  final PairingRoom room;
  @override
  RoomTicket get ticket => room.ticket;
  @override
  Future<void> close() => room.close();
  @override
  Future<void> waitForJoin() => room.waitForJoin();
  @override
  Future<FileSession> connect(Invitation invite, String? name) async {
    try {
      return await room.connect(invite, name);
    } catch (e, stack) {
      final loc = RegExp(r'(internet|session_channel)\.dart:\d+')
          .allMatches(stack.toString())
          .map((e) => e.group(0))
          .take(4)
          .join(' ');
      debugPrint('RTC failure ${e.runtimeType} at $loc');
      rethrow;
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final manual in [false, true]) {
    testWidgets(
      'Direct WebRTC via ${manual ? 'six words' : 'QR'} transfers approved files both ways',
      (tester) async {
        await tester.pumpWidget(const SizedBox());
        expect(signalingOrigin, 'wss://globalsend.jeero.one');
        final peers = <RTCPeerConnection>[];
        final service = InternetPairing(
          const bool.fromEnvironment('UFT_LOCAL_WORKER')
              ? 'ws://127.0.0.1:8797'
              : signalingOrigin,
          peerFactory: (config) async {
            final peer = await createPeerConnection(config);
            peers.add(peer);
            return peer;
          },
        );
        final probe = await createPeerConnection(directConfig);
        final probeChannel = await probe.createDataChannel(
          'files',
          RTCDataChannelInit()
            ..negotiated = true
            ..id = 0,
        );
        final data = (await probe.createOffer(dataOnly)).sdp!;
        expect(RegExp(r'^m=', multiLine: true).allMatches(data).length, 1);
        validateSdp(data);
        await probeChannel.close();
        await probe.close();
        await probe.dispose();
        final folder = await Directory.systemTemp.createTemp('uft-internet-');
        final host = _Host(
          openRoom: (ticket) async => _Probe(await service.open(ticket)),
        );
        final guest = TransferModel(
          openRoom: (ticket) async => _Probe(await service.open(ticket)),
          addresses: () async => [],
        );
        addTearDown(() async {
          host.dispose();
          guest.dispose();
          await folder.delete(recursive: true);
        });
        Future<void> wait(bool Function() ready, String step) async {
          final end = DateTime.now().add(const Duration(seconds: 48));
          while (!ready() && DateTime.now().isBefore(end)) {
            if (host.lastStop != null || guest.lastStop != null) break;
            await tester.pump(const Duration(milliseconds: 50));
          }
          if (!ready()) {
            fail(
              'Native check $step, host ${host.stage.name} guest ${guest.stage.name}, ${host.lastStop?.message ?? ''} ${guest.lastStop?.message ?? ''}',
            );
          }
        }

        await host.refresh();
        await wait(() => host.internetOnly, 'create');
        if (manual) {
          final words = host.joiningCode!.split(' ');
          expect(words.length, 6);
          final short = words
              .map((w) => w.length > 4 ? w.substring(0, 4) : w)
              .join(' ');
          expect(await guest.joinByCode(short), isNull);
        } else {
          await guest.receive(readCode(host.qr!));
        }
        await wait(() => host.webRtc && guest.webRtc, 'pair');
        expect(host.pair == guest.pair, true);
        expect(peers.length, 2);
        for (final peer in peers) {
          await checkDirectPair(peer);
        }
        debugPrint('RTC verified native peers after signaling handoff');
        final payload = Uint8List.fromList(
          List.generate(1510123, (i) => i % 251),
        );
        final source = await File(p.join(folder.path, 'payload.bin'))
            .writeAsBytes(payload);
        final unwanted = await File(p.join(folder.path, 'skip.txt'))
            .writeAsString('not selected');
        for (final (sender, receiver) in [(host, guest), (guest, host)]) {
          final inbox = await folder.createTemp('inbox-');
          await sender.selectFiles([source, unwanted]);
          await sender.send();
          await wait(() => receiver.stage == Stage.review, 'review');
          expect(receiver.bytes, 0);
          final pair = host.pair;
          final interrupted = Completer<int>();
          host.onPartial = (count) {
            if (sender == host && count <= 256 * 1024) return;
            host.onPartial = null;
            interrupted.complete(count);
            unawaited(host.stop());
          };
          await receiver.accept(inbox);
          final partial = await interrupted.future.timeout(
            const Duration(seconds: 10),
          );
          expect(partial, inExclusiveRange(0, payload.length));
          await wait(
            () =>
                sender.stage == Stage.stopped &&
                receiver.stage == Stage.stopped,
            'cancel',
          );
          expect(
            host.webRtc &&
                guest.webRtc &&
                host.pair == pair &&
                guest.pair == pair,
            isTrue,
          );
          expect(peers.length, 2);
          expect(sender.canRetry, isTrue);
          expect(receiver.canRetry, isFalse);
          expect(
            await folder
                .list(recursive: true)
                .any((f) => f.path.endsWith('.part')),
            isFalse,
          );
          await sender.send();
          await wait(() => receiver.stage == Stage.review, 'review retry');
          expect(receiver.bytes, 0);
          expect(sender.bytes, 0);
          debugPrint(
            'RTC ${host == sender ? 'sender' : 'receiver'} cancelled mid-transfer and retried on original peers',
          );
          receiver.choose(receiver.items.last, false);
          await receiver.accept(inbox);
          await wait(
            () =>
                receiver.stage == Stage.complete &&
                sender.stage == Stage.complete,
            'transfer',
          );
          expect(receiver.savedFiles.length, 1);
          expect(
            await receiver.savedFiles.single.readAsBytes(),
            orderedEquals(payload),
          );
          sender.reset();
          receiver.reset();
        }
        debugPrint(
          'RTC two-way transfer, consent, selection and SHA-256 passed',
        );
        await guest.stop();
        await wait(() => !host.paired && !guest.paired, 'disconnect');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
