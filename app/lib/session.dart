part of 'lan.dart';

/// A QR determines which peer listens, never which peer may offer files.
/// The control stream must already be authenticated and ordered.
class FileSession {
  FileSession._lan(
    WebSocket socket,
    this._access, {
    HttpClient? client,
    this._endpoint,
    this.peerName,
  }) : _client = client,
       _host = client == null,
       _send = ((packet) async => socket.add(packet)),
       _disconnect = socket.close,
       _rtc = false {
    socket.pingInterval = heartbeat;
    _listen(socket.cast<Object>());
  }

  /// Attach an already authenticated, reliable ordered WebRTC data channel.
  /// Messages are JSON text or binary chunks. Signaling never receives them.
  FileSession.dataChannel({
    required bool initiator,
    required Stream<Object> messages,
    required this._send,
    required this._disconnect,
  }) : _rtc = true,
       peerName = null,
       _host = initiator,
       _client = null,
       _endpoint = null,
       _access = '' {
    _listen(messages);
  }

  final HttpClient? _client;
  final String? peerName;
  final Endpoint? _endpoint;
  final String _access;
  final bool _host, _rtc;
  final Future<void> Function(Object) _send;
  final Future<void> Function() _disconnect;
  late final StreamSubscription<void> _events;
  final _closed = Completer<void>();
  Future<void> get closed => _closed.future;
  bool _closing = false;
  Timer? _timer;
  _SessionBatch? _batch;
  // Keep only recent IDs, never the files, for replies already in flight.
  final _withdrawn = <String>{};
  final _receivedHashes = <String>{};
  bool hasReceived(String hash) => _receivedHashes.contains(hash);
  int _active = 0, _peak = 0;
  Completer<void>? _idle;
  int get peakDownloads => _peak;
  int get bytes => _batch?.bytes ?? 0;
  bool get incoming => _batch?.receiving == true && _batch?.selected == null;
  List<Offer> get files => _batch?.files ?? const [];
  bool get webRtc => _rtc;
  static const heartbeat = Duration(seconds: 20);

  void Function(List<Offer>)? onOffer, onSelected;
  void Function(Outcome)? onResult;
  void Function(Object)? onDisconnect;
  void Function(String, File)? onSaved;
  FileProgress? onFileProgress;
  Report? report;

  void _listen(Stream<Object> messages) {
    _events = messages
        .asyncMap(_handle)
        .listen(
          (_) {},
          onError: _fail,
          onDone: () => _fail(Cancelled()),
          cancelOnError: true,
        );
  }

  void _deadline(Duration limit) {
    _timer?.cancel();
    _timer = Timer(
      limit,
      () => _fail(TimeoutException('Peer did not respond')),
    );
  }

  void _fail(Object error) {
    if (_closing) return;
    onDisconnect?.call(error);
    unawaited(close());
  }

  Future<void> close() async {
    if (_closing) return closed;
    _closing = true;
    _timer?.cancel();
    _client?.close(force: true);
    final credit = _batch?.credit;
    if (credit != null && !credit.isCompleted) credit.complete();
    unawaited(_events.cancel());
    try {
      await _disconnect().timeout(_timeout);
    } catch (_) {
      // The peer may already have closed its transport.
    }
    try {
      if (_active > 0) {
        _idle = Completer<void>();
        await _idle!.future;
      }
      await _batch?.discard();
    } finally {
      _batch = null;
      _receivedHashes.clear();
      _closed.complete();
    }
  }

  Future<void> _control(
    _SessionBatch b,
    String op, [
    Map<String, Object> fields = const {},
  ]) async {
    if (_closing || b != _batch) throw Cancelled();
    await _send(jsonEncode({'op': op, 'id': b.id, ...fields}))
        .timeout(_timeout);
  }

  Future<void> offer(List<File> sources) async {
    if (_closing || _batch != null) throw Rejected();
    final b = _batch = _SessionBatch(token(16), receiving: false);
    try {
      b.files = await _prepare(
        sources,
        b.sources,
        () => _closing || b != _batch,
        report,
      );
      if (b != _batch || _closing) return;
      _reviewDeadline(b);
      report?.call(Phase.review, 0);
      await _control(b, 'offer', {'files': _manifest(b.files)});
    } catch (e) {
      if (b != _batch || _closing) return;
      if (b.files.isEmpty) {
        // A local source failed before any offer reached the peer.
        _batch = null;
      } else {
        _fail(e);
      }
      rethrow;
    }
  }

  void _reviewDeadline(_SessionBatch b) {
    _timer?.cancel();
    _timer = Timer(approvalTimeout, () {
      if (!_closing && b == _batch && b.selected == null) {
        unawaited(_endReview(b, Outcome.expired));
      }
    });
  }

  /// Withdraw an outgoing offer without closing the authenticated channel.
  Future<void> withdraw() async {
    final b = _batch;
    if (_closing || b == null || b.receiving || b.selected != null) return;
    if (b.files.isEmpty) {
      // Still hashing. No offer has reached the other device.
      _finish(b, Outcome.cancelled);
      return;
    }
    await _endReview(b, Outcome.cancelled);
  }

  Future<void> decline() async {
    if (!incoming || _closing) throw Rejected();
    await _endReview(_batch!, Outcome.declined);
  }

  Future<void> _endReview(_SessionBatch b, Outcome result) async {
    if (!b.receiving) {
      if (_withdrawn.length == 32) _withdrawn.remove(_withdrawn.first);
      _withdrawn.add(b.id);
    }
    final sent = _control(b, b.receiving ? 'decline' : 'withdraw', {
      if (result == Outcome.expired) 'expired': true,
    });
    // Retire synchronously so a crossing accept cannot start sending bytes.
    _finish(b, result);
    try {
      await sent;
    } catch (error) {
      _fail(error);
    }
  }

  Future<void> accept(Directory folder, Set<String> ids) async {
    if (!incoming || _closing) throw Rejected();
    final b = _batch!;
    _select(b, ids);
    try {
      await b.stage(folder);
      if (_closing || b != _batch) {
        await b.discard();
        return;
      }
      await _control(b, 'accept', {
        'files': [for (final o in b.selected!) o.id],
      });
    } catch (e) {
      if (_closing || b != _batch) return;
      _fail(e);
      rethrow;
    }
  }

  void _select(_SessionBatch b, Set<String> ids) {
    if (b.selected != null || ids.isEmpty) throw Rejected();
    final selected = b.files.where((o) => ids.contains(o.id)).toList();
    if (selected.length != ids.length) throw Rejected();
    b.selected = selected;
    b.jobs = _parts(selected, !_rtc).toList();
    b.remaining.addAll(b.jobs.asMap());
    _peak = 0;
    _deadline(const Duration(minutes: 2));
    onSelected?.call(selected);
    report?.call(Phase.transferring, 0);
  }

  void _finish(_SessionBatch b, Outcome outcome) {
    if (_closing || b != _batch) return;
    _timer?.cancel();
    _batch = null;
    onResult?.call(outcome);
  }

  Future<void> _handle(Object wire) async {
    if (_closing) return;
    if (wire is Uint8List && _rtc) {
      await _guard(() => _receiveFrame(wire));
      return;
    }
    if (wire is! String || wire.length > 1024 * 1024) throw Rejected();
    final msg = jsonDecode(wire);
    if (msg is! Map<String, dynamic> ||
        msg['op'] is! String ||
        msg['id'] is! String) {
      throw Rejected();
    }
    final id = msg['id'] as String;
    final op = msg['op'];
    final b = _batch;
    // A response can cross our withdrawal. It cannot approve the next offer.
    if ((op == 'accept' || op == 'decline') && _withdrawn.remove(id)) return;
    if (op == 'withdraw') {
      // A decline or a crossed offer may have already cleared this batch.
      if (b == null || b.id != id) return;
      if (!b.receiving ||
          b.started ||
          b.bytes != 0 ||
          b.finished != 0 ||
          _active != 0) {
        throw Rejected();
      }
      _finish(b, msg['expired'] == true ? Outcome.expired : Outcome.cancelled);
      await b.discard();
      return;
    }
    if (op == 'offer') {
      if (!RegExp(r'^[a-zA-Z0-9_-]{22}==$').hasMatch(id) ||
          msg['files'] is! Map<String, dynamic>) {
        throw Rejected();
      }
      // If offers cross on the wire, the QR display's offer wins at both ends.
      // A peer still hashing yields to an offer that has already arrived.
      if (b != null) {
        if (b.receiving || b.selected != null) throw Rejected();
        if (_host && b.files.isNotEmpty) return;
      }
      final next = _SessionBatch(id, receiving: true)
        ..files = _parseFiles(msg['files'] as Map<String, dynamic>);
      _batch = next;
      _reviewDeadline(next);
      onOffer?.call(next.files);
      return;
    }
    if (b == null || b.id != id || b.files.isEmpty) throw Rejected();
    switch (op) {
      case 'decline' when !b.receiving && b.selected == null:
        _finish(b, msg['expired'] == true ? Outcome.expired : Outcome.declined);
      case 'accept' when !b.receiving && b.selected == null:
        final ids = msg['files'];
        if (ids is! List ||
            ids.length > b.files.length ||
            ids.any((v) => v is! String) ||
            ids.toSet().length != ids.length) {
          throw Rejected();
        }
        _select(b, ids.cast<String>().toSet());
        if (_rtc) {
          _work(() => _sendFrames(b));
        } else if (_host) {
          await _control(b, 'start');
        } else {
          _startRequests(b);
        }
      case 'start'
          when !_host &&
              !_rtc &&
              b.receiving &&
              b.selected != null &&
              !b.started:
        _startRequests(b);
      case 'sent' when b.receiving && b.selected != null && !b.sent:
        b.sent = true;
        await _maybeReceipt(b);
      case 'saved'
          when !b.receiving && b.sent && msg['hash'] == _receipt(b.selected!):
        await _control(b, 'confirmed');
        _finish(b, Outcome.completed);
      case 'confirmed' when b.receiving && b.receipt:
        _finish(b, Outcome.completed);
      case 'credit' when _rtc && !b.receiving && b.selected != null:
        final n = msg['bytes'];
        if (n is! int || n <= b.acknowledged || n > b.bytes) throw Rejected();
        b.acknowledged = n;
        b.credit?.complete();
        b.credit = null;
      case 'end-file'
          when _rtc &&
              b.receiving &&
              b.selected != null &&
              b.finished < b.jobs.length:
        final part = b.jobs[b.finished];
        if (msg['file'] != part.file.id) throw Rejected();
        await _guard(() async {
          await _verify(b, part);
          await _completed(b);
        });
      default:
        throw Rejected();
    }
  }

  // Count in-flight workers so cancellation cannot delete an open file.
  void _work(Future<void> Function() run) {
    unawaited(_guard(run));
  }

  Future<void> _guard(Future<void> Function() run) async {
    _active++;
    if (_active > _peak) _peak = _active;
    try {
      await run();
    } catch (e) {
      _fail(e);
    } finally {
      if (--_active == 0) _idle?.complete();
    }
  }

  Future<void> _completed(_SessionBatch b) async {
    if (_closing || ++b.finished != b.jobs.length) return;
    _deadline(const Duration(minutes: 5));
    if (!b.receiving) {
      report?.call(Phase.verifying, b.bytes);
      b.sent = true;
      await _control(b, 'sent');
    } else {
      await _maybeReceipt(b);
    }
  }

  Future<void> _maybeReceipt(_SessionBatch b) async {
    if (!b.sent || b.finished != b.jobs.length || b.receipt) return;
    b.receipt = true;
    await _control(b, 'saved', {'hash': _receipt(b.selected!)});
  }

  void _progress(_SessionBatch b, Offer file, int n) {
    if (_closing || b != _batch) throw Cancelled();
    b.bytes += n;
    final count = b.counts[file.id] = (b.counts[file.id] ?? 0) + n;
    onFileProgress?.call(file.id, count);
    report?.call(Phase.transferring, b.bytes);
    if (b.watch.elapsed.inSeconds >= 5) {
      b.watch.reset();
      _deadline(const Duration(minutes: 2));
    }
  }

  Stream<List<int>> _source(_SessionBatch b, _Part part) async* {
    final source = b.sources[part.file.id]!;
    if (await source.length() != part.file.size) throw Damaged();
    var pos = part.start;
    await for (final chunk in source.openRead(part.start, part.end)) {
      if (_closing) throw Cancelled();
      pos += chunk.length;
      yield chunk;
    }
    if (pos != part.end) throw Damaged();
  }

  Future<void> _verify(_SessionBatch b, _Part part) async {
    final target = b.staged[part.file.id]!;
    if (++target.finished !=
        downloadRanges(part.file.size, parallel: !_rtc).length) {
      return;
    }
    if (b.bytes == b.total) {
      _deadline(const Duration(minutes: 5));
      report?.call(Phase.verifying, b.bytes);
    }
    final saved = await target.verify(() => _closing);
    // Remember only verified saves for this session. Refresh the position of
    // a repeated digest and bound memory to one maximum-size batch.
    final hash = part.file.hash;
    _receivedHashes.remove(hash);
    _receivedHashes.add(hash);
    if (_receivedHashes.length > maxBatchFiles) {
      _receivedHashes.remove(_receivedHashes.first);
    }
    onSaved?.call(part.file.id, saved);
  }

  // On LAN the scanner makes the requests regardless of file direction.
  // The host authenticates each one and claims its negotiated range once.
  void _startRequests(_SessionBatch b) {
    b.started = true;
    var next = 0;
    Future<void> worker() async {
      while (!_closing && next < b.jobs.length) {
        final index = next++;
        final part = b.jobs[index];
        final (host, port) = _endpoint!;
        final url = Uri(
          scheme: 'https',
          host: host,
          port: port,
          path: '$_root/data/${b.id}/$index',
        );
        final req = await _client!.postUrl(url).timeout(_timeout);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_access');
        req.headers.set('X-Start', part.start);
        req.contentLength = b.receiving ? 0 : part.end - part.start;
        if (!b.receiving) await _write(b, part, req);
        final reply = await req.close().timeout(const Duration(minutes: 5));
        if (b.receiving) {
          if (reply.statusCode != 200 ||
              reply.headers.value('X-Start') != '${part.start}') {
            throw Damaged();
          }
          await _read(b, part, reply, reply.contentLength);
        } else {
          if (reply.statusCode != 204) throw Rejected();
          await reply.drain<void>().timeout(_timeout);
        }
        await _completed(b);
      }
    }

    for (var i = 0; i < _connections && i < b.jobs.length; i++) {
      _work(worker);
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final b = _batch;
    final res = request.response;
    final path = request.uri.path;
    final index = int.tryParse(request.uri.pathSegments.last);
    final part = b?.remaining[index];
    if (_closing ||
        b == null ||
        part == null ||
        _active >= _connections ||
        path != '$_root/data/${b.id}/$index' ||
        request.headers.value('X-Start') != '${part.start}' ||
        request.contentLength != (b.receiving ? part.end - part.start : 0)) {
      res.statusCode = 403;
      await res.close();
      return;
    }
    b.remaining.remove(index);
    await _guard(() async {
      res.persistentConnection = true;
      if (b.receiving) {
        await _read(b, part, request, request.contentLength);
        res.statusCode = 204;
      } else {
        res.headers.contentType = ContentType.binary;
        res.headers.set('X-Start', part.start);
        res.contentLength = part.end - part.start;
        await _write(b, part, res);
      }
      await res.close();
      await _completed(b);
    });
  }

  Future<void> _write(_SessionBatch b, _Part part, IOSink sink) async {
    await sink.addStream(
      _source(b, part).map((chunk) {
        _progress(b, part.file, chunk.length);
        return chunk;
      }),
    );
  }

  Future<void> _read(
    _SessionBatch b,
    _Part part,
    Stream<List<int>> data,
    int length,
  ) async {
    if (length != part.end - part.start) throw Damaged();
    final target = b.staged[part.file.id]!;
    var offset = part.start;
    await for (final chunk in data.timeout(const Duration(seconds: 30))) {
      if (_closing) throw Cancelled();
      if (offset + chunk.length > part.end) throw Damaged();
      await target.write(offset, chunk);
      offset += chunk.length;
      _progress(b, part.file, chunk.length);
    }
    if (offset != part.end) throw Damaged();
    await _verify(b, part);
  }

  // RTC already multiplexes on one encrypted channel. Limit data in flight
  // until the receiver acknowledges writes, including on slow mobile storage.
  static const _frameSize = 16 * 1024, _window = 512 * 1024;
  Future<void> _sendFrames(_SessionBatch b) async {
    for (final part in b.jobs) {
      await for (final chunk in _source(b, part)) {
        for (var offset = 0; offset < chunk.length; offset += _frameSize) {
          final end = (offset + _frameSize).clamp(0, chunk.length);
          while (!_closing &&
              b.bytes - b.acknowledged + (end - offset) > _window) {
            b.credit = Completer<void>();
            await b.credit!.future.timeout(const Duration(seconds: 30));
          }
          if (_closing) throw Cancelled();
          _progress(b, part.file, end - offset);
          await _send(Uint8List.fromList(chunk.sublist(offset, end)))
              .timeout(_timeout);
        }
      }
      await _control(b, 'end-file', {'file': part.file.id});
      await _completed(b);
    }
  }

  Future<void> _receiveFrame(Uint8List packet) async {
    final b = _batch;
    if (b == null ||
        !b.receiving ||
        b.selected == null ||
        b.finished >= b.jobs.length ||
        packet.isEmpty ||
        packet.length > _frameSize) {
      throw Rejected();
    }
    final file = b.jobs[b.finished].file;
    final target = b.staged[file.id]!;
    if (target.written + packet.length > file.size) throw Damaged();
    await target.write(target.written, packet);
    _progress(b, file, packet.length);
    if (b.bytes - b.acknowledged >= _window ~/ 2) {
      b.acknowledged = b.bytes;
      await _control(b, 'credit', {'bytes': b.bytes});
    }
  }
}

class _SessionBatch {
  _SessionBatch(this.id, {required this.receiving});
  final String id;
  final bool receiving;
  final sources = <String, File>{};
  final staged = <String, _Incoming>{};
  final counts = <String, int>{};
  final remaining = <int, _Part>{};
  final watch = Stopwatch()..start();
  List<Offer> files = const [];
  List<Offer>? selected;
  List<_Part> jobs = const [];
  Directory? folder;
  int bytes = 0, finished = 0, acknowledged = 0;
  bool started = false, sent = false, receipt = false;
  Completer<void>? credit;
  late final int total = selected!.fold<int>(0, (n, file) => n + file.size);

  Future<void> stage(Directory parent) async {
    final dir = folder = await parent.createTemp('Transfer-');
    final names = <String>{};
    for (final file in selected!) {
      staged[file.id] = _Incoming(file, dir, _availableName(file.name, names));
    }
  }

  Future<void> discard() async {
    final dir = folder;
    if (dir == null) return;
    for (final item in staged.values) {
      await item.discard();
    }
    if (await dir.exists() && await dir.list().isEmpty) await dir.delete();
  }
}

Map<String, Object> _manifest(List<Offer> files) => {
  for (final file in files)
    file.id: {'fileName': file.name, 'size': file.size, 'hash': file.hash},
};
