import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/internet.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

// Allow the model to publish an online invitation without a live service.
// The test must stay on HTTPS, so taking the internet route is a failure.
class _WaitingRoom implements PairingRoom {
  final code = JoinCode.generate();
  final _closed = Completer<void>();
  @override
  late final ticket = RoomTicket(code.ticket.id, token(24), hostCode: code);
  @override
  Future<void> waitForJoin() => _closed.future;
  @override
  Future<FileSession> connect(Invitation invite, String? name) =>
      throw StateError('Expected local pairing');
  @override
  Future<void> close() async {
    if (!_closed.isCompleted) _closed.complete();
  }
}

// Observe the handoff to signaling without establishing a WebRTC connection.
class _JoiningRoom extends _WaitingRoom {
  Invitation? received;

  @override
  Future<FileSession> connect(Invitation invite, String? name) async {
    received = invite;
    throw Unreachable();
  }
}

// Simulate only the Wi-Fi datagram exchange. The listener, certificate pin,
// application model, HTTPS and session are the production implementations.
class _Link extends WifiDiscovery {
  _Link() : super(readLinks: () async => []);
  _Link? other;
  Invitation? active;
  @override
  void start(Invitation invite) {
    active = invite;
    state = DiscoveryState.listening;
  }

  @override
  List<WifiPeer> get peers {
    final remote = other?.active;
    if (remote == null) return const [];
    return [
      WifiPeer(
        remote.endpoints.first,
        remote.pin,
        'windows',
        codeTag: other!.codeTag,
      ),
    ];
  }

  @override
  Future<String?> check(WifiPeer peer) async => '127.0.0.1';
  @override
  void stop() {
    active = null;
    super.stop();
  }
}

class _Disconnected extends _Link {
  @override
  Future<String?> check(WifiPeer peer) async =>
      throw PlatformException(code: 'adapter_removed');
}

void main() {
  test('six words reach the remote room without nearby discovery', () async {
    final remote = JoinCode.generate();
    final room = _JoiningRoom();
    RoomTicket? requested;
    final guest = TransferModel(
      addresses: () async => ['127.0.0.1'],
      openRoom: (ticket) async {
        if (ticket == null) return _WaitingRoom();
        requested = ticket;
        return room;
      },
    );
    addTearDown(guest.dispose);
    guest.start(const Stream.empty());
    for (var i = 0; i < 200 && guest.joiningCode == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(guest.joiningCode, isNotNull);
    expect(guest.qr, isNotNull);
    expect(await guest.joinByCode(remote.display), isNull);
    expect(requested?.id == remote.ticket.id, isTrue);
    expect(requested?.join == remote.ticket.join, isTrue);
    expect(room.received?.room?.id == remote.ticket.id, isTrue);
    expect(room.received?.endpoints, isEmpty);
  });

  test(
    'Join reports a removed adapter when no internet route exists',
    () async {
      final code = JoinCode.generate();
      final host = _Link()
        ..start(
          Invitation.issue(
            [('192.168.2.4', 6000)],
            List.filled(32, 18),
            DateTime.now(),
            session: true,
          ),
        );
      host.codeTag = code.tag(host.active!.pin);
      final model = TransferModel(discovery: _Disconnected()..other = host);
      addTearDown(model.dispose);
      expect(
        await model.joinByCode(code.display),
        contains('No matching device'),
      );
      expect(model.stage, Stage.home);
    },
  );

  test(
    'six-word shortcut prefers pinned HTTPS and consumes the online invitation',
    () async {
      final link = _Link();
      final guestLink = _Link()..other = link;
      Future<List<String>> addresses() async => ['127.0.0.1'];
      final host = TransferModel(
        discovery: link,
        addresses: addresses,
        openRoom: (_) async => _WaitingRoom(),
      );
      final guest = TransferModel(discovery: guestLink, addresses: addresses);
      addTearDown(host.dispose);
      addTearDown(guest.dispose);
      host.start(const Stream.empty());
      guest.start(const Stream.empty());
      for (
        var i = 0;
        i < 200 && (host.joiningCode == null || guest.qr == null);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final words = host.joiningCode!;
      final packet = utf8.decode(guestLink.peers.single.encode());
      expect(
        packet.contains(words) || packet.contains(link.active!.secret),
        isFalse,
      );
      final shortened = words
          .split(' ')
          .map((w) => w.length > 4 ? w.substring(0, 4) : w)
          .join(' ');
      final attempt = guest.joinByCode(shortened);
      await guest.joinByCode(shortened);
      await attempt;
      for (var i = 0; i < 80 && !host.paired; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(host.paired && guest.paired, isTrue);
      expect(host.webRtc || guest.webRtc, isFalse);
      expect(host.joiningCode, isNull);
      expect(guest.joiningCode, isNull);
      await guest.stop();
      for (
        var i = 0;
        i < 200 && (host.joiningCode == null || guest.qr == null);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(host.joiningCode != null && host.joiningCode != words, isTrue);
      expect(await guest.joinByCode(words), isNotNull);
      expect(host.paired || guest.paired, isFalse);
    },
  );

  test(
    'rotated words cannot be redeemed against an unchanged LAN listener',
    () async {
      final host = await LanSender.listen(
        addresses: () async => ['127.0.0.1'],
        onSession: (_) {},
      );
      addTearDown(host.cancel);
      final old = JoinCode.generate();
      host.joiningCode = old;
      final stale = old.invitation(
        host.invite.expires,
        endpoint: host.invite.endpoints.first,
        pin: host.invite.pin,
        internet: false,
      );
      host.joiningCode = JoinCode.generate();
      final receiver = LanReceiver();
      addTearDown(receiver.cancel);
      await expectLater(receiver.pair(stale), throwsA(isA<Rejected>()));
      expect(host.claimed, isFalse);
    },
  );

  test(
    'six words, unique prefixes and mixed case all resolve the same invitation',
    () {
      const entered = 'apple river planet garden ocean sun';
      final code = JoinCode.parse('  appl-RIVE plan gard ocea sun\n')!;
      expect(code.display, entered);
      expect(
        JoinCode.parse('apple rive planet gard ocean sun')?.display,
        entered,
      );
      for (final invalid in [
        '',
        '0123456789012345',
        '$entered!',
        '$entered air',
        'apple rive planet gard ocean',
        'app rive planet gard ocean sun',
        'apples rive plan gard ocea sun',
      ]) {
        expect(JoinCode.parse(invalid), isNull);
      }
      final created = JoinCode.generate();
      expect(created.display, matches(RegExp(r'^[a-z]{3,8}( [a-z]{3,8}){5}$')));
      expect(
        JoinCode.parse(created.display)?.ticket.id == created.ticket.id,
        isTrue,
      );
      expect(JoinCode.generate().display == created.display, isFalse);
    },
  );

  test('manual peers agree on the signaling proof without exposing the typed secret', () {
    final code = JoinCode.generate();
    final other = JoinCode.parse(code.display)!;
    final end = DateTime.now().add(Invitation.lifetime);
    final host = code.invitation(end);
    final guest = other.invitation(end);
    expect(
      host.room!.id == guest.room!.id && host.room!.join == guest.room!.join,
      isTrue,
    );
    expect(
      signalProof(host, true, 'offer', 'fixture') ==
          signalProof(guest, true, 'offer', 'fixture'),
      isTrue,
    );
    expect(host.encode().contains(code.display), isFalse);
    expect(host.room!.join == host.secret, isFalse);
    expect(code.tag('pin1') == other.tag('pin2'), isFalse);
  });

  test('malformed and own code leave the live invitation alone', () async {
    final m = TransferModel(
      addresses: () async => ['127.0.0.1'],
      openRoom: (_) async => _WaitingRoom(),
    );
    addTearDown(m.dispose);
    m.start(const Stream.empty());
    for (var i = 0; i < 200 && m.joiningCode == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    final image = m.qr!;
    expect(await m.joinByCode('short'), isNotNull);
    expect(await m.joinByCode(m.joiningCode!.toLowerCase()), isNotNull);
    expect(m.qr, same(image));
    expect(m.stage, Stage.home);
  });
}
