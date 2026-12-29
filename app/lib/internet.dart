import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'device_name.dart';
import 'invitation.dart';
import 'lan.dart';
import 'session_channel.dart';

const signalingOrigin = String.fromEnvironment(
  'UFT_SIGNALING',
  defaultValue: 'wss://globalsend.jeero.one',
);

class SignalingUnavailable implements Exception {}

class DirectConnectionFailed implements Exception {}

// The plugin's default offer requests inbound audio and video tracks.
const dataOnly = <String, dynamic>{
  'mandatory': {'OfferToReceiveAudio': false, 'OfferToReceiveVideo': false},
  'optional': <dynamic>[],
};

const directConfig = {
  'iceServers': [
    {'urls': 'stun:stun.cloudflare.com:3478'},
  ],
  'sdpSemantics': 'unified-plan',
  'bundlePolicy': 'max-bundle',
};

/// Only data-channel ICE candidates are acceptable in either direction.
bool directCandidate(String value) =>
    value.length <= 1024 &&
    !value.contains(RegExp(r'[\r\n]|\btyp\s+relay\b', caseSensitive: false)) &&
    RegExp(
      r'^candidate:\S+ 1 (udp|tcp) \d+ \S+ \d+ typ (host|srflx|prflx)( .+)?$',
      caseSensitive: false,
    ).hasMatch(value);

void validateSdp(String sdp) {
  final lines = const LineSplitter().convert(sdp);
  final media = lines.where((s) => s.startsWith('m='));
  if (sdp.length > 15000 ||
      !sdp.startsWith('v=0\r\n') ||
      media.length != 1 ||
      !RegExp(r'^m=application \d+ UDP/DTLS/SCTP webrtc-datachannel$')
          .hasMatch(media.single) ||
      !lines.any(
        RegExp(
          r'^a=fingerprint:sha-256 (?:[\da-f]{2}:){31}[\da-f]{2}$',
          caseSensitive: false,
        ).hasMatch,
      ) ||
      RegExp(r'\btyp\s+relay\b', caseSensitive: false).hasMatch(sdp) ||
      lines
          .where((l) => l.startsWith('a=candidate:'))
          .any((l) => !directCandidate(l.substring(2)))) {
    throw Rejected();
  }
}

/// The Worker gets the room capability only. The independent QR secret
/// authenticates both DTLS fingerprints and all subsequent ICE candidates.
String signalProof(Invitation invite, bool host, String type, String data) {
  final input = jsonEncode([
    'uft/rtc/2',
    invite.room!.id,
    invite.id,
    host,
    type,
    data,
  ]);
  return base64UrlEncode(
    Hmac(
      sha256,
      base64Url.decode(invite.secret),
    ).convert(utf8.encode(input)).bytes,
  );
}

bool _same(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

abstract interface class PairingRoom {
  RoomTicket get ticket;
  Future<void> waitForJoin();
  Future<FileSession> connect(Invitation invite, String? name);
  Future<void> close();
}

typedef OpenRoom = Future<PairingRoom> Function(RoomTicket? join);
typedef CreatePeer = Future<RTCPeerConnection> Function(
  Map<String, dynamic> config,
);

/// A build selects a trusted service. Scanning can never supply a server URL.
class InternetPairing {
  InternetPairing(
    String endpoint, {
    this.peerFactory = createPeerConnection,
    this.deadline = const Duration(seconds: 90),
  }) : _base = Uri.parse(endpoint) {
    if ((_base.scheme != 'wss' &&
            !(_base.scheme == 'ws' && _base.host == '127.0.0.1')) ||
        _base.host.isEmpty ||
        _base.userInfo.isNotEmpty ||
        _base.hasQuery ||
        _base.hasFragment ||
        (_base.path.isNotEmpty && _base.path != '/')) {
      throw ArgumentError('Expected a secure signaling origin');
    }
  }
  final Uri _base;
  final CreatePeer peerFactory;
  final Duration deadline;

  Future<PairingRoom> open(RoomTicket? join) async {
    final code = join == null ? JoinCode.generate() : null;
    final registration = code?.ticket;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    WebSocket? socket;
    try {
      socket = await WebSocket.connect(
        _base.resolve(join == null ? '/v2/create' : '/v2/join').toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff,
        headers: registration != null
            ? {'X-UFT-Code': '${registration.id}.${registration.join}'}
            : {
                'X-UFT-Room': join!.id,
                HttpHeaders.authorizationHeader: 'Bearer ${join.join}',
              },
      ).timeout(const Duration(seconds: 15));
      socket.pingInterval = const Duration(seconds: 25);
      final signals = StreamIterator<dynamic>(socket);
      if (!await signals.moveNext().timeout(const Duration(seconds: 10))) {
        throw SignalingUnavailable();
      }
      final first = _parse(signals.current);
      final RoomTicket ticket;
      if ((join, first) case (
        null,
        {'type': 'invite', 'room': String id, 'join': String key},
      )) {
        if (first['code'] == true && id != registration!.id) throw Rejected();
        ticket = RoomTicket(
          id,
          key,
          hostCode: first['code'] == true ? code : null,
        );
      } else if (join != null && first['type'] == 'joined') {
        ticket = join;
      } else {
        throw Rejected();
      }
      return _Room(this, client, socket, signals, ticket, join == null);
    } catch (e) {
      client.close(force: true);
      unawaited(socket?.close());
      if (join != null && e is WebSocketException && e.httpStatusCode == 404) {
        throw Expired();
      }
      throw SignalingUnavailable();
    }
  }
}

Map<String, dynamic> _parse(dynamic data) {
  if (data is! String || data.length > 16384) throw Rejected();
  final value = jsonDecode(data);
  if (value is! Map<String, dynamic>) throw Rejected();
  return value;
}

class _Room implements PairingRoom {
  _Room(
    this.service,
    this.client,
    this.socket,
    this.signals,
    this.ticket,
    this.host,
  );
  final InternetPairing service;
  final HttpClient client;
  final WebSocket socket;
  final StreamIterator<dynamic> signals;
  @override
  final RoomTicket ticket;
  final bool host;
  bool _byCode = false;
  final _result = Completer<FileSession>();
  Timer? _idle;
  bool _sentCandidate = false, _receivedCandidate = false;
  RTCPeerConnection? _pc;
  bool _closed = false, _started = false, _remoteSet = false;
  bool _descriptionSent = false;
  final _pending = <String>[];

  // Match the Worker's milestones. Repeated ICE, pings and unrelated
  // activity never postpone the idle deadline or the overall timeout.
  void _progress() {
    if (_closed || _result.isCompleted) return;
    _idle?.cancel();
    _idle = Timer(
      const Duration(seconds: 40),
      () => _fail(DirectConnectionFailed()),
    );
  }

  @override
  Future<void> waitForJoin() async {
    if (!host || !await signals.moveNext().timeout(Invitation.lifetime)) {
      throw SignalingUnavailable();
    }
    final message = _parse(signals.current);
    if (message['type'] != 'paired') throw SignalingUnavailable();
    _byCode = message['code'] == true;
    if (_byCode && ticket.hostCode == null) throw Rejected();
  }

  @override
  Future<FileSession> connect(Invitation invite, String? name) async {
    if (_closed || _started || ticket.id != invite.room?.id) throw Rejected();
    _started = true;
    _progress();
    final proof = _byCode
        ? ticket.hostCode!.invitation(invite.expires)
        : invite;
    unawaited(_negotiate(proof, name).catchError(_fail));
    try {
      final session = await _result.future.timeout(service.deadline);
      // Both peers have authenticated the direct path. Only the peer
      // connection belongs to the active transfer from here on.
      _pc = null;
      if (socket.readyState == WebSocket.open) socket.add('{"type":"ready"}');
      return session;
    } on TimeoutException {
      throw DirectConnectionFailed();
    } finally {
      await close();
    }
  }

  void _fail(Object error, [StackTrace? trace]) {
    if (!_result.isCompleted && !_closed) {
      _result.completeError(switch (error) {
        IdentityMismatch() ||
        Rejected() ||
        SignalingUnavailable() ||
        Cancelled() => error,
        _ => DirectConnectionFailed(),
      }, trace ?? StackTrace.current);
    }
  }

  void _send(Invitation invite, String type, String data) {
    if (_closed || socket.readyState != WebSocket.open) return;
    socket.add(
      jsonEncode({
        'type': type,
        (type == 'ice' ? 'candidate' : 'sdp'): data,
        'sig': signalProof(invite, host, type, data),
      }),
    );
    if (type != 'ice' || !_sentCandidate) _progress();
    if (type == 'ice') _sentCandidate = true;
  }

  Future<void> _description(
    Invitation invite,
    RTCPeerConnection pc,
    RTCSessionDescription desc,
  ) async {
    validateSdp(desc.sdp!);
    await pc.setLocalDescription(desc);
    _send(invite, desc.type!, desc.sdp!);
    _descriptionSent = true;
    for (final value in _pending) {
      _send(invite, 'ice', value);
    }
    _pending.clear();
  }

  Future<void> _negotiate(Invitation invite, String? name) async {
    final pc = await service.peerFactory(directConfig);
    if (_closed) return _disposePeer(pc);
    _pc = pc;
    pc.onIceCandidate = (ice) {
      final value = ice.candidate;
      if (_closed || value == null || value.isEmpty) return;
      if (!directCandidate(value)) return _fail(Rejected());
      if (_descriptionSent) {
        _send(invite, 'ice', value);
      } else {
        _pending.add(value);
      }
    };
    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _fail(DirectConnectionFailed());
      }
    };
    final channel = await pc.createDataChannel(
      'files',
      RTCDataChannelInit()
        ..negotiated = true
        ..id = 0
        ..ordered = true
        ..binaryType = 'binary',
    );
    if (_closed) return;
    final checkChannel = _authenticateChannel(pc, channel, name);
    if (host) await _description(invite, pc, await pc.createOffer(dataOnly));
    while (!_closed && await signals.moveNext()) {
      final msg = _parse(signals.current);
      final type = msg['type'];
      final value = msg[type == 'ice' ? 'candidate' : 'sdp'];
      final sig = msg['sig'];
      if (type is! String ||
          value is! String ||
          sig is! String ||
          !_same(signalProof(invite, !host, type, value), sig)) {
        throw IdentityMismatch();
      }
      if (type == 'ice' && _remoteSet && directCandidate(value)) {
        await pc.addCandidate(RTCIceCandidate(value, '0', 0));
        if (!_receivedCandidate) _progress();
        _receivedCandidate = true;
      } else if (!_remoteSet && type == (host ? 'answer' : 'offer')) {
        validateSdp(value);
        await pc.setRemoteDescription(RTCSessionDescription(value, type));
        _progress();
        _remoteSet = true;
        if (!host) {
          await _description(invite, pc, await pc.createAnswer(dataOnly));
        }
        checkChannel();
      } else {
        throw Rejected();
      }
    }
    // A normal close can follow a fully gathered answer before ICE opens.
    if (!_closed && (!_remoteSet || socket.closeCode != 1000)) {
      throw SignalingUnavailable();
    }
  }

  void Function() _authenticateChannel(
    RTCPeerConnection pc,
    RTCDataChannel channel,
    String? name,
  ) {
    var checking = false, checked = false, hello = false;
    String? peerName;
    void accept() {
      if (!checked || !hello || _closed || _result.isCompleted) return;
      pc.onIceCandidate = null;
      pc.onConnectionState = (state) {
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          unawaited(channel.close());
        }
      };
      _result.complete(
        attachDataChannel(
          channel,
          initiator: host,
          peerName: peerName,
          disposePeer: () => _disposePeer(pc),
        ),
      );
    }

    Future<void> opened() async {
      final stats = await pc.getStats();
      if (stats.any((s) => s.values['candidateType'] == 'relay')) {
        throw Rejected();
      }
      if (_closed) return;
      await channel.send(
        RTCDataChannelMessage(jsonEncode({'type': 'hello', 'name': name})),
      );
      checked = true;
      accept();
    }

    // The native channel-open event can race setRemoteDescription's future.
    // Never send even the device name before validating the signed answer.
    void checkChannel() {
      if (checking ||
          _closed ||
          !_remoteSet ||
          !_descriptionSent ||
          channel.state != RTCDataChannelState.RTCDataChannelOpen) {
        return;
      }
      checking = true;
      unawaited(opened().catchError(_fail));
    }

    channel.onMessage = (msg) {
      try {
        if (hello || msg.isBinary || msg.text.length > 512) throw Rejected();
        final info = _parse(msg.text);
        if (info['type'] != 'hello') throw Rejected();
        peerName = DeviceNames.parse(info['name']);
        hello = true;
        accept();
      } catch (error, trace) {
        _fail(error, trace);
      }
    };
    channel.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        checkChannel();
      } else if (state == RTCDataChannelState.RTCDataChannelClosed) {
        _fail(DirectConnectionFailed());
      }
    };
    return checkChannel;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    if (_started) _fail(Cancelled());
    _idle?.cancel();
    _closed = true;
    final pc = _pc;
    _pc = null;
    unawaited(signals.cancel());
    unawaited(socket.close(1000).catchError((_) {}));
    client.close();
    if (pc != null) await _disposePeer(pc);
  }
}

Future<void> _disposePeer(RTCPeerConnection pc) async {
  try {
    await pc.close();
  } finally {
    await pc.dispose();
  }
}
