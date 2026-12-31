// Modified adaptation of LocalSend v1.19.1's reverse download flow.
// See THIRD_PARTY_NOTICES.md for sources and changes. Apache-2.0.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'device_name.dart';
import 'file_blocks.dart';
import 'identity.dart';
import 'invitation.dart';
import 'windows_file_time.dart';
import 'zstd_blocks.dart';

part 'session.dart';

typedef Addresses = Future<List<String>> Function();
// SHA-256 identifies the bytes. The random ID authorizes a single offered
// copy, even when the same bytes appear more than once in a batch.
typedef Offer = ({String name, int size, String hash, String id});
typedef PreparedHash = ({String hash, int size, int modified, int? changed});
typedef PreparedFiles = FutureOr<Map<File, PreparedHash>>;
typedef PublishFile = Future<File> Function(
  File part,
  File destination,
  bool replace,
  bool Function() stopped,
);

const _connections = 3;
const _splitAbove = 50000000;

// Exclusive end offsets, including the final byte of an uneven split.
List<(int, int)> downloadRanges(int size, {bool parallel = true}) {
  if (size <= _splitAbove || !parallel) return [(0, size)];
  // Keep intermediate values within a signed 64-bit byte count.
  int offset(int i) =>
      size ~/ _connections * i + size % _connections * i ~/ _connections;
  return [for (var i = 0; i < _connections; i++) (offset(i), offset(i + 1))];
}

const _feature = 'batch-ranges-v1';
const maxBatchFiles = 1000;
const approvalTimeout = Duration(minutes: 1);

typedef FileProgress = void Function(String id, int bytes);
typedef _Part = ({Offer file, int start, int end, String route});

Iterable<_Part> _parts(List<Offer> files, bool parallel) sync* {
  for (final file in files) {
    final ranges = downloadRanges(file.size, parallel: parallel);
    for (final (index, (start, end)) in ranges.indexed) {
      final suffix = ranges.length == 1 ? '' : '/part/$index';
      yield (
        file: file,
        start: start,
        end: end,
        route: 'download/${file.id}$suffix',
      );
    }
  }
}

String _receipt(List<Offer> files) {
  if (files.length == 1) return files.single.hash;
  final manifest = [
    for (final file in files) [file.id, file.hash],
  ];
  return sha256.convert(utf8.encode(jsonEncode(manifest))).toString();
}

class BatchUnsupported implements Exception {}

enum Outcome { completed, declined, cancelled, expired, networkChanged, failed }

enum Phase { preparing, review, transferring, verifying }

typedef Report = void Function(Phase phase, int bytes);

class Damaged implements Exception {}

class ReceiptLost implements Exception {
  ReceiptLost(this.file);
  final File file;
}

bool validName(String name) {
  return name.trim().isNotEmpty &&
      utf8.encode(name).length <= 240 &&
      !name.endsWith('.') &&
      !name.endsWith(' ') &&
      !RegExp(r'[/\\:*?"<>|\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]')
          .hasMatch(name) &&
      !RegExp(
        r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)',
        caseSensitive: false,
      ).hasMatch(name);
}

Future<String> _hash(
  File file,
  bool Function() stopped, {
  Report? report,
}) async {
  var bytes = 0;
  final chunks = file.openRead().map((chunk) {
    if (stopped()) throw Cancelled();
    bytes += chunk.length;
    report?.call(Phase.preparing, bytes);
    return chunk;
  });
  return (await sha256.bind(chunks).first).toString();
}

class Rejected implements Exception {}

class Unreachable implements Exception {}

class IdentityMismatch implements Exception {}

class Cancelled implements Exception {}

// A private IP alone is insufficient. For example, Android can retain an
// rmnet address for carrier services even with mobile data switched off.
final _androidWifi = RegExp(
  r'^(?:wlan|swlan|ap|softap|wifi|tiwlan|wlap|br_wlan|ap_br_wlan)\d+$',
);
final _appleWifi = RegExp(r'^(?:ap\d+|bridge100)$');
final _linuxLan = RegExp(r'^(?:eth\d+|en\w+|wl\w+|lan\d*|ap\d+|ath\d+)$');

List<String> selectLanAddresses(
  Iterable<NetworkInterface> interfaces, {
  required String platform,
  Set<int>? lanIndexes,
  Set<String> verifiedLan = const {},
}) {
  bool usable(NetworkInterface adapter) {
    if (lanIndexes != null) return lanIndexes.contains(adapter.index);
    final name = adapter.name;
    return switch (platform) {
      'android' => _androidWifi.hasMatch(name),
      'ios' => name == 'en0' || _appleWifi.hasMatch(name),
      'macos' => RegExp(r'^en\d+$').hasMatch(name) || _appleWifi.hasMatch(name),
      'linux' => _linuxLan.hasMatch(name),
      // Standalone Dart tools have no Flutter platform channel.
      'windows' => RegExp(
        r'^(?:Ethernet|Wi-Fi|Local Area Connection)(?: \d+)?$',
        caseSensitive: false,
      ).hasMatch(name),
      _ => false,
    };
  }

  final hosts = {
    for (final i in interfaces)
      for (final a in i.addresses)
        if ((usable(i) || verifiedLan.contains(a.address)) && isLan(a.address))
          a.address,
  };
  return hosts.toList()..sort();
}

Future<List<String>> localAddresses({
  Set<int>? lanIndexes,
  Set<String> verifiedLan = const {},
}) async => selectLanAddresses(
  await NetworkInterface.list(),
  platform: Platform.operatingSystem,
  lanIndexes: lanIndexes,
  verifiedLan: verifiedLan,
);

const _timeout = Duration(seconds: 5);
const _root = '/uft/1';

typedef NearbyApproval = Future<bool> Function(
  String local,
  String remote,
  String platform,
  String code,
  String? name,
);

// Bind the comparison to this TLS certificate and a new random client
// credential. Neither the credential nor the QR capability is advertised.
String _comparison(String pin, String access) {
  final digest = sha256
      .convert(utf8.encode('uft/nearby/1|$pin|$access'))
      .toString()
      .toUpperCase();
  return [for (var i = 0; i < 12; i += 4) digest.substring(i, i + 4)].join(' ');
}

HttpClient _pinnedClient(
  Endpoint endpoint,
  String pin,
  void Function() mismatch, {
  String? localAddress,
}) {
  bool matches(X509Certificate cert) {
    final ok = base64UrlEncode(sha256.convert(cert.der).bytes) == pin;
    if (!ok) mismatch();
    return ok;
  }

  // Check the leaf even if the platform trusts it without calling
  // onBadCertificate. HTTP gets the socket only after a successful pin.
  return HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..findProxy = ((_) => 'DIRECT')
    ..autoUncompress = false
    ..connectionFactory = (uri, proxy, _) async {
      if (proxy != null ||
          uri.scheme != 'https' ||
          uri.port != endpoint.$2 ||
          InternetAddress(uri.host) != InternetAddress(endpoint.$1)) {
        throw IdentityMismatch();
      }
      // A client socket's address can be the destination. Bind the source
      // before connecting so a nearby request cannot follow another route.
      final task = await Socket.startConnect(
        InternetAddress(endpoint.$1),
        endpoint.$2,
        sourceAddress: localAddress == null
            ? null
            : InternetAddress(localAddress),
      );
      return ConnectionTask.fromSocket(
        task.socket.then((tcp) async {
          final socket = await SecureSocket.secure(
            tcp,
            host: endpoint.$1,
            context: SecurityContext(withTrustedRoots: false),
            onBadCertificate: matches,
          );
          final cert = socket.peerCertificate;
          if (cert == null || !matches(cert)) {
            mismatch();
            socket.destroy();
            throw HandshakeException('Identity mismatch');
          }
          return socket;
        }),
        task.cancel,
      );
    };
}

List<Offer> _parseFiles(Map<String, dynamic> files) {
  if (files.isEmpty || files.length > maxBatchFiles) throw Rejected();
  final parsed = <Offer>[];
  var total = 0;
  for (final entry in files.entries) {
    if (entry.value case {
      'fileName': String name,
      'size': int size,
      'hash': String hash,
    }) {
      if (!validName(name) ||
          size < 0 ||
          size > 0x7fffffffffffffff - total ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
          !RegExp(r'^[a-zA-Z0-9_-]{22}==$').hasMatch(entry.key)) {
        throw Rejected();
      }
      total += size;
      parsed.add((name: name, size: size, hash: hash, id: entry.key));
    } else {
      throw Rejected();
    }
  }

  return List.unmodifiable(parsed);
}

/// Read ordinary selections during local review. Only an explicit Send may
/// create an offer. A Send in progress joins this pass instead of racing it.
Future<Map<File, PreparedHash>> prepareSelection(
  List<File> files,
  bool Function() stopped,
  void Function(int bytes) progress,
) async {
  final result = <File, PreparedHash>{};
  var total = 0;
  try {
    for (final file in files) {
      if (stopped()) break;
      final before = await file.stat();
      if (stopped() || before.type != FileSystemEntityType.file) break;
      final change = _changeStamp(file, before);
      if (change == null) continue;
      final hash = await _hash(
        file,
        stopped,
        report: (_, count) => progress(total + count),
      );
      final after = await file.stat();
      if (before.size != after.size ||
          before.modified != after.modified ||
          change != _changeStamp(file, after)) {
        break;
      }
      result[file] = (
        hash: hash,
        size: before.size,
        modified: before.modified.microsecondsSinceEpoch,
        changed: change,
      );
      total += before.size;
    }
  } on Cancelled {
    result.clear();
  } on FileSystemException {
    // Send retries unreadable or changed sources and reports any failure.
  }
  return result;
}

int? _changeStamp(File file, FileStat stat) => Platform.isWindows
    ? windowsChangeTime(file.path)
    : stat.changed.microsecondsSinceEpoch;

Future<List<Offer>> _prepare(
  List<File> files,
  Map<String, File> sources,
  bool Function() stopped,
  Report? report, {
  PreparedFiles staged = const <File, PreparedHash>{},
}) async {
  if (files.isEmpty || files.length > maxBatchFiles) {
    throw const FormatException('Invalid file count');
  }
  final pending = <Offer>[];
  final preparedFiles = await staged;
  if (stopped()) throw Cancelled();
  var prepared = 0;
  for (final file in List<File>.of(files)) {
    final name = p.basename(file.path);
    if (!validName(name)) {
      throw const FormatException('Unsupported filename');
    }
    final cached = preparedFiles[file];
    final stat = cached == null ? null : await file.stat();
    final size = stat?.size ?? await file.length();
    // A withdrawn batch may finish its metadata read after the next review.
    if (stopped()) throw Cancelled();
    if (size < 0) throw const FileSystemException('Source unavailable');
    final String hash;
    if (cached != null &&
        cached.size == size &&
        (cached.changed == null
            ? stat!.modified.millisecondsSinceEpoch == cached.modified
            : stat!.modified.microsecondsSinceEpoch == cached.modified &&
                  _changeStamp(file, stat) == cached.changed)) {
      hash = cached.hash;
    } else {
      hash = await _hash(
        file,
        stopped,
        report: (phase, bytes) => report?.call(phase, prepared + bytes),
      );
    }
    if (stopped()) throw Cancelled();
    if (await file.length() != size) throw Damaged();
    final id = token(16);
    pending.add((name: name, size: size, hash: hash, id: id));
    sources[id] = file;
    prepared += size;
  }

  return List.unmodifiable(pending);
}

class LanSender {
  LanSender._(
    this._servers,
    this.invite,
    this._addresses,
    this._initial,
    this._clock,
    this._report,
    this._onPaired,
    this._onSession,
    this._onNearby,
    this._onSelected,
    this._onFileProgress,
  );
  final void Function()? _onPaired;
  final void Function(FileSession)? _onSession;
  final NearbyApproval? _onNearby;
  Invitation? _manual;

  set joiningCode(JoinCode? value) {
    _manual = value?.invitation(
      invite.expires,
      endpoint: invite.endpoints.first,
      pin: invite.pin,
      internet: false,
    );
  }

  bool _asking = false;
  FileSession? _session;
  final void Function(List<Offer>)? _onSelected;
  final FileProgress? _onFileProgress;
  final Report? _report;
  final _sources = <String, File>{};
  final _remaining = <String, _Part>{};
  final _fileBytes = <String, int>{};
  bool get claimed => _peer != null;
  bool get _hasOffer => offers.isNotEmpty;
  List<Offer> _offers = const [];
  List<Offer> get offers => _offers;
  Offer get offer => offers.single;
  bool _preparing = false, _parallel = false, _started = false, _sent = false;
  int _active = 0, _peak = 0, _total = 0;
  int get peakDownloads => _peak;
  String? _expectedReceipt;
  final List<HttpServer> _servers;
  final Invitation invite;
  final Addresses _addresses;
  final List<String> _initial;
  final DateTime Function() _clock;
  final _result = Completer<Outcome>();
  Future<Outcome> get done => _result.future;
  Timer? _watch, _deadline;
  String? _peer;
  bool _closed = false;

  static Future<LanSender> start(
    File source, {
    Addresses addresses = localAddresses,
    DateTime Function() clock = DateTime.now,
    Report? report,
    bool Function()? stopped,
  }) async {
    final host = await listen(
      addresses: addresses,
      clock: clock,
      report: report,
      stopped: stopped,
    );
    try {
      await host.share(source);
      return host;
    } catch (_) {
      await host.cancel();
      rethrow;
    }
  }

  Future<void> share(File source) => shareFiles([source]);

  Future<void> shareFiles(
    List<File> files, {
    PreparedFiles staged = const <File, PreparedHash>{},
  }) async {
    if (_closed || _hasOffer || _preparing) throw Cancelled();
    if (files.length > 1 && claimed && !_parallel) throw BatchUnsupported();
    _preparing = true;
    try {
      final pending = await _prepare(
        files,
        _sources,
        () => _closed,
        _report,
        staged: staged,
      );
      if (_closed) throw Cancelled();
      if (claimed && !_parallel && pending.length > 1) throw BatchUnsupported();
      _offers = pending;
      if (claimed) {
        _resetReviewDeadline();
        _report?.call(Phase.review, 0);
      }
    } finally {
      _preparing = false;
      if (!_hasOffer) _sources.clear();
    }
  }

  static Future<LanSender> listen({
    Addresses addresses = localAddresses,
    DateTime Function() clock = DateTime.now,
    Report? report,
    void Function()? onPaired,
    void Function(FileSession)? onSession,
    NearbyApproval? onNearby,
    String? deviceName,
    void Function(List<Offer>)? onSelected,
    FileProgress? onFileProgress,
    bool Function()? stopped,
  }) async {
    final hosts = await addresses();
    if (hosts.isEmpty) throw Unreachable();
    final (context, certHash) = await newIdentity();
    final servers = <HttpServer>[];
    for (final host in hosts) {
      try {
        final server = await HttpServer.bindSecure(
          InternetAddress(host),
          0,
          context,
          backlog: 8,
        );
        server.idleTimeout = const Duration(seconds: 10);
        server.serverHeader = null;
        servers.add(server);
        if (servers.length == Invitation.maxHosts) break;
      } on SocketException {
        continue;
      }
    }
    if (servers.isEmpty) throw Unreachable();
    final invite = Invitation.issue(
      [for (final s in servers) (s.address.address, s.port)],
      certHash,
      clock(),
      session: onSession != null,
      deviceName: deviceName,
    );
    final sender = LanSender._(
      servers,
      invite,
      addresses,
      List.of(hosts),
      clock,
      report,
      onPaired,
      onSession,
      onNearby,
      onSelected,
      onFileProgress,
    );
    if (stopped?.call() ?? false) {
      await sender.cancel();
      throw Cancelled();
    }
    for (final server in servers) {
      server.listen(
        (request) => sender._serve(request, server.address.address),
        onError: (Object _) {},
      );
    }
    sender._watch = Timer.periodic(
      const Duration(seconds: 2),
      (_) => sender.checkInvitation(),
    );
    sender._deadline = Timer(
      Invitation.lifetime,
      () => sender._finish(Outcome.expired),
    );
    return sender;
  }

  /// Invalidate an unused invitation if its endpoints or lifetime changed.
  Future<bool> checkInvitation() async {
    if (_closed || _peer != null) return false;
    List<String> current;
    try {
      current = await _addresses();
    } catch (_) {
      current = [];
    }
    if (_closed || _peer != null) return false;
    if (!invite.expires.isAfter(_clock())) {
      await _finish(Outcome.expired);
      return false;
    }
    if (current.join(',') != _initial.join(',')) {
      await _finish(Outcome.networkChanged);
      return false;
    }
    return true;
  }

  void _approve(List<Offer> selected) {
    _started = true;
    _expectedReceipt = _receipt(selected);
    for (final part in _parts(selected, _parallel)) {
      _remaining[part.route] = part;
    }
    _onSelected?.call(selected);
    _report?.call(Phase.transferring, 0);
    _resetReviewDeadline();
  }

  Future<void> _send(HttpResponse res, _Part part) async {
    _deadline?.cancel();
    _active++;
    if (_active > _peak) _peak = _active;
    final file = part.file;
    final source = _sources[file.id]!;
    var count = 0;
    try {
      if (await source.length() != file.size) throw Damaged();
      res.headers.contentType = ContentType.binary;
      res.contentLength = part.end - part.start;
      if (_parallel) {
        res.headers.set('X-Start', part.start);
        res.persistentConnection = true;
      }
      await res
          .addStream(
            source.openRead(part.start, part.end).map((chunk) {
              if (_closed) throw Cancelled();
              count += chunk.length;
              _total += chunk.length;
              _fileBytes[file.id] = (_fileBytes[file.id] ?? 0) + chunk.length;
              _onFileProgress?.call(file.id, _fileBytes[file.id]!);
              _report?.call(Phase.transferring, _total);
              return chunk;
            }),
          )
          .timeout(const Duration(hours: 12));
      if (count != part.end - part.start) throw Damaged();
      _active--;
      final last = _remaining.isEmpty && _active == 0;
      if (last) {
        _sent = true;
        _report?.call(Phase.verifying, _total);
        _deadline = Timer(
          const Duration(minutes: 5),
          () => _finish(Outcome.failed),
        );
      } else if (_active == 0) {
        _resetReviewDeadline();
      }
      await res.close();
    } catch (_) {
      await _finish(Outcome.failed);
    }
  }

  void _resetReviewDeadline() {
    _deadline?.cancel();
    _deadline = Timer(
      _hasOffer && !_started ? approvalTimeout : const Duration(minutes: 2),
      () => _finish(Outcome.failed),
    );
  }

  void _describe(HttpResponse res) {
    // Waiting for a batch can take many polls while the sender hashes files.
    res.persistentConnection = _parallel;
    res.statusCode = _hasOffer ? 200 : 202;
    res.headers.contentType = ContentType.json;
    res.add(
      utf8.encode(
        jsonEncode({
          'sessionId': invite.id,
          'access': _peer,
          if (_parallel) 'transfer': _feature,
          if (_hasOffer) 'files': _manifest(offers),
        }),
      ),
    );
  }

  Future<void> _serve(HttpRequest request, String local) async {
    final res = request.response;
    res.headers.set('Cache-Control', 'no-store');
    res.persistentConnection = false;
    try {
      final auth = request.headers.value(HttpHeaders.authorizationHeader);
      final route = request.uri.path;
      final nearby = route == '$_root/nearby' && _onNearby != null;
      bool matches(Invitation candidate) =>
          route == '$_root/pair' &&
          auth == 'Bearer ${candidate.secret}' &&
          request.headers.value('X-Session') == candidate.id;
      final manual = _manual;
      final typed = manual != null && matches(manual);
      if ((matches(invite) || typed || nearby) &&
          _onSession != null &&
          !request.uri.hasQuery &&
          !_hasOffer &&
          !_preparing &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        final access = request.headers.value('X-UFT-Access');
        if (access == null ||
            !RegExp(r'^[a-zA-Z0-9_-]{43}=$').hasMatch(access) ||
            !await checkInvitation() ||
            (typed && !identical(manual, _manual)) ||
            _closed ||
            claimed) {
          res.statusCode = 403;
          await res.close();
          return;
        }
        final peerName = DeviceNames.fromHeader(
          request.headers.value('X-UFT-Name'),
        );
        if (nearby) {
          final remote = request.connectionInfo?.remoteAddress.address;
          final platform = request.headers.value('X-UFT-Platform');
          if (_asking ||
              remote == null ||
              !const {'windows', 'macos', 'linux'}.contains(platform)) {
            res.statusCode = 403;
            await res.close();
            return;
          }
          _asking = true;
          bool allowed;
          try {
            allowed = await _onNearby(
              local,
              remote,
              platform!,
              _comparison(invite.pin, access),
              peerName,
            ).timeout(const Duration(seconds: 32), onTimeout: () => false);
          } finally {
            _asking = false;
          }
          if (!allowed || !await checkInvitation() || _closed || claimed) {
            res.statusCode = 403;
            await res.close();
            return;
          }
        }
        _peer = access;
        _watch?.cancel();
        _deadline?.cancel();
        try {
          final socket = await WebSocketTransformer.upgrade(
            request,
            compression: CompressionOptions.compressionOff,
          ).timeout(_timeout);
          if (_closed) {
            await socket.close();
            return;
          }
          final session = _session = FileSession._lan(
            socket,
            access,
            peerName: peerName,
          );
          unawaited(session.closed.then((_) => _finish(Outcome.cancelled)));
          _onSession(session);
        } catch (_) {
          await _finish(Outcome.failed);
        }
        return;
      }
      if (_session != null) {
        if (auth == 'Bearer $_peer' &&
            !_closed &&
            !request.uri.hasQuery &&
            request.method == 'POST' &&
            route.startsWith('$_root/data/')) {
          await _session!._serve(request);
        } else {
          res.statusCode = 403;
          await res.close();
        }
        return;
      }
      if (request.method != 'POST' ||
          (route == '$_root/accept'
              ? request.contentLength <= 0 ||
                    request.contentLength > maxBatchFiles * 32
              : request.contentLength != 0) ||
          request.uri.hasQuery ||
          _closed) {
        res.statusCode = 400;
      } else if (route == '$_root/prepare-download' &&
          auth == 'Bearer ${invite.secret}' &&
          request.headers.value('X-Session') == invite.id &&
          await checkInvitation() &&
          !_closed &&
          _peer == null) {
        _parallel = request.headers.value('X-UFT-Transfer') == _feature;
        if (!_parallel && offers.length > 1) {
          res.statusCode = 409;
          await res.close();
          return;
        }
        _peer = token(32);
        _onPaired?.call();
        if (_hasOffer) _report?.call(Phase.review, 0);
        _watch?.cancel();
        _resetReviewDeadline();
        _describe(res);
      } else if (_peer != null &&
          auth == 'Bearer $_peer' &&
          route.startsWith('$_root/')) {
        final action = route.substring(_root.length + 1);
        if (action == 'status') {
          res.statusCode = 204;
          await res.close();
          return;
        }
        if (action == 'offer' && !_started) {
          _describe(res);
          await res.close();
          return;
        }
        if (action == 'accept' && _parallel && offers.length > 1 && !_started) {
          final body = await utf8.decoder
              .bind(request)
              .join()
              .timeout(_timeout);
          final ids = jsonDecode(body);
          if (ids is! List ||
              ids.isEmpty ||
              ids.length > offers.length ||
              ids.any((id) => id is! String || !_sources.containsKey(id)) ||
              ids.toSet().length != ids.length ||
              _closed ||
              _started) {
            res.statusCode = 403;
          } else {
            final approved = ids.toSet();
            _approve(offers.where((o) => approved.contains(o.id)).toList());
            res.statusCode = 204;
          }
          await res.close();
          return;
        }
        if (action.startsWith('download/') &&
            _hasOffer &&
            !_sent &&
            _active < _connections) {
          if (!_started &&
              offers.length == 1 &&
              _parts(offers, _parallel).any((part) => part.route == action)) {
            _approve(offers);
          }
          // Claim before awaiting any I/O. Duplicate or unapproved ranges fail.
          final part = _remaining.remove(action);
          if (part != null) {
            await _send(res, part);
            return;
          }
        }
        final outcome = switch (action) {
          'decline' when !_started => Outcome.declined,
          'saved'
              when _sent &&
                  request.headers.value('X-SHA256') == _expectedReceipt =>
            Outcome.completed,
          'cancel' => Outcome.cancelled,
          'failed' => Outcome.failed,
          _ => null,
        };
        if (outcome == null) {
          res.statusCode = 403;
          await res.close();
          return;
        }
        res.statusCode = 204;
        await res.close();
        await _finish(outcome);
        return;
      } else {
        res.statusCode = 403;
      }
      await res.close();
    } catch (_) {
      try {
        res.statusCode = 400;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> cancel() => _finish(Outcome.cancelled);
  Future<void> _finish(Outcome value) async {
    if (_closed) return;
    _closed = true;
    _watch?.cancel();
    _deadline?.cancel();
    await _session?.close();
    await Future.wait([for (final s in _servers) s.close(force: true)]);
    _result.complete(value);
  }
}

class LanReceiver {
  LanReceiver({this.candidates, this.allowParallel = true});
  final bool allowParallel;
  final List<Endpoint> Function(List<Endpoint>)? candidates;
  HttpClient? _client;
  late Endpoint _endpoint;
  String _access = '';
  Future<void>? _stopping;
  List<Offer> _offers = const [];
  bool _parallel = false, _accepting = false;
  bool _cancelled = false;

  Future<FileSession> pair(Invitation invite, {String? deviceName}) async {
    if (!invite.session) throw Rejected();
    return _pair(
      candidates?.call(invite.endpoints) ?? invite.endpoints,
      invite.pin,
      invite: invite,
      deviceName: deviceName,
      peerName: invite.deviceName,
    );
  }

  Future<FileSession> pairNearby(
    Endpoint endpoint,
    String pin,
    String localAddress, {
    String? deviceName,
    String? peerName,
    required void Function(String) onCode,
  }) => _pair(
    [endpoint],
    pin,
    localAddress: localAddress,
    onCode: onCode,
    deviceName: deviceName,
    peerName: peerName,
  );

  Future<FileSession> _pair(
    List<Endpoint> endpoints,
    String pin, {
    Invitation? invite,
    String? deviceName,
    String? peerName,
    String? localAddress,
    void Function(String)? onCode,
  }) async {
    var mismatch = false;
    for (final endpoint in endpoints) {
      if (_cancelled) throw Cancelled();
      HttpClient newClient() => _pinnedClient(
        endpoint,
        pin,
        () => mismatch = true,
        localAddress: localAddress,
      );
      final client = _client = newClient();
      final access = token(32);
      onCode?.call(_comparison(pin, access));
      try {
        final uri = Uri(
          scheme: 'wss',
          host: endpoint.$1,
          port: endpoint.$2,
          path: invite == null ? '$_root/nearby' : '$_root/pair',
        );
        final socket = await WebSocket.connect(
          uri.toString(),
          customClient: client,
          compression: CompressionOptions.compressionOff,
          headers: {
            if (invite != null) ...{
              HttpHeaders.authorizationHeader: 'Bearer ${invite.secret}',
              'X-Session': invite.id,
            } else
              'X-UFT-Platform': Platform.operatingSystem,
            'X-UFT-Access': access,
            if (DeviceNames.parse(deviceName) case final String name)
              'X-UFT-Name': base64UrlEncode(utf8.encode(name)),
          },
        ).timeout(Duration(seconds: invite == null ? 40 : 10));
        if (_cancelled) {
          await socket.close();
          throw Cancelled();
        }
        client.close();
        return FileSession._lan(
          socket,
          access,
          client: newClient,
          endpoint: endpoint,
          peerName: peerName,
        );
      } catch (e) {
        client.close(force: true);
        if (e is WebSocketException) throw Rejected();
        if (e is! SocketException &&
            e is! HandshakeException &&
            e is! TimeoutException) {
          rethrow;
        }
      }
    }
    if (mismatch) throw IdentityMismatch();
    throw Unreachable();
  }

  Future<Offer> connect(Invitation invite, {void Function()? onWaiting}) async {
    final files = await connectFiles(invite, onWaiting: onWaiting);
    if (files.length != 1) {
      await decline();
      throw BatchUnsupported();
    }
    return files.single;
  }

  Future<List<Offer>> connectFiles(
    Invitation invite, {
    void Function()? onWaiting,
  }) async {
    var mismatch = false;
    for (final endpoint
        in candidates?.call(invite.endpoints) ?? invite.endpoints) {
      if (_cancelled) throw Cancelled();
      _endpoint = endpoint;
      _client = _pinnedClient(endpoint, invite.pin, () => mismatch = true);
      try {
        var (code, data) = await _offer(invite);
        final timer = Stopwatch()..start();
        while (code == 202) {
          if (data case {'sessionId': String id, 'access': String access}
              when id == invite.id &&
                  RegExp(r'^[a-zA-Z0-9_-]{43}=$').hasMatch(access) &&
                  (_access.isEmpty || _access == access)) {
            if (_access.isEmpty) {
              _access = access;
              onWaiting?.call();
            }
          } else {
            throw Rejected();
          }
          if (timer.elapsed > const Duration(minutes: 2)) throw Expired();
          await Future<void>.delayed(const Duration(milliseconds: 800));
          if (_cancelled) throw Cancelled();
          (code, data) = await _offer();
        }
        if (data
            case {
              'sessionId': String id,
              'access': String access,
              'files': Map<String, dynamic> files,
            }
            when id == invite.id &&
                files.isNotEmpty &&
                files.length <= maxBatchFiles &&
                RegExp(r'^[a-zA-Z0-9_-]{43}=$').hasMatch(access) &&
                (_access.isEmpty || _access == access)) {
          _parallel = allowParallel && (data as Map)['transfer'] == _feature;
          if (!_parallel && files.length != 1) throw Rejected();
          final parsed = _parseFiles(files);
          _access = access;
          return _offers = parsed;
        }
        throw Rejected();
      } catch (e) {
        _client?.close(force: true);
        if (_access.isNotEmpty) rethrow;
        if (e is! SocketException &&
            e is! HandshakeException &&
            e is! TimeoutException) {
          rethrow;
        }
      }
    }
    if (_cancelled) throw Cancelled();
    if (mismatch) throw IdentityMismatch();
    throw Unreachable();
  }

  Future<(int, Object?)> _offer([Invitation? invite]) async {
    // Only the read-only offer poll is safe to repeat. Never replay the
    // invitation, a selection, a download or a receipt after a lost reply.
    for (var attempt = 0; ; attempt++) {
      if (_cancelled) throw Cancelled();
      try {
        final response = invite == null
            ? await _post('offer', _access)
            : await _post(
                'prepare-download',
                invite.secret,
                session: invite.id,
              );
        final code = response.statusCode;
        if (code == 409) throw BatchUnsupported();
        if (code != 200 && code != 202) throw Rejected();
        return (code, await _readJson(response));
      } catch (e) {
        if (invite != null ||
            attempt != 0 ||
            _cancelled ||
            (e is! SocketException &&
                e is! HttpException &&
                e is! TimeoutException)) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    }
  }

  Future<Object?> _readJson(HttpClientResponse response) async {
    final bytes = <int>[];
    await for (final chunk in response.timeout(_timeout)) {
      if (bytes.length + chunk.length > 1024 * 1024) throw Rejected();
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }

  Future<HttpClientResponse> _post(
    String path,
    String auth, {
    String? session,
    String? hash,
    List<String>? selected,
  }) async {
    final (host, port) = _endpoint;
    final request = await _client!
        .postUrl(
          Uri(scheme: 'https', host: host, port: port, path: '$_root/$path'),
        )
        .timeout(_timeout);
    request.followRedirects = false;
    request.persistentConnection =
        (allowParallel && (path == 'prepare-download' || path == 'offer')) ||
        (_parallel && path.startsWith('download/'));
    final body = selected == null ? null : utf8.encode(jsonEncode(selected));
    request.contentLength = body?.length ?? 0;
    if (allowParallel && path == 'prepare-download') {
      request.headers.set('X-UFT-Transfer', _feature);
    }
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $auth');
    if (session != null) request.headers.set('X-Session', session);
    if (hash != null) request.headers.set('X-SHA256', hash);
    if (body != null) request.add(body);
    return request.close().timeout(
      _timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('No HTTPS response');
      },
    );
  }

  Future<void> _signal(String path, {String? hash}) async {
    try {
      final res = await _post(path, _access, hash: hash);
      if (res.statusCode != 204) throw Rejected();
      await res.drain<void>().timeout(_timeout);
    } finally {
      _client?.close(force: true);
    }
  }

  Future<void> decline() => _signal('decline');

  Future<void> checkActive() async {
    final res = await _post('status', _access);
    if (res.statusCode != 204) throw Rejected();
    await res.drain<void>().timeout(_timeout);
  }

  Future<void> cancel() => _stopping ??= _stop();

  Future<void> _stop() async {
    _cancelled = true;
    if (_access.isNotEmpty) {
      try {
        await _signal('cancel');
      } catch (_) {}
    }
    _client?.close(force: true);
  }

  Future<File> accept(
    Directory destination, {
    void Function(int)? onProgress,
    void Function()? onVerifying,
  }) async {
    if (_offers.length != 1) throw Rejected();
    return (await acceptFiles(
      destination,
      onProgress: onProgress,
      onVerifying: onVerifying,
    )).single;
  }

  Future<List<File>> acceptFiles(
    Directory destination, {
    PublishFile publish = commitFile,
    Set<String>? selected,
    void Function(int)? onProgress,
    FileProgress? onFileProgress,
    void Function()? onVerifying,
    void Function(String, File)? onSaved,
  }) async {
    if (_cancelled) throw Cancelled();
    final files = _offers
        .where((o) => selected == null || selected.contains(o.id))
        .toList();
    if (_accepting ||
        files.isEmpty ||
        (selected != null && selected.length != files.length)) {
      throw Rejected();
    }
    _accepting = true;
    _Staging? folder;
    final staged = <String, _Incoming>{};
    var confirmed = false;
    try {
      folder = await _stageIncoming(destination, files, staged);
      if (_offers.length > 1) {
        final approval = await _post(
          'accept',
          _access,
          selected: [for (final f in files) f.id],
        );
        if (approval.statusCode != 204) throw Rejected();
        await approval.drain<void>().timeout(_timeout);
      }

      final jobs = _parts(files, _parallel).toList();
      var next = 0, received = 0, complete = 0;
      Object? failure;

      Future<void> worker() async {
        try {
          while (next < jobs.length && failure == null && !_cancelled) {
            final part = jobs[next++];
            final target = staged[part.file.id]!;
            final res = await _post(part.route, _access);
            if (res.statusCode != 200 ||
                res.contentLength != part.end - part.start ||
                (_parallel &&
                    res.headers.value('X-Start') != '${part.start}')) {
              throw Damaged();
            }
            final blocks = FileBlocks(part.end - part.start, receiving: true);
            var offset = part.start;
            await for (final chunk in res.timeout(
              const Duration(seconds: 30),
            )) {
              for (final block in blocks.add(chunk)) {
                if (_cancelled || failure != null) break;
                await target.write(offset, block.data);
                offset += block.original;
                received += block.original;
                onFileProgress?.call(part.file.id, target.written);
                onProgress?.call(received);
              }
              if (_cancelled || failure != null) {
                // Finish the control request before tearing down the data sockets.
                await _stopping;
                return;
              }
            }
            if (offset != part.end) throw Damaged();
            if (++complete == jobs.length) onVerifying?.call();
            if (++target.finished ==
                downloadRanges(part.file.size, parallel: _parallel).length) {
              final saved = await target.verify(
                () => _cancelled || failure != null,
                publish,
              );
              onSaved?.call(part.file.id, saved);
            }
          }
        } catch (e) {
          if (failure == null && !_cancelled) {
            failure = e;
            _stopping = _signal('failed').catchError((Object _) {});
            await _stopping;
          }
        }
      }

      await Future.wait([
        for (var i = 0; i < _connections && i < jobs.length; i++) worker(),
      ]);
      if (_cancelled) throw Cancelled();
      if (failure != null) throw failure!;
      final saved = [for (final item in staged.values) item.saved!];
      confirmed = true;
      try {
        await _signal('saved', hash: _receipt(files));
      } catch (_) {
        throw ReceiptLost(saved.first);
      }
      return saved;
    } catch (_) {
      await _stopping;
      if (!confirmed && !_cancelled && _stopping == null) {
        try {
          await _signal('failed');
        } catch (_) {}
      }
      if (_cancelled) throw Cancelled();
      rethrow;
    } finally {
      _client?.close(force: true);
      await _discardIncoming(folder, staged.values);
    }
  }
}

// Use one private working directory on the destination filesystem. Nothing
// in the user's folder is read to decide whether an offer should download.
class _Staging {
  _Staging(this.directory, List<Offer> files)
    : _probeAliases =
          (Platform.isMacOS || Platform.isIOS) &&
          files.length > 1 &&
          files.any((file) => !file.name.codeUnits.every((c) => c < 128));

  final Directory directory;
  final bool _probeAliases;
  final _reserved = <String>{};
  final _markers = <File>[];

  Future<bool> reserve(String name) async {
    if (!_reserved.add(name.toLowerCase())) return false;
    if (!_probeAliases) return true;
    // APFS may equate distinct Unicode spellings, including ß and ss. Ask
    // this volume using empty markers, separate from the random .part files.
    final marker = File(p.join(directory.path, '$name.reserve'));
    try {
      _markers.add(await marker.create(exclusive: true));
      return true;
    } on PathExistsException {
      return false;
    }
  }

  Future<void> delete() async {
    for (final marker in _markers) {
      try {
        await marker.delete();
      } on PathNotFoundException {
        // A concurrent discard may have removed this reservation.
      }
    }
    await directory.delete();
  }
}

Future<_Staging> _stageIncoming(
  Directory parent,
  List<Offer> files,
  Map<String, _Incoming> staged,
) async {
  final work = _Staging(await parent.createTemp('.uft-'), files);
  try {
    // Reserve all literal names before allocating any numbered copies.
    final first = [for (final file in files) await work.reserve(file.name)];
    for (final (index, file) in files.indexed) {
      final target = first[index]
          ? File(p.join(parent.path, file.name))
          : await _numberedTarget(parent, file.name, work);
      staged[file.id] = _Incoming(file, work, target);
    }
    return work;
  } catch (_) {
    await work.delete();
    rethrow;
  }
}

// Reserve literal batch names and claimed suffixes before each async lookup.
Future<File> _numberedTarget(
  Directory parent,
  String name,
  _Staging work,
) async {
  for (var i = 2; ; i++) {
    var next = '${p.basenameWithoutExtension(name)} ($i)${p.extension(name)}';
    if (!validName(next)) next = 'file-$i';
    if (!await work.reserve(next)) continue;
    final path = p.join(parent.path, next);
    if (await FileSystemEntity.type(path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return File(path);
    }
  }
}

Future<void> _discardIncoming(
  _Staging? work,
  Iterable<_Incoming> staged,
) async {
  if (work == null) return;
  for (final item in staged) {
    await item.discard();
  }
  // Only the temporary directory is ours. Never enumerate or recursively
  // remove the destination, even on cancellation or an interrupted receipt.
  try {
    await work.delete();
  } on PathNotFoundException {
    // Cancellation and session shutdown can both request cleanup.
  }
}

class _Incoming {
  _Incoming(this.offer, this.work, this.destination)
    : part = File(p.join(work.directory.path, '.${token(12)}.part'));
  final Offer offer;
  final File part, destination;
  final _Staging work;
  RandomAccessFile? _handle;
  File? saved;
  int _position = 0, written = 0, finished = 0;
  Future<void> _writer = Future.value();

  // Each reader awaits its write. The three readers share at most one
  // pending chunk apiece and never seek a handle during another write.
  Future<void> write(int offset, List<int> chunk) {
    return _writer = _writer.then((_) async {
      final out = _handle ??= await part.open(mode: FileMode.writeOnly);
      if (_position != offset) await out.setPosition(offset);
      await out.writeFrom(chunk);
      _position = offset + chunk.length;
      written += chunk.length;
    });
  }

  bool _sealed = false;

  Future<void> seal() async {
    if (_sealed) return;
    final out = _handle ??= await part.open(mode: FileMode.writeOnly);
    await out.flush();
    await out.close();
    _handle = null;
    _sealed = true;
  }

  Future<File> verify(bool Function() stopped, PublishFile publish) async {
    await seal();
    if (written != offer.size ||
        await part.length() != offer.size ||
        await _hash(part, stopped) != offer.hash) {
      throw Damaged();
    }
    if (stopped()) throw Cancelled();
    final replace = p.basename(destination.path) == offer.name;
    try {
      return saved = await publish(part, destination, replace, stopped);
    } on PathAccessException {
      // Shared storage can permit new downloads but protect another app's file.
      // Only retry a refused replacement, never an absent or unsafe target.
      if (!replace ||
          !await part.exists() ||
          await FileSystemEntity.type(destination.path, followLinks: false) !=
              FileSystemEntityType.file) {
        rethrow;
      }
      if (stopped()) throw Cancelled();
      final copy = await _numberedTarget(destination.parent, offer.name, work);
      return saved = await publish(part, copy, false, stopped);
    }
  }

  Future<void> discard() async {
    if (saved != null) return;
    await _handle?.close();
    if (await part.exists()) await part.delete();
  }
}

// Commit only verified bytes in a same-filesystem rename. Never truncate
// the previous copy or overwrite a file at a generated suffix.
Future<File> commitFile(
  File part,
  File destination,
  bool replace,
  bool Function() stopped,
) async {
  final type = await FileSystemEntity.type(
    destination.path,
    followLinks: false,
  );
  if (type != FileSystemEntityType.notFound &&
      (type != FileSystemEntityType.file || !replace)) {
    throw const FileSystemException('Cannot replace this destination');
  }
  if (stopped()) throw Cancelled();
  return part.rename(destination.path);
}
