import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/invitation.dart';

void main() {
  test('a second LAN cannot replace a fresh route during selection', () {
    final wifi = WifiPeer(('192.168.20.3', 5000), 'pin', 'linux');
    final wired = WifiPeer(('10.4.1.8', 6000), 'pin', 'linux');
    final discovery = WifiDiscovery(readLinks: () async => []);
    discovery.observe(wifi, Duration.zero);
    discovery.observe(wired, const Duration(seconds: 1));
    expect(discovery.peers.single, same(wifi));
    discovery.observe(wired, const Duration(seconds: 6));
    expect(discovery.peers.single, same(wired));
  });

  test('no local link opens no discovery sockets or multicast lock', () {
    fakeAsync((clock) {
      var checks = 0;
      var locks = 0;
      final service = WifiDiscovery(
        readLinks: () async {
          checks++;
          return [];
        },
        setListening: (_) async => locks++,
      );
      service.start(
        Invitation.issue(
          [('192.168.3.7', 4567)],
          List.filled(32, 3),
          DateTime.now(),
          session: true,
        ),
      );
      clock.elapse(const Duration(seconds: 7));
      expect(service.state, DiscoveryState.offline);
      expect(checks, 3);
      expect(locks, 0);
      expect(service.peers, isEmpty);
      service.stop();
      clock.elapse(const Duration(seconds: 5));
      expect(checks, 3);
    });
  });

  test(
    'nearby connects from a different address than the peer',
    () async {
      String? source;
      final host = await LanSender.listen(
        addresses: () async => ['127.0.0.2'],
        onSession: (_) {},
        onNearby: (_, remote, _, _, _) async {
          source = remote;
          return true;
        },
      );
      addTearDown(host.cancel);
      final session = await LanReceiver().pairNearby(
        host.invite.endpoints.first,
        host.invite.pin,
        '127.0.0.1',
        onCode: (_) {},
      );
      addTearDown(session.close);
      expect(source, '127.0.0.1');
    },
    skip: Platform.isMacOS,
  ); // Additional loopback addresses need aliases on macOS.

  test('discovery only accepts local, compatible Wi-Fi announcements', () {
    final link = WifiLink.parse('192.168.20.7/24')!;
    expect(WifiLink.parse(null), isNull);
    expect(WifiLink.parse('8.8.8.8/24'), isNull);
    expect(WifiLink.parse('10.2.3.4/0'), isNull);
    final invite = Invitation.issue(
      [('192.168.20.5', 5555)],
      List.filled(32, 18),
      DateTime.now(),
      session: true,
    );
    final packet = WifiPeer(
      ('192.168.20.5', 5555),
      invite.pin,
      'android',
    ).encode();
    final text = utf8.decode(packet);
    for (final secret in [
      invite.id,
      invite.secret,
      '192.168.',
      'token',
      'hosts',
    ]) {
      expect(text.contains(secret), isFalse);
    }
    final peer = WifiPeer.decode(packet, '192.168.20.5', link);
    expect(peer?.platform, 'android');
    expect(peer?.endpoint, ('192.168.20.5', 5555));
    expect(WifiPeer.decode(packet, '192.168.30.1', link), isNull);
    expect(WifiPeer.decode(packet, '192.168.20.255', link), isNull);
    expect(WifiPeer.decode([0xff], '192.168.20.6', link), isNull);
    expect(
      WifiPeer.decode(
        utf8.encode(text.replaceFirst('5555', '22')),
        '192.168.20.6',
        link,
      ),
      isNull,
    );
  });

  test('declining or refusing discovery leaves the QR usable', () async {
    final ready = Completer<FileSession>();
    final host = await LanSender.listen(
      addresses: () async => ['127.0.0.1'],
      onSession: ready.complete,
      onNearby: (_, _, _, _, _) async => false,
    );
    addTearDown(host.cancel);
    await expectLater(
      LanReceiver().pairNearby(
        host.invite.endpoints.first,
        host.invite.pin,
        '127.0.0.1',
        onCode: (_) {},
      ),
      throwsA(isA<Rejected>()),
    );
    expect(host.claimed, isFalse);
    final qr = await LanReceiver().pair(host.invite);
    addTearDown(qr.close);
    await ready.future.timeout(const Duration(seconds: 3));
  });
  test('nearby pairing needs matching codes and explicit approval', () async {
    final paired = Completer<FileSession>();
    final request = Completer<String>();
    final approval = Completer<bool>();
    final host = await LanSender.listen(
      addresses: () async => ['127.0.0.1'],
      onSession: paired.complete,
      onNearby: (local, remote, platform, code, name) {
        expect(local, '127.0.0.1');
        expect(remote, local);
        expect(name, 'मेरा फोन');
        request.complete(code);
        return approval.future;
      },
    );
    addTearDown(host.cancel);
    String? shown;
    final connecting = LanReceiver().pairNearby(
      host.invite.endpoints.first,
      host.invite.pin,
      '127.0.0.1',
      deviceName: 'मेरा फोन',
      peerName: 'Debian Desk',
      onCode: (code) => shown = code,
    );
    final code = await request.future.timeout(const Duration(seconds: 5));
    expect(code.isNotEmpty && code == shown, isTrue);
    expect(paired.isCompleted, isFalse);
    expect(host.claimed, isFalse);
    approval.complete(true);
    final sender = await connecting;
    addTearDown(sender.close);
    final receiver = await paired.future.timeout(const Duration(seconds: 5));
    expect(receiver.peerName, 'मेरा फोन');
    expect(sender.peerName, 'Debian Desk');
    final dir = await Directory.systemTemp.createTemp('uft-nearby-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File(p.join(dir.path, 'fixture.txt'))
        .writeAsString('test');
    final offered = Completer<void>();
    final saved = Completer<File>();
    receiver.onOffer = (_) => offered.complete();
    receiver.onSaved = (_, f) => saved.complete(f);
    await sender.offer([file]);
    await offered.future.timeout(const Duration(seconds: 5));
    expect(receiver.bytes, 0);
    await receiver.accept(dir, {receiver.files.single.id});
    expect(await (await saved.future).readAsString(), 'test');
  }, timeout: const Timeout(Duration(seconds: 20)));
}
