import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

void main() {
  test(
    'a late approval cannot approve a retry or disconnect the pair',
    () async {
      final dir = await Directory.systemTemp.createTemp('approval-test-');
      addTearDown(() => dir.delete(recursive: true));
      final file = await File(p.join(dir.path, 'example'))
          .writeAsString('test');
      final toSender = StreamController<Object>();
      final toReceiver = StreamController<Object>();
      final delayed = <Object>[];
      final sender = FileSession.dataChannel(
        initiator: true,
        messages: toSender.stream,
        send: (frame) async => toReceiver.add(frame),
        disconnect: () async {},
      );
      final receiver = FileSession.dataChannel(
        initiator: false,
        messages: toReceiver.stream,
        send: (frame) async => delayed.add(frame),
        disconnect: () async {},
      );
      addTearDown(() async {
        await Future.wait([sender.close(), receiver.close()]);
        await Future.wait([toSender.close(), toReceiver.close()]);
      });
      final reviews = StreamController<void>();
      receiver.onOffer = (_) => reviews.add(null);
      final arrivals = StreamIterator(reviews.stream);
      addTearDown(reviews.close);
      addTearDown(arrivals.cancel);
      final results = <Outcome>[];
      receiver.onResult = results.add;
      await sender.offer([file]);
      expect(await arrivals.moveNext(), isTrue);
      await receiver.accept(dir, {receiver.files.single.id});
      await sender.withdraw();
      await sender.offer([file]);
      expect(await arrivals.moveNext(), isTrue);
      expect(results, [Outcome.cancelled]);
      expect(await dir.list().where((entry) => entry is Directory).length, 0);
      expect(receiver.incoming, isTrue);
      expect(receiver.bytes, 0);
      await receiver.decline();
      await sender.withdraw();
      await sender.offer([file]);
      expect(await arrivals.moveNext(), isTrue);
      final outcome = Completer<Outcome>();
      sender.onResult = outcome.complete;
      sender.onDisconnect = (_) => outcome.complete(Outcome.failed);
      await receiver.decline();
      // Two old replies arrive before the current decline, in wire order.
      expect(delayed, hasLength(3));
      delayed.forEach(toSender.add);
      expect(await outcome.future, Outcome.declined);
      expect(sender.files, isEmpty);
      expect(receiver.bytes, 0);
    },
    timeout: const Timeout(Duration(seconds: 8)),
  );

  test(
    'local file errors and cancelling preparation keep the peer paired',
    () async {
      final dir = await Directory.systemTemp.createTemp('prepare-test-');
      addTearDown(() => dir.delete(recursive: true));
      final source = File(p.join(dir.path, 'sample.txt'));
      final inbox = StreamController<Object>();
      final sent = <Object>[];
      final session = FileSession.dataChannel(
        initiator: false,
        messages: inbox.stream,
        send: (packet) async => sent.add(packet),
        disconnect: () async {},
      );
      final model = TransferModel();
      addTearDown(model.dispose);
      await model.attachChannel(session, 'pair');
      await model.selectFiles([source]);
      expect(model.stage, Stage.stopped);
      expect(model.paired, isTrue);
      model.reset();
      await source.writeAsString('fixture');
      await model.selectFiles([source]);
      final preparing = model.send();
      await model.stop();
      await preparing;
      expect(model.canRetry, isTrue);
      expect(sent, isEmpty);
      await source.delete();
      await model.send();
      expect(model.stage, Stage.stopped);
      expect(model.paired, isTrue);
      expect(sent, isEmpty);
      await source.writeAsString('restored');
      await model.send();
      expect(model.stage, Stage.review);
      expect(sent, hasLength(1));
      await session.close();
      await inbox.close();
    },
  );

  test('withdrawal permits retry and disconnect explains loss without session output', () async {
    final inbox = StreamController<Object>();
    final session = FileSession.dataChannel(
      initiator: true,
      messages: inbox.stream,
      send: (_) async {},
      disconnect: () async {},
    );
    final model = TransferModel();
    addTearDown(model.dispose);
    final originalPrint = debugPrint;
    addTearDown(() => debugPrint = originalPrint);
    var printed = false;
    debugPrint = (message, {wrapWidth}) => printed = true;
    await model.attachChannel(session, 'private-label');
    final dir = await Directory.systemTemp.createTemp('retry-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File(p.join(dir.path, 'private-name.txt'))
        .writeAsString('hidden text');
    await model.selectFiles([file]);
    await model.send();
    await model.stop();
    expect(model.paired, isTrue);
    expect(model.canRetry, isTrue);
    await model.send();
    expect(model.stage, Stage.review);
    expect(model.sending, isTrue);
    inbox.addError(const SocketException('secret endpoint'));
    await session.closed.timeout(const Duration(seconds: 3));
    await inbox.close();
    expect(model.paired, isFalse);
    expect(model.canRetry, isFalse);
    expect(model.stage, Stage.home);
    expect(printed, isFalse);
    final reason = model.lastStop!.message;
    expect(reason, contains('The connection closed.'));
    for (final secret in [
      'private-label',
      'private-name',
      dir.path,
      'hidden text',
      'secret endpoint',
    ]) {
      expect(reason.contains(secret), isFalse);
    }
  });

  test('review deadline expires the offer and keeps the channel', () {
    fakeAsync((time) {
      final inbox = StreamController<Object>();
      final sent = <Object>[];
      final session = FileSession.dataChannel(
        initiator: false,
        messages: inbox.stream,
        send: (packet) async => sent.add(packet),
        disconnect: () async {},
      );
      final results = <Outcome>[];
      session.onResult = results.add;
      const offer =
          '{"op":"offer","id":"AAAAAAAAAAAAAAAAAAAAAA==","files":'
          '{"BBBBBBBBBBBBBBBBBBBBBB==":{"fileName":"sample","size":0,'
          '"hash":"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"}}}';
      inbox.add(offer);
      time.flushMicrotasks();
      expect(session.incoming, isTrue);
      time.elapse(const Duration(seconds: 59));
      expect(session.incoming, isTrue);
      expect(results, isEmpty);
      expect(sent, isEmpty);
      time.elapse(const Duration(seconds: 1));
      expect(results, [Outcome.expired]);
      expect(session.incoming, isFalse);
      expect(sent, hasLength(1));
      inbox.add(offer.replaceFirst('AAAAAAAA', 'CCCCCCCC'));
      time.flushMicrotasks();
      expect(session.incoming, isTrue);
      unawaited(session.close());
      unawaited(inbox.close());
      time.flushMicrotasks();
      expect(time.nonPeriodicTimerCount, 0);
    });
  });
}
