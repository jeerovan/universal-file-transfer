import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:universal_file_transfer/internet.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

final _sdp =
    'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 ${List.filled(32, 'CD').join(':')}\r\n';
const _candidate = 'candidate:1 1 udp 123 192.0.2.2 3456 typ host';
final _gathered = '${_sdp}a=$_candidate\r\na=end-of-candidates\r\n';

class _Channel extends Fake implements RTCDataChannel {
  @override
  dynamic Function(RTCDataChannelMessage)? onMessage;
  @override
  dynamic Function(RTCDataChannelState)? onDataChannelState;
  @override
  RTCDataChannelState? state;
  final sent = <String>[];
  void open() {
    state = RTCDataChannelState.RTCDataChannelOpen;
    onDataChannelState?.call(state!);
  }

  @override
  Future<void> send(RTCDataChannelMessage message) async {
    sent.add(message.text);
    if (sent.length == 1) {
      onMessage?.call(
        RTCDataChannelMessage('{"type":"hello","name":"Other phone"}'),
      );
    }
  }

  @override
  Future<void> close() async {
    state = RTCDataChannelState.RTCDataChannelClosed;
    onDataChannelState?.call(state!);
  }
}

class _Peer extends Fake implements RTCPeerConnection {
  final channel = _Channel();
  String description = _sdp;
  final candidates = <String>[];
  bool disposed = false, remote = false, relay = false;
  @override
  dynamic Function(RTCIceCandidate)? onIceCandidate;
  @override
  dynamic Function(RTCPeerConnectionState)? onConnectionState;
  @override
  Future<RTCDataChannel> createDataChannel(
    String label,
    RTCDataChannelInit init,
  ) async {
    expect(init.ordered && init.negotiated, isTrue);
    return channel;
  }

  @override
  Future<RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async {
    expect(constraints, dataOnly);
    return RTCSessionDescription(description, 'offer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {}
  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    expect(description.sdp, this.description);
    remote = true;
  }

  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {
    candidates.add(candidate.candidate!);
  }

  @override
  Future<List<StatsReport>> getStats([MediaStreamTrack? track]) async => [
    StatsReport('x', 'local-candidate', 0, {
      'candidateType': relay ? 'relay' : 'host',
    }),
  ];
  @override
  Future<void> close() async {}
  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

Future<void> until(bool Function() ready) async {
  for (var i = 0; i < 150 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ready(), isTrue);
}

void main() {
  test('a slow upgrade and delayed invitation can still open a room', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final socket = await WebSocketTransformer.upgrade(request);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      socket.add(
        jsonEncode({'type': 'invite', 'room': 'r' * 22, 'join': 'k' * 32}),
      );
      await socket.drain<void>();
    });
    final service = InternetPairing('ws://127.0.0.1:${server.port}');
    final room = await runZoned(
      () => service.open(null),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            parent.createTimer(
              zone,
              duration.inSeconds >= 5 ? duration ~/ 10 : duration,
              callback,
            ),
      ),
    );
    expect(room.ticket.id, 'r' * 22);
    await room.close();
  });

  for (final scenario in [
    'early close',
    'late ICE',
    'slow progress',
    'idle timeout',
    'absolute timeout',
    'blocked',
    'opened before answer',
    'tampered answer',
    'relay in stats',
    'relay in SDP',
    'signaling lost',
  ]) {
    test('authenticated data-only negotiation with $scenario', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final peer = _Peer()..relay = scenario == 'relay in stats';
      if (scenario == 'early close') peer.description = _gathered;
      final ticket = RoomTicket('r' * 22, 'k' * 32);
      final invite = Invitation.issue(
        [],
        [],
        DateTime.now(),
        session: true,
      ).withRoom(ticket);
      final incoming = <String>[];
      final web = Completer<WebSocket>();
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        web.complete(socket);
        socket.add(
          jsonEncode({
            'type': 'invite',
            'room': ticket.id,
            'join': ticket.join,
          }),
        );
        socket.add('{"type":"paired"}');
        await for (final raw in socket) {
          final msg = jsonDecode(raw as String);
          incoming.add(msg['type'] as String);
          if (msg['type'] != 'offer') continue;
          if (scenario == 'early close') {
            expect(msg['sdp'], _gathered);
          }
          if (scenario == 'opened before answer') {
            peer.channel.open();
            await Future<void>.delayed(const Duration(milliseconds: 50));
            expect(peer.channel.sent, isEmpty);
          }
          final sdp = scenario == 'relay in SDP'
              ? '${_sdp}a=${_candidate.replaceAll("host", "relay")}\r\n'
              : peer.description;
          final sig = signalProof(invite, false, 'answer', sdp);
          socket.add(
            jsonEncode({
              'type': 'answer',
              'sdp': sdp,
              'sig': scenario == 'tampered answer' ? 'wrong' : sig,
            }),
          );
          if (scenario == 'early close') await socket.close(1000);
          if (scenario == 'signaling lost') await socket.close(4401);
        }
      });
      final origin = 'ws://127.0.0.1:${server.port}';
      Future<RTCPeerConnection> create(Map<String, dynamic> config) async {
        expect(config, directConfig);
        return peer;
      }

      final engine = scenario == 'blocked'
          ? InternetPairing(
              origin,
              peerFactory: create,
              deadline: const Duration(milliseconds: 300),
            )
          : InternetPairing(origin, peerFactory: create);
      final room = await engine.open(null);
      final socket = await web.future;
      await room.waitForJoin();
      // Keep real loopback I/O. Scale the production negotiation timers by
      // 1/20 so the slow cases do not add minutes to each test run.
      final timed = scenario == 'slow progress' || scenario.endsWith('timeout');
      Duration? fired;
      final pairing = runZoned(
        () => room.connect(invite, 'Local'),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            if (!timed || duration.inSeconds < 30) {
              return parent.createTimer(zone, duration, callback);
            }
            return parent.createTimer(zone, duration ~/ 20, () {
              fired = duration;
              callback();
            });
          },
        ),
      );
      if (timed) {
        final expired = scenario.endsWith('timeout')
            ? expectLater(pairing, throwsA(isA<DirectConnectionFailed>()))
            : null;
        await until(() => peer.remote);
        if (scenario != 'idle timeout') {
          await Future<void>.delayed(const Duration(milliseconds: 1400));
          socket.add(
            jsonEncode({
              'type': 'ice',
              'candidate': _candidate,
              'sig': signalProof(invite, false, 'ice', _candidate),
            }),
          );
          await until(() => peer.candidates.isNotEmpty);
          await Future<void>.delayed(const Duration(milliseconds: 1400));
        }
        if (scenario == 'absolute timeout') {
          peer.onIceCandidate!(RTCIceCandidate(_candidate, '0', 0));
        }
        if (expired != null) {
          await expired.timeout(const Duration(milliseconds: 2400));
          expect(
            fired,
            Duration(seconds: scenario == 'absolute timeout' ? 90 : 40),
          );
          expect(peer.disposed, isTrue);
          return;
        }
      }
      if (scenario == 'tampered answer' ||
          scenario == 'relay in SDP' ||
          scenario == 'signaling lost') {
        await expectLater(
          pairing,
          throwsA(
            scenario == 'tampered answer'
                ? isA<IdentityMismatch>()
                : scenario == 'signaling lost'
                ? isA<SignalingUnavailable>()
                : isA<Rejected>(),
          ),
        );
        expect(peer.disposed, isTrue);
        expect(peer.channel.sent, isEmpty);
        return;
      }
      if (scenario == 'blocked') {
        await expectLater(pairing, throwsA(isA<DirectConnectionFailed>()));
        expect(describe(DirectConnectionFailed()), contains('hotspot'));
        expect(describe(DirectConnectionFailed()), contains('scan again'));
        expect(peer.disposed, isTrue);
        expect(peer.channel.sent, isEmpty);
        return;
      }
      await until(() => peer.remote);
      if (scenario == 'late ICE') {
        await Future<void>.delayed(const Duration(milliseconds: 4250));
        socket.add(
          jsonEncode({
            'type': 'ice',
            'candidate': _candidate,
            'sig': signalProof(invite, false, 'ice', _candidate),
          }),
        );
        await until(() => peer.candidates.length == 1);
        expect(peer.candidates, [_candidate]);
      } else if (scenario == 'early close') {
        await until(() => socket.readyState == WebSocket.closed);
      }
      if (scenario != 'opened before answer') peer.channel.open();
      if (peer.relay) {
        await expectLater(pairing, throwsA(isA<Rejected>()));
        expect(peer.disposed, isTrue);
        expect(peer.channel.sent, isEmpty);
        return;
      }
      final session = await pairing;
      expect(session.peerName, 'Other phone');
      await until(() => socket.readyState == WebSocket.closed);
      expect(
        incoming,
        scenario == 'early close' ? ['offer'] : ['offer', 'ready'],
      );
      expect(session.webRtc, isTrue);
      final dir = await Directory.systemTemp.createTemp('rtc-check-');
      addTearDown(() => dir.delete(recursive: true));
      await session.offer([
        await File.fromUri(dir.uri.resolve('test.txt')).writeAsString('a'),
      ]);
      expect(peer.channel.sent.length, greaterThan(1));
      expect(incoming, isNot(contains('file')));
      await session.close();
      expect(peer.disposed, isTrue);
    });
  }
}
