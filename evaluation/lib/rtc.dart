import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/identity.dart';
import 'package:universal_file_transfer/lan.dart';

import 'metrics.dart';

import 'package:universal_file_transfer/invitation.dart';

// No STUN server, peer relay or VPN candidates. Limit the exchange to the
// numeric host address selected for the actual HTTPS handshake.
String localSdp(String sdp, String host) {
  var count = 0;
  final lines = sdp
      .split('\r\n')
      .where((line) {
        if (!line.startsWith('a=candidate:')) return true;
        final fields = line.split(' ');
        if (fields.length < 8 ||
            fields[2].toLowerCase() != 'udp' ||
            fields[4] != host ||
            !isLan(host) ||
            fields[6] != 'typ' ||
            fields[7] != 'host') {
          return false;
        }
        count++;
        return true;
      })
      .join('\r\n');
  if (count == 0) throw StateError('No local ICE candidate');
  return lines;
}

const _setup = Duration(seconds: 20);
const _idle = Duration(seconds: 45);
const _chunk = 65536;
const _window = 2 * 1024 * 1024;

class _Channel {
  _Channel(this.pc, this.dc, this.m) {
    dc.onMessage = _messages.add;
    dc.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen &&
          !_open.isCompleted) {
        _open.complete();
      }
    };
  }
  final Metrics m;
  final RTCPeerConnection pc;
  final RTCDataChannel dc;
  final _open = Completer<void>();
  final _messages = StreamController<RTCDataChannelMessage>();
  late final _iterator = StreamIterator(_messages.stream);
  static Future<_Channel> create(Metrics m) async {
    final pc = await createPeerConnection({
      'iceServers': <Object>[],
      'sdpSemantics': 'unified-plan',
    });
    final dc = await pc.createDataChannel(
      'file',
      RTCDataChannelInit()
        ..negotiated = true
        ..ordered = true
        ..id = 0
        ..binaryType = 'binary',
    );
    return _Channel(pc, dc, m);
  }

  Future<String> gather(String local, {required bool offer}) async {
    final complete = Completer<void>();
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !complete.isCompleted) {
        complete.complete();
      }
    };
    final desc = offer ? await pc.createOffer() : await pc.createAnswer();
    await pc.setLocalDescription(desc);
    if (pc.iceGatheringState !=
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      await complete.future.timeout(_setup);
    }
    final text = (await pc.getLocalDescription())!.sdp!;
    return localSdp(text, local);
  }

  Future<void> opened() async {
    if (dc.state != RTCDataChannelState.RTCDataChannelOpen) {
      await _open.future.timeout(_setup);
    }
  }

  Future<void> send(String value) =>
      dc.send(RTCDataChannelMessage(value)).timeout(_idle);

  Future<RTCDataChannelMessage> next() async {
    // Use the same save-receipt window as the HTTPS sender. Large files
    // can take minutes to re-read and verify on the receiving machine.
    final timeout = m.phase == 'verify' ? const Duration(minutes: 5) : _idle;
    if (!await _iterator.moveNext().timeout(timeout)) {
      throw StateError('Early close');
    }
    return _iterator.current;
  }

  Future<String> control() async {
    final message = await next();
    if (message.isBinary || message.text.length > 4096) throw Rejected();
    return message.text;
  }

  Future<void> check(String value) async {
    if (await control() != value) throw Rejected();
  }

  // Keep only candidate types and protocol. Never persist stats with addresses.
  Future<void> report() async {
    final reports = await pc.getStats().timeout(_setup);
    final byId = {for (final report in reports) report.id: report};
    final selected = reports
        .where((r) => r.type == 'transport')
        .map((r) => r.values['selectedCandidatePairId'])
        .nonNulls
        .firstOrNull;
    final pair =
        byId[selected] ??
        reports
            .where(
              (r) =>
                  r.type == 'candidate-pair' &&
                  r.values['state'] == 'succeeded' &&
                  r.values['nominated'].toString() == 'true',
            )
            .firstOrNull;
    final local = byId[pair?.values['localCandidateId']];
    final remote = byId[pair?.values['remoteCandidateId']];
    final types = [
      local?.values['candidateType'],
      remote?.values['candidateType'],
    ];
    if (types.contains('relay')) throw Rejected();
    m.data['selected'] = [...types, local?.values['protocol']];
    if (types.contains(null)) {
      m.data['statsTypes'] = reports.map((r) => r.type).toSet().toList();
    }
  }

  Future<void> close() async {
    dc.onMessage = null;
    await _iterator.cancel();
    await dc.close();
    await pc.close();
    await pc.dispose();
  }
}

Future<String> _body(Stream<List<int>> body) async {
  final bytes = BytesBuilder();
  await for (final part in body.timeout(_setup)) {
    if (bytes.length + part.length > 65536) throw Rejected();
    bytes.add(part);
  }
  return utf8.decode(bytes.takeBytes());
}

// One local, pinned POST exchanges only SDP. The listener closes before the
// offer or file data is sent through the negotiated channel.
Future<_Channel> _answer(
  String local,
  String peer,
  Metrics m,
  File source,
) async {
  final (credentials, hash) = await newIdentity();
  final server = await HttpServer.bindSecure(local, 0, credentials);
  final invite = Invitation.issue([(local, server.port)], hash, DateTime.now());
  try {
    m.mark('hash');
    m.data['digest'] = (await sha256.bind(source.openRead()).first).toString();
    m.mark('ready');
    emit('invite', invite.encode());
    final r = await server
        .firstWhere((request) {
          if (request.connectionInfo?.remoteAddress.address == peer &&
              request.method == 'POST' &&
              request.uri.path == '/signal' &&
              request.headers.value('authorization') ==
                  'Bearer ${invite.secret}' &&
              request.headers.value('X-Session') == invite.id &&
              invite.expires.isAfter(DateTime.now())) {
            return true;
          }
          request.response.statusCode = 403;
          unawaited(request.response.close());
          return false;
        })
        .timeout(const Duration(seconds: 100));
    m.mark('answer');
    final sdp = localSdp(await _body(r), peer);
    final channel = await _Channel.create(m);
    await channel.pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
    final answer = await channel.gather(local, offer: false);
    r.response.persistentConnection = false;
    r.response.add(utf8.encode(answer));
    await r.response.close();
    return channel;
  } finally {
    await server.close();
  }
}

Future<_Channel> _dial(Invitation invite, String local, Metrics m) async {
  final (ip, port) = invite.endpoints.single;
  final channel = await _Channel.create(m);
  m.mark('gather');
  final sdp = await channel.gather(local, offer: true);
  m.mark('signal');
  bool matches(X509Certificate c) =>
      base64UrlEncode(sha256.convert(c.der).bytes) == invite.pin;
  final client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, proxy, _) async {
      if (proxy != null || uri.host != ip || uri.port != port) throw Rejected();
      final task = await SecureSocket.startConnect(
        InternetAddress(ip),
        port,
        context: SecurityContext(withTrustedRoots: false),
        onBadCertificate: matches,
      );
      return ConnectionTask.fromSocket(
        task.socket.then((socket) {
          if (socket.peerCertificate == null ||
              !matches(socket.peerCertificate!)) {
            socket.destroy();
            throw IdentityMismatch();
          }
          return socket;
        }),
        task.cancel,
      );
    };
  try {
    final req = await client
        .postUrl(Uri(scheme: 'https', host: ip, port: port, path: '/signal'))
        .timeout(_setup);
    req.followRedirects = false;
    req.persistentConnection = false;
    req.headers.set('authorization', 'Bearer ${invite.secret}');
    req.headers.set('X-Session', invite.id);
    req.add(utf8.encode(sdp));
    final response = await req.close().timeout(_setup);
    if (response.statusCode != 200) throw Rejected();
    final answer = localSdp(await _body(response), ip);
    m.mark('ice');
    await channel.pc.setRemoteDescription(
      RTCSessionDescription(answer, 'answer'),
    );
    await channel.opened();
    return channel;
  } finally {
    client.close(force: true);
  }
}

Future<String> rtcSend(
  File file,
  String local,
  String peer,
  Metrics m,
  bool cancel,
) async {
  m.mark('arm');
  final size = await file.length();
  final channel = await _answer(local, peer, m, file);
  m.mark('ice');
  try {
    await channel.opened();
    final digest = m.data['digest'];
    await channel.send(
      jsonEncode({'name': p.basename(file.path), 'size': size, 'hash': digest}),
    );
    await channel.check('accept');
    m.mark('start');
    var sent = 0, acked = 0;
    var high = 0;
    Future<bool> feedback() async {
      final value = await channel.control();
      if (value == 'cancel' && cancel) {
        await channel.send('stopped');
        await channel.check('closed');
        return false;
      }
      final written = int.parse(value);
      if (written <= acked || written > sent) throw Rejected();
      acked = written;
      return true;
    }

    await for (final chunk in file.openRead()) {
      while (sent - acked + chunk.length > _window) {
        if (!await feedback()) return 'cancelled';
      }
      if (chunk.length > _chunk) throw StateError('Oversized chunk');
      await channel.dc
          .send(RTCDataChannelMessage.fromBinary(Uint8List.fromList(chunk)))
          .timeout(_idle);
      sent += chunk.length;
      m.progress(sent);
      if (sent - acked > high) high = sent - acked;
    }
    if (sent != size) throw Damaged();
    m.data['maxInFlight'] = high;
    while (acked < size) {
      if (!await feedback()) return 'cancelled';
    }
    m.mark('verify');
    await channel.check('saved:$digest');
    await channel.send('confirmed');
    await channel.check('closed');
    return 'completed';
  } finally {
    await channel.close();
  }
}

Future<String> rtcReceive(
  Directory dir,
  Invitation invite,
  String local,
  int size,
  Metrics m,
  bool cancel,
) async {
  m.mark('connect');
  final channel = await _dial(invite, local, m);
  Directory? folder;
  var complete = false;
  try {
    final meta = jsonDecode(await channel.control()) as Map<String, dynamic>;
    final digest = meta['hash'] as String;
    if (meta['name'] != 'fixture.bin' ||
        meta['size'] != size ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      throw Rejected();
    }
    m.data['digest'] = digest;
    m.mark('start');
    folder = await dir.createTemp('Transfer-');
    final file = File(p.join(folder.path, '.partial'));
    final output = await file.open(mode: FileMode.writeOnly);
    var n = 0, acked = 0;
    try {
      await channel.send('accept');
      while (n < size) {
        final msg = await channel.next();
        if (!msg.isBinary || msg.binary.isEmpty || msg.binary.length > _chunk) {
          throw Damaged();
        }
        n += msg.binary.length;
        if (n > size) throw Damaged();
        await output.writeFrom(msg.binary);
        m.progress(n);
        if (cancel && n >= 8000000) {
          m.mark('cancel');
          await channel.send('cancel');
          while (true) {
            final item = await channel.next();
            if (item.isBinary) continue;
            if (item.text != 'stopped') throw Rejected();
            break;
          }
          await channel.send('closed');
          return 'cancelled';
        }
        if (n - acked >= _window ~/ 4 || n == size) {
          await channel.send(n.toString());
          acked = n;
        }
      }
      await output.flush();
    } finally {
      await output.close();
    }
    m.mark('verify');
    if (await file.length() != size ||
        (await sha256.bind(file.openRead()).first).toString() != digest) {
      throw Damaged();
    }
    await file.rename(p.join(folder.path, 'fixture.bin'));
    complete = true;
    await channel.send('saved:$digest');
    await channel.check('confirmed');
    m.mark('saved');
    await channel.report();
    await channel.send('closed');
    return 'completed';
  } finally {
    if (!complete && folder != null) {
      await folder.delete(recursive: true);
      if (!await dir.list().isEmpty) throw StateError('Incomplete cleanup');
    }
    await channel.close();
  }
}
