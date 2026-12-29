import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/session_channel.dart';
import 'package:universal_file_transfer/transfer_model.dart';

// Simulate an ordered reliable channel with asynchronous native send completion.
class _Link extends Fake implements RTCDataChannel {
  late _Link other;
  final fragmented = Completer<void>();
  final resume = Completer<void>();
  final frames = <String>[];
  int binaryBytes = 0;
  @override
  dynamic Function(RTCDataChannelMessage)? onMessage;
  @override
  dynamic Function(RTCDataChannelState)? onDataChannelState;
  @override
  RTCDataChannelState? state = RTCDataChannelState.RTCDataChannelOpen;

  @override
  Future<void> send(RTCDataChannelMessage message) async {
    if (message.isBinary) {
      binaryBytes += message.binary.length;
    } else {
      final fragment = ascii.decode(base64Decode(message.text.substring(1)));
      final tag = fragment.startsWith('{"op":"withdraw"')
          ? 'withdraw'
          : 'offer';
      frames.add('${message.text[0]}$tag');
    }
    other.onMessage!(message);
    if (!message.isBinary &&
        message.text.startsWith('+') &&
        !fragmented.isCompleted) {
      fragmented.complete();
      await resume.future;
    }
  }

  @override
  Future<void> close() async {
    state = RTCDataChannelState.RTCDataChannelClosed;
    onDataChannelState?.call(state!);
  }
}

const _limit = Duration(seconds: 8);

void main() {
  for (final interrupt in [false, true]) {
    test(
      'withdraw ${interrupt ? 'during' : 'after'} a fragmented offer then reuse the session',
      () async {
        final dir = await Directory.systemTemp.createTemp('rtc-case-');
        final left = _Link(), right = _Link();
        left.other = right;
        right.other = left;
        final first = attachDataChannel(left, initiator: true);
        final second = attachDataChannel(right, initiator: false);
        final model = TransferModel();
        addTearDown(() async {
          if (!left.resume.isCompleted) left.resume.complete();
          model.dispose();
          await Future.wait([first.close(), second.close()]).timeout(_limit);
          await dir.delete(recursive: true);
        });
        await model.attachChannel(first, 'fixture');
        final files = <File>[];
        for (var i = 0; i < 94; i++) {
          files.add(
            await File(p.join(dir.path, 'document-$i.txt'))
                .writeAsString('item $i'),
          );
        }
        final terminal = Completer<Object>();
        second.onResult = (outcome) => terminal.complete(outcome);
        second.onDisconnect = (error) {
          if (!terminal.isCompleted) terminal.complete(error.runtimeType);
        };
        await model.selectFiles(files);
        final offering = model.send();
        await left.fragmented.future.timeout(_limit);
        expect(model.stage, Stage.review);
        expect(second.incoming, isFalse);
        final stopping = interrupt ? model.stop() : null;
        left.resume.complete();
        await offering.timeout(_limit);
        await (stopping ?? model.stop()).timeout(_limit);
        expect(left.binaryBytes, 0);
        expect(model.stage, Stage.stopped);
        expect(
          await terminal.future.timeout(_limit),
          Outcome.cancelled,
          reason: 'Delivered frame order ${left.frames}',
        );
        expect(second.incoming, isFalse);
        model.reset();
        final next = Completer<List<Offer>>();
        second.onOffer = next.complete;
        await model.selectFiles([files.last]);
        await model.send().timeout(_limit);
        expect(
          (await next.future.timeout(_limit)).single.name,
          'document-93.txt',
        );
        expect(left.binaryBytes, 0);
      },
    );
  }
}
