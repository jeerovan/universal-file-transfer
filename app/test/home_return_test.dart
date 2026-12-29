import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

Future<void> until(bool Function() ready) async {
  for (var n = 0; n < 200 && !ready(); n++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue);
}

void main() {
  test('a late network restart cannot clear a newer failure', () {
    fakeAsync((async) {
      final changes = StreamController<void>.broadcast(sync: true);
      final home = TransferModel(addresses: () async => []);
      home.start(changes.stream);
      async.flushMicrotasks();
      home.fail(Cancelled(), message: 'Old session');
      async.flushMicrotasks();
      changes.add(null);
      expect(home.lastStop, isNull);
      home.fail(Cancelled(), message: 'New failure');
      async.elapse(const Duration(milliseconds: 200));
      expect(home.lastStop?.message, 'New failure');
      home.dispose();
      unawaited(changes.close());
    });
  });

  test('broken QR setup returns to home without an immediate retry loop', () {
    fakeAsync((async) {
      var starts = 0;
      final broken = TransferModel(
        addresses: () async {
          starts++;
          throw StateError('unavailable');
        },
      );
      broken.start(const Stream<void>.empty());
      async.flushMicrotasks();
      expect(broken.stage, Stage.home);
      expect(broken.note, contains('Retrying automatically'));
      async.elapse(const Duration(seconds: 2));
      expect(starts, 1);
      async.elapse(const Duration(seconds: 1));
      expect(starts, 2);
      broken.dispose();
      async.elapse(const Duration(seconds: 4));
      expect(starts, 2);
    });
  });

  late Directory dir;
  late File file;
  late StreamController<Object> inbound;
  late FileSession session;
  late TransferModel model;
  late List<Stage> unpaired;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('uft-return-');
    file = await File(p.join(dir.path, 'fixture.txt')).writeAsString('hello');
    inbound = StreamController<Object>();
    session = FileSession.dataChannel(
      initiator: false,
      messages: inbound.stream,
      send: (_) async {},
      disconnect: () async {},
    );
    model = TransferModel(addresses: () async => ['127.0.0.1']);
    unpaired = [];
    model.addListener(() {
      if (!model.paired) unpaired.add(model.stage);
    });
  });
  tearDown(() async {
    model.dispose();
    await session.close();
    await inbound.close();
    await dir.delete(recursive: true);
  });

  Future<void> expectHome() async {
    expect(model.paired, isFalse);
    expect(model.stage, Stage.home);
    expect(model.canRetry, isFalse);
    expect(model.items, isEmpty);
    expect(model.sources, isEmpty);
    expect(model.bytes, 0);
    expect(model.size, 0);
    expect(unpaired, isNot(contains(Stage.stopped)));
    await until(() => model.qr != null);
    expect(model.stage, Stage.home);
    final next = jsonDecode(readCode(model.qr!)) as Map<String, dynamic>;
    expect(model.pair == (next["id"] as String).substring(0, 6), isTrue);
  }

  test('a peer disconnect returns directly to a fresh invitation', () async {
    await model.attachChannel(session, 'session');
    await model.selectFiles([file]);
    await inbound.close();
    await session.closed.timeout(const Duration(seconds: 3));
    await expectHome();
    expect(model.lastStop?.message, 'The other device disconnected.');
  });

  test(
    'review withdrawal preserves retry until the peer disconnects',
    () async {
      await model.attachChannel(session, 'session');
      await model.selectFiles([file]);
      await model.send();
      await model.stop();
      expect(model.paired, isTrue);
      expect(model.canRetry, isTrue);
      expect(model.pair, 'session');
      await inbound.close();
      await session.closed.timeout(const Duration(seconds: 3));
      await expectHome();
    },
  );

  test(
    'a withdrawn sender retries on the same channel with fresh review',
    () async {
      await model.attachChannel(session, 'session');
      await model.selectFiles([file]);
      await model.send();
      await model.stop();
      expect(model.canRetry, isTrue);
      await model.send();
      expect(model.stage, Stage.review);
      expect(model.paired, isTrue);
      expect(model.pair, 'session');
      expect(session.bytes, 0);
      expect(model.qr, isNull);
    },
  );

  test('Cancel with an older peer cleans staging and ignores late callbacks on home', () async {
    await model.attachChannel(session, 'session');
    final toPeer = StreamController<Object>();
    final peer = FileSession.dataChannel(
      initiator: true,
      messages: toPeer.stream,
      send: (frame) async {
        // Simulate a peer from before per-batch cancellation.
        final offer = jsonDecode(frame as String) as Map<String, dynamic>;
        inbound.add(jsonEncode(offer..remove('batchCancel')));
      },
      disconnect: () async {},
    );
    addTearDown(() async {
      await peer.close();
      await toPeer.close();
    });
    await peer.offer([file]);
    await until(() => model.stage == Stage.review);
    // The fixture holds back the response so no bytes race the cancellation.
    final dest = await dir.createTemp('receive-');
    await model.accept(dest);
    expect(model.stage, Stage.transferring);
    final stopping = model.stop();
    expect(model.paired, isFalse);
    await stopping;
    await session.closed.timeout(const Duration(seconds: 3));
    session.report?.call(Phase.transferring, 1);
    session.onDisconnect?.call(Cancelled());
    await expectHome();
    expect(
      (await dir.list(recursive: true).where((f) => f is File).toList()).length,
      1,
    );
    expect(await file.readAsString(), 'hello');
  });

  test('an invalid scan returns home with the reason and a new QR', () async {
    await model.receive('not a transfer code');
    await expectHome();
    expect(model.lastStop?.message, contains('valid transfer QR'));
    expect(model.note, isEmpty);
  });

  test(
    'a disconnection keeps only verified files until the next pair',
    () async {
      final changes = StreamController<void>();
      addTearDown(changes.close);
      model.start(changes.stream);
      await until(() => model.qr != null);
      await model.attachChannel(session, 'session');
      model
        ..stage = Stage.transferring
        ..sending = false
        ..items = [
          TransferItem('fixture.txt', 5)..saved = file,
          TransferItem('incomplete', 10)..bytes = 1,
        ];
      await inbound.close();
      await session.closed.timeout(const Duration(seconds: 3));
      await expectHome();
      expect(model.lastStop!.files, [file]);
      expect(model.lastStop!.message, 'The other device disconnected.');
      final first = model.qr;
      changes.add(null);
      await until(() => model.qr != null && model.qr != first);
      expect(model.lastStop!.message, isEmpty);
      expect(model.lastStop!.files, [file]);
      expect(await file.readAsString(), 'hello');
      final nextEvents = StreamController<Object>();
      final next = FileSession.dataChannel(
        initiator: true,
        messages: nextEvents.stream,
        send: (_) async {},
        disconnect: () async {},
      );
      await model.attachChannel(next, 'next');
      expect(model.lastStop, isNull);
      expect(model.items, isEmpty);
      await next.close();
      await nextEvents.close();
    },
  );

  test(
    'confirmation loss preserves a verified receipt and its saved file',
    () async {
      await model.attachChannel(session, 'session');
      // Supply the receiver state immediately after a verified rename.
      model
        ..stage = Stage.verifying
        ..sending = false
        ..items = [TransferItem('fixture.txt', 5)..saved = file];
      await inbound.close();
      await session.closed.timeout(const Duration(seconds: 3));
      expect(model.stage, Stage.complete);
      expect(model.paired, isFalse);
      expect(model.savedFiles.single, file);
      expect(model.note, contains('Confirmation was interrupted'));
      expect(await file.readAsString(), 'hello');
      model.reset();
      await expectHome();
    },
  );
}
