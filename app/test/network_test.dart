import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/transfer_model.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/invitation.dart';

Future<void> until(bool Function() ready) async {
  for (var i = 0; !ready() && i < 200; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(ready(), isTrue);
}

// QR validation requires a LAN address. Route the verified invitation back
// to the original test listener without exposing it on a network interface.
(LanReceiver, Invitation) loopbackPeer(Map<String, dynamic> data) {
  final endpoints = data['hosts'] as List<dynamic>;
  final port = (endpoints.first as List<dynamic>).last as int;
  data['hosts'] = [
    ['10.0.0.9', port],
  ];
  final invite = Invitation.parse(jsonEncode(data), DateTime.now());
  final peer = LanReceiver(candidates: (_) => [('127.0.0.1', port)]);
  return (peer, invite);
}

void main() {
  test('a link lost during setup never exposes the stale QR', () async {
    var reads = 0;
    final model = TransferModel(
      addresses: () async => reads++ == 0 ? ['127.0.0.1'] : [],
    );
    addTearDown(model.dispose);
    var displayed = false;
    model.addListener(() {
      if (model.qr != null) displayed = true;
    });
    model.start(const Stream.empty());
    await until(() => model.note == hotspot);
    expect(displayed, isFalse);
    expect(model.pair, isEmpty);
  });

  test('the first QR survives a network event during startup', () async {
    final events = StreamController<void>(sync: true);
    addTearDown(events.close);
    var reads = 0;
    final model = TransferModel(
      addresses: () async {
        // The network reports its initial status during the invitation check.
        if (++reads == 2) events.add(null);
        return ['127.0.0.1'];
      },
    );
    addTearDown(model.dispose);
    final first = Completer<String>();
    model.addListener(() {
      if (model.qr != null && !first.isCompleted) {
        first.complete(readCode(model.qr!));
      }
    });
    model.start(events.stream);
    await until(() => first.isCompleted && reads >= 4 && model.qr != null);
    final (peer, invite) = loopbackPeer(
      jsonDecode(await first.future) as Map<String, dynamic>,
    );
    final session = await peer.pair(invite);
    addTearDown(session.close);
    await until(() => model.paired);
  });

  test('automatic offline retries keep the hotspot message visible', () async {
    final retry = Completer<List<String>>();
    var reads = 0;
    final model = TransferModel(
      addresses: () async => reads++ < 2 ? [] : retry.future,
    );
    addTearDown(model.dispose);
    model.start(const Stream.empty());
    await until(() => model.note == hotspot);
    await model.receive('invalid invitation');
    await until(() => reads > 2);
    expect(model.lastStop?.message, contains('valid transfer QR'));
    expect(model.qr, isNull);
    expect(model.note, hotspot);
    retry.complete(['127.0.0.1']);
    await until(() => model.qr != null);
    expect(model.note, isEmpty);
    expect(model.lastStop, isNull);
  });

  test(
    'home replaces the QR after network loss and recovery without events',
    () async {
      var online = true;
      final model = TransferModel(
        addresses: () async => online ? ['127.0.0.1'] : [],
      );
      addTearDown(model.dispose);
      model.start(const Stream<void>.empty());
      await until(() => model.qr != null);
      await model.receive('invalid invitation');
      await until(() => model.qr != null);
      expect(model.lastStop?.message, contains('valid transfer QR'));
      final before = jsonDecode(readCode(model.qr!)) as Map<String, dynamic>;
      online = false;
      await until(() => model.qr == null && model.note == hotspot);
      expect(model.lastStop, isNull);
      online = true;
      await until(() => model.qr != null);
      expect(model.lastStop, isNull);
      final after = jsonDecode(readCode(model.qr!)) as Map<String, dynamic>;
      expect(model.stage, Stage.home);
      expect(model.note, isEmpty);
      for (final key in ['pin', 'id', 'token']) {
        expect(before[key] == after[key], isFalse);
      }
    },
  );

  test(
    'LAN loss at QR expiry clears the old status without an OS event',
    () async {
      var now = DateTime.now();
      var connected = true;
      final model = TransferModel(
        addresses: () async => connected ? ['127.0.0.1'] : [],
        clock: () => now,
      );
      addTearDown(model.dispose);
      await model.receive('invalid invitation');
      await until(() => model.qr != null);
      expect(model.lastStop, isNotNull);
      connected = false;
      now = now.add(Invitation.lifetime);
      await until(() => model.note == hotspot);
      expect(model.qr, isNull);
      expect(model.lastStop, isNull);
    },
  );

  test('unused QR renews on expiry without a network change', () async {
    var now = DateTime.now();
    final model = TransferModel(
      addresses: () async => ['127.0.0.1'],
      clock: () => now,
    );
    addTearDown(model.dispose);
    model.start(const Stream<void>.empty());
    await until(() => model.qr != null);
    await model.receive('invalid invitation');
    await until(() => model.qr != null);
    final first = model.qr!;
    final before = jsonDecode(readCode(first)) as Map<String, dynamic>;
    expect(model.qrExpiresAt?.millisecondsSinceEpoch, before['exp']);
    expect(model.joiningCode, isNull);

    now = now.add(Invitation.lifetime);
    expect(model.joiningCode, isNull);
    await until(() => model.qr != null && model.qr != first);
    final after = jsonDecode(readCode(model.qr!)) as Map<String, dynamic>;
    expect(model.qrExpiresAt?.millisecondsSinceEpoch, after['exp']);
    expect(model.joiningCode, isNull);
    expect(model.lastStop?.message, contains('valid transfer QR'));
    expect(model.stage, Stage.home);
    expect(after['exp'], now.add(Invitation.lifetime).millisecondsSinceEpoch);
    for (final key in ['pin', 'id', 'token']) {
      expect(before[key] == after[key], isFalse);
    }
  });

  test(
    'home rotates the code on network changes and keeps a paired session',
    () async {
      final events = StreamController<void>();
      final model = TransferModel(addresses: () async => ['127.0.0.1']);
      addTearDown(events.close);
      addTearDown(model.dispose);
      model.start(events.stream);
      await until(() => model.qr != null);
      final first = model.qr!;
      final before = jsonDecode(readCode(first)) as Map<String, dynamic>;
      events.add(null);
      await until(() => model.qr != null && model.qr != first);
      final after = jsonDecode(readCode(model.qr!)) as Map<String, dynamic>;
      for (final key in ['pin', 'id', 'token']) {
        expect(before[key] == after[key], isFalse);
      }
      final (peer, invite) = loopbackPeer(after);
      final paired = Completer<void>();
      final result = expectLater(
        peer.connect(invite, onWaiting: paired.complete),
        throwsA(isA<Cancelled>()),
      );
      await paired.future.timeout(const Duration(seconds: 5));
      events.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(model.stage, Stage.paired);
      expect(model.qr, isNull);
      await peer.cancel();
      await result;
      await until(() => model.qr != null || model.stage == Stage.stopped);
      expect(model.stage, Stage.home);
      expect(model.qr, isNotNull);
      final renewed = jsonDecode(readCode(model.qr!)) as Map<String, dynamic>;
      expect(renewed['id'] == invite.id, isFalse);
      expect(renewed['pin'] == invite.pin, isFalse);
    },
  );
}
