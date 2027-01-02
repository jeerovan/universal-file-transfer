import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';
import 'package:universal_file_transfer/internet.dart';

final ticket = RoomTicket('r' * 22, 't' * 32);

class _Room implements PairingRoom {
  @override
  late final RoomTicket ticket = RoomTicket(
    'r' * 22,
    't' * 32,
    hostCode: JoinCode.generate(),
  );
  final join = Completer<void>();
  final result = Completer<FileSession>();
  bool closed = false, connecting = false;
  @override
  Future<void> waitForJoin() => join.future;
  @override
  Future<FileSession> connect(Invitation invite, String? name) {
    connecting = true;
    return result.future;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

Future<void> until(bool Function() check) async {
  for (var i = 0; i < 220 && !check(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  expect(check(), isTrue);
}

void main() {
  test('the app defaults to the production Worker and supports explicit LAN-only builds', () {
    const disabled =
        bool.hasEnvironment('UFT_SIGNALING') &&
        String.fromEnvironment('UFT_SIGNALING') == '';
    expect(signalingOrigin, disabled ? '' : 'wss://globalsend.jeero.one');
  });

  test('limited and expired joins stay distinct, advertising retries with LAN intact', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var status = 404;
    server.listen((request) {
      request.response.statusCode = status;
      unawaited(request.response.close());
    });
    final service = InternetPairing('ws://127.0.0.1:${server.port}');
    await expectLater(service.open(ticket), throwsA(isA<Expired>()));
    status = 429;
    await expectLater(
      service.open(ticket),
      throwsA(isA<SignalingUnavailable>()),
    );

    var tries = 0;
    final room = _Room();
    final model = TransferModel(
      addresses: () async => ['127.0.0.1'],
      openRoom: (ticket) async {
        if (++tries == 1) return service.open(ticket);
        return room;
      },
    );
    addTearDown(model.dispose);
    model.start(const Stream.empty());
    await until(() => model.qr != null && tries == 1);
    final local = model.qr!;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(model.qr, same(local));
    expect(model.joiningCode, isNull);
    expect(model.internetReady, isFalse);
    await Future<void>.delayed(const Duration(seconds: 14));
    await until(() => model.internetReady);
    expect(tries, 2);
    expect(model.qr, isNot(same(local)));
  });

  test('replacing an internet invitation rotates both QR and words', () async {
    final model = TransferModel(
      addresses: () async => [],
      openRoom: (_) async => _Room(),
    );
    addTearDown(model.dispose);
    await model.refresh();
    await until(() => model.joiningCode != null);
    final first = model.joiningCode!;
    final qr = model.qr!;
    await model.refresh();
    await until(() => model.joiningCode != null);
    expect(model.joiningCode == first, isFalse);
    expect(model.qr == qr, isFalse);
  });

  test('advertise without LAN only while signaling is live', () async {
    final room = _Room();
    final model = TransferModel(
      addresses: () async => [],
      openRoom: (_) async => room,
    );
    addTearDown(model.dispose);
    await model.refresh();
    await until(() => model.internetOnly);
    final image = model.qr!;
    final code = readCode(image);
    final invite = Invitation.parse(code, DateTime.now());
    expect(invite.endpoints, isEmpty);
    expect(invite.room?.id == room.ticket.id, isTrue);
    expect(model.joiningCode == room.ticket.hostCode?.display, isTrue);
    expect(
      () => Invitation.parse(code, invite.expires),
      throwsA(isA<Expired>()),
    );
    room.join.completeError(SignalingUnavailable());
    await until(() => room.closed && model.qr == null);
    expect(model.joiningCode, isNull);
    expect(model.note, hotspot);
  });

  test('a pending network refresh never exposes stale room words', () async {
    final events = StreamController<void>(sync: true);
    addTearDown(events.close);
    final initial = _Room();
    final next = _Room();
    final model = TransferModel(
      addresses: () async => [],
      openRoom: (_) async {
        if (initial.closed) return next;
        events.add(null);
        return initial;
      },
    );
    addTearDown(model.dispose);
    var exposed = false;
    model.addListener(() {
      if (!initial.closed && model.qr != null) exposed = true;
    });
    model.start(events.stream);
    await until(() => initial.closed && model.internetOnly);
    expect(exposed, isFalse);
    expect(model.joiningCode == next.ticket.hostCode?.display, isTrue);
  });

  test('the local QR remains usable when signaling is slow or drops', () async {
    final pending = Completer<PairingRoom>();
    final room = _Room();
    final m = TransferModel(
      addresses: () async => ['127.0.0.1'],
      openRoom: (_) => pending.future,
    );
    addTearDown(m.dispose);
    await m.receive('invalid invitation');
    await until(() => m.qr != null);
    final first = m.qr!;
    expect(m.joiningCode, isNull);
    expect(m.internetReady, isFalse);
    pending.complete(room);
    await until(() => m.internetReady);
    expect(m.qr, isNot(same(first)));
    final onlineWords = m.joiningCode!;
    expect(onlineWords == room.ticket.hostCode?.display, isTrue);
    expect(m.lastStop?.message, contains('valid transfer QR'));
    final active = m.qr!;
    room.join.completeError(SignalingUnavailable());
    await until(() => !m.internetReady);
    expect(m.qr, same(first));
    expect(m.qr, isNot(same(active)));
    expect(m.joiningCode, isNull);
    expect(m.lastStop, isNull);
  });

  test('a cancelled scanner discards a late authenticated session', () async {
    final room = _Room();
    final model = TransferModel(
      addresses: () async => [],
      openRoom: (join) async => join == null ? _Room() : room,
    );
    addTearDown(model.dispose);
    final invite = Invitation.issue(
      [],
      [],
      DateTime.now(),
      session: true,
    ).withRoom(ticket);
    final connecting = model.receive(invite.encode());
    await until(() => room.connecting);
    await model.stop();
    expect(room.closed, isTrue);
    var disconnected = false;
    room.result.complete(
      FileSession.dataChannel(
        initiator: false,
        messages: const Stream.empty(),
        send: (_) async {},
        disconnect: () async {
          disconnected = true;
        },
      ),
    );
    await connecting;
    await until(() => model.internetReady && disconnected);
    expect(model.stage, Stage.home);
    expect(model.paired, isFalse);
    expect(model.items, isEmpty);
  });

  test('two data sessions stay paired across approved transfers in both directions', () async {
    final dir = await Directory.systemTemp.createTemp('uft-pair-');
    final streams = List.generate(2, (_) => StreamController<Object>());
    final binaryBytes = [0, 0];
    final models = List.generate(2, (_) => TransferModel());
    addTearDown(() async {
      for (final m in models) {
        m.dispose();
      }
      for (final s in streams) {
        await s.close();
      }
      await dir.delete(recursive: true);
    });
    for (var i = 0; i < 2; i++) {
      await models[i].attachChannel(
        FileSession.dataChannel(
          initiator: i == 0,
          messages: streams[i].stream,
          send: (msg) async {
            if (msg is List<int>) binaryBytes[i] += msg.length;
            streams[1 - i].add(msg);
          },
          disconnect: () async {},
        ),
        'fixture',
      );
    }
    final data = List.generate(200123, (i) => i % 251);
    final chosen = await File(p.join(dir.path, 'chosen.bin'))
        .writeAsBytes(data);
    final skip = await File(p.join(dir.path, 'other.txt'))
        .writeAsString('ignore');
    for (var i = 0; i < 2; i++) {
      final sender = models[i], receiver = models[1 - i];
      await sender.selectFiles([chosen, skip]);
      await sender.send();
      await until(() => receiver.stage == Stage.review);
      expect(binaryBytes[i], 0);
      expect(receiver.savedFiles, isEmpty);
      receiver.choose(receiver.items.last, false);
      await receiver.accept(await dir.createTemp('peer-'));
      await until(
        () =>
            sender.stage == Stage.complete && receiver.stage == Stage.complete,
      );
      expect(
        await receiver.savedFiles.single.readAsBytes(),
        orderedEquals(data),
      );
      expect(receiver.items.last.saved, isNull);
      expect(binaryBytes[i], inExclusiveRange(0, data.length ~/ 10));
      expect(sender.bytes, data.length);
      expect(receiver.bytes, data.length);
      sender.reset();
      receiver.reset();
      expect(sender.webRtc && receiver.webRtc, isTrue);
    }
  });

  test(
    'Cloudflare STUN only and no relayed candidates or server URLs in QR',
    () {
      expect(directConfig['iceServers'], [
        {'urls': 'stun:stun.cloudflare.com:3478'},
      ]);
      for (final type in [
        'host',
        'srflx',
        'prflx',
        'relay',
        'RELAY',
        'invalid',
      ]) {
        expect(
          directCandidate('candidate:1 1 udp 12 192.0.2.1 1234 typ $type'),
          ['host', 'srflx', 'prflx'].contains(type),
        );
      }
      expect(() => InternetPairing('ws://remote.invalid'), throwsArgumentError);
      expect(
        () => InternetPairing('wss://remote.invalid/path'),
        throwsArgumentError,
      );
    },
  );

  test('internet-only and dual invitations preserve expiry and reject malformed routes', () {
    final now = DateTime.now();
    for (final hosts in [
      <Endpoint>[],
      [('192.168.0.1', 5288)],
    ]) {
      final local = Invitation.issue(
        hosts,
        hosts.isEmpty ? [] : List.filled(32, 3),
        now,
        session: true,
      );
      final qr = local.withRoom(ticket);
      final encoded = readCode(renderCode(qr.encode()));
      final parsed = Invitation.parse(encoded, now);
      expect(parsed.endpoints, hosts);
      expect(parsed.room?.id == ticket.id, true);
      expect(parsed.room?.join == ticket.join, true);
      expect(parsed.secret == local.secret, true);
      expect(
        () => Invitation.parse(encoded, qr.expires),
        throwsA(isA<Expired>()),
      );
      final bad = jsonDecode(encoded) as Map;
      bad['rtc'] = ['https://invalid.example', ticket.join];
      expect(
        () => Invitation.parse(jsonEncode(bad), now),
        throwsFormatException,
      );
      if (hosts.isEmpty) {
        expect(
          () => Invitation.parse(local.encode(), now),
          throwsFormatException,
        );
      }
    }
  });
}
