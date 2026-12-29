part of 'lan.dart';

/// A QR determines which peer listens, never which peer may offer files.
/// The control stream must already be authenticated and ordered.
class FileSession {
  FileSession._lan(
    WebSocket socket,
    this._access, {
    HttpClient Function()? client,
    this._endpoint,
    this.peerName,
  }) : _newClient = client,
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
    this.peerName,
  }) : _rtc = true,
       _host = initiator,
       _newClient = null,
       _endpoint = null,
       _access = '' {
    _listen(messages);
  }

  final HttpClient Function()? _newClient;
  HttpClient? _client;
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
  bool get supportsBatchCancel => _batch?.supportsCancel == true;
  bool get cancelling => _batch?.stopping == true;
  bool get confirming => _batch?.receipt == true;
  static const heartbeat = Duration(seconds: 20);

  void Function(List<Offer>)? onOffer, onSelected;
  void Function(Outcome)? onResult;
  void Function()? onStatusChanged;
  void Function(Object)? onDisconnect;
  FutureOr<void> Function(String, File)? onSaved;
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
    _batch?.wakeWorkers();
    unawaited(_events.cancel());
    try {
      await _disconnect().timeout(_timeout);
    } catch (_) {
      // The peer may already have closed its transport.
    }
    try {
      await _waitForWorkers();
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
    if (b.stopping && op != 'cancel') return;
    await _send(jsonEncode({'op': op, 'id': b.id, ...fields}))
        .timeout(_timeout);
  }

  Future<void> offer(
    List<File> sources, {
    PreparedFiles staged = const <File, PreparedHash>{},
  }) async {
    if (_closing || _batch != null) throw Rejected();
    final b = _batch = _SessionBatch(token(16), receiving: false);
    try {
      b.files = await _prepare(
        sources,
        b.sources,
        () => _closing || b != _batch,
        report,
        staged: staged,
      );
      if (b != _batch || _closing) return;
      _reviewDeadline(b);
      report?.call(Phase.review, 0);
      await _control(b, 'offer', {
        'files': _manifest(b.files),
        'batchCancel': true,
        'zstd': 1,
      });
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

  /// The last packet in each direction is a cancel marker. Until both
  /// markers cross, queued binary frames still belong to the old batch.
  Future<void> cancelTransfer() async {
    final b = _batch;
    if (_closing ||
        b == null ||
        b.selected == null ||
        !b.supportsCancel ||
        b.stopping ||
        b.receipt) {
      return;
    }
    if (b.receiving && b.folder == null) {
      // We have not sent accept. The peer is still waiting for a decision.
      await _endReview(b, Outcome.cancelled);
      return;
    }
    try {
      await _markStopping(b);
    } catch (error) {
      _fail(error);
    }
  }

  Future<void> _markStopping(_SessionBatch b) async {
    if (b.stopping) return;
    b.peerStopped = Completer<void>();
    b.credit?.complete();
    b.credit = null;
    _deadline(const Duration(seconds: 15));
    onStatusChanged?.call();
    await _control(b, 'cancel');
  }

  Future<void> _peerCancelled(_SessionBatch b) async {
    await _markStopping(b);
    if (_closing) return;
    // Both peers now expect interrupted HTTPS requests. The authenticated
    // control socket stays open, and the next batch gets fresh pinned sockets.
    b.peerStopped!.complete();
    // The peer replied. Allow an already running disk operation to unwind.
    _deadline(const Duration(minutes: 5));
    _client?.close(force: true);
    _client = null;
    await _waitForWorkers();
    if (_closing) return;
    await b.discard();
    _finish(b, Outcome.cancelled);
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

  Future<void> accept(
    Directory folder,
    Set<String> ids, {
    PublishFile publish = commitFile,
  }) async {
    if (!incoming || _closing) throw Rejected();
    final b = _batch!;
    _select(b, ids);
    if (_closing || b != _batch) return;
    try {
      b.publish = publish;
      await b.stage(folder);
      if (_closing || b != _batch) {
        await b.discard();
        return;
      }
      await _control(b, 'accept', {
        'files': [for (final o in b.selected!) o.id],
        if (b.supportsCancel) 'batchCancel': true,
        if (b.zstd) 'zstd': 1,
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
    b.watch.reset();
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
    if ((op == 'accept' || op == 'decline' || op == 'cancel') &&
        _withdrawn.contains(id)) {
      return;
    }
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
        ..supportsCancel = msg['batchCancel'] == true
        ..zstd = msg['zstd'] == 1
        ..files = _parseFiles(msg['files'] as Map<String, dynamic>);
      _batch = next;
      _reviewDeadline(next);
      onOffer?.call(next.files);
      return;
    }
    if (b == null || b.id != id || b.files.isEmpty) throw Rejected();
    if (b.stopping &&
        const {
          'start',
          'credit',
          'zstd',
          'end-file',
          'sent',
          'saved',
        }.contains(op)) {
      return;
    }
    if (b.packed != null && op != 'cancel') throw Rejected();
    switch (op) {
      case 'cancel' when b.supportsCancel && b.selected != null:
        await _peerCancelled(b);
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
        b.supportsCancel = msg['batchCancel'] == true;
        b.zstd = msg['zstd'] == 1;
        _select(b, ids.cast<String>().toSet());
        if (b.stopping) return;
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
        b.receipt = true;
        onStatusChanged?.call();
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
      case 'zstd'
          when _rtc &&
              b.zstd &&
              b.receiving &&
              b.selected != null &&
              b.nextFile < b.jobs.length:
        final file = b.jobs[b.nextFile].file;
        final written = b.staged[file.id]!.written;
        final original = (file.size - written).clamp(0, ZstdBlocks.size);
        final length = msg['length'];
        if (msg['file'] != file.id ||
            (b.blocks?.buffered ?? 0) != 0 ||
            written % ZstdBlocks.size != 0 ||
            length is! int ||
            length < 6 ||
            length > ZstdBlocks.size ||
            !ZstdBlocks.worthwhile(original, length)) {
          throw Rejected();
        }
        b.blocks = null;
        b.packed = _PackedBlock(length, original);
      case 'end-file'
          when _rtc &&
              b.receiving &&
              b.selected != null &&
              b.nextFile < b.jobs.length:
        final part = b.jobs[b.nextFile++];
        if (msg['file'] != part.file.id) throw Rejected();
        if (b.staged[part.file.id]!.written != part.file.size) throw Damaged();
        b.blocks = null;
        // Close the writer before advancing to the next file. Hash closed
        // files one at a time without blocking the ordered cancel marker.
        await _guard(b.staged[part.file.id]!.seal);
        if (_closing || b.stopping) return;
        final previous = b.verification;
        b.verification = _guard(() async {
          await previous;
          if (_closing || b.stopping) return;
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

  Future<void> _waitForWorkers() async {
    if (_active != 0) await (_idle ??= Completer<void>()).future;
  }

  Future<void> _guard(Future<void> Function() run) async {
    _active++;
    if (_active > _peak) _peak = _active;
    try {
      await run();
    } catch (e) {
      if (!cancelling ||
          (e is! Cancelled && e is! HttpException && e is! SocketException)) {
        _fail(e);
      }
    } finally {
      if (--_active == 0) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  Future<void> _completed(_SessionBatch b) async {
    if (_closing || b.stopping || ++b.finished != b.jobs.length) return;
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
    onStatusChanged?.call();
    await b.discard();
    await _control(b, 'saved', {'hash': _receipt(b.selected!)});
  }

  void _progress(_SessionBatch b, Offer file, int n) {
    if (_closing || b != _batch) throw Cancelled();
    if (b.stopping) return;
    b.bytes += n;
    final count = b.counts[file.id] = (b.counts[file.id] ?? 0) + n;
    onFileProgress?.call(file.id, count);
    report?.call(Phase.transferring, b.bytes);
    _touch(b);
  }

  void _touch(_SessionBatch b) {
    if (!b.stopping && b.watch.elapsed.inSeconds >= 5) {
      b.watch.reset();
      _deadline(const Duration(minutes: 2));
    }
  }

  Stream<List<int>> _source(_SessionBatch b, _Part part) async* {
    final source = b.sources[part.file.id]!;
    if (await source.length() != part.file.size) throw Damaged();
    var pos = part.start;
    await for (final chunk in source.openRead(part.start, part.end)) {
      if (_closing) return;
      if (b.stopping) {
        if (!_rtc) await b.peerStopped!.future;
        return;
      }
      pos += chunk.length;
      yield chunk;
    }
    if (pos != part.end) throw Damaged();
  }

  // Each approved file is sampled once, even when three workers start together.
  Future<bool> _compress(_SessionBatch b, Offer file) {
    if (!b.zstd) return Future.value(false);
    return b.probes.putIfAbsent(
      file.id,
      () => ZstdBlocks.shouldTry(b.sources[file.id]!.path, file.size),
    );
  }

  Stream<FileBlock> _outgoing(
    _SessionBatch b,
    _Part part,
    bool compress,
  ) async* {
    final blocks = FileBlocks(part.end - part.start);
    await for (final chunk in _source(b, part)) {
      if (!compress) {
        final data = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
        yield (data: data, original: data.length);
        continue;
      }
      for (final block in blocks.add(chunk)) {
        if (_closing || b.stopping) return;
        final encoded = await ZstdBlocks.encode(block.data);
        if (_closing || b.stopping) return;
        yield (data: encoded ?? block.data, original: block.original);
      }
    }
  }

  Future<void> _verify(_SessionBatch b, _Part part) async {
    if (b.stopping) return;
    final target = b.staged[part.file.id]!;
    if (++target.finished !=
        downloadRanges(part.file.size, parallel: !_rtc).length) {
      return;
    }
    if (b.bytes == b.total) {
      _deadline(const Duration(minutes: 5));
      report?.call(Phase.verifying, b.bytes);
    }
    final saved = await target.verify(() => _closing || b.stopping, b.publish);
    // Remember only verified saves for this session. Refresh the position of
    // a repeated digest and bound memory to one maximum-size batch.
    final hash = part.file.hash;
    _receivedHashes.remove(hash);
    _receivedHashes.add(hash);
    if (_receivedHashes.length > maxBatchFiles) {
      _receivedHashes.remove(_receivedHashes.first);
    }
    await onSaved?.call(part.file.id, saved);
  }

  // On LAN the scanner makes the requests regardless of file direction.
  // The host authenticates each one and claims its negotiated range once.
  void _startRequests(_SessionBatch b) {
    b.started = true;
    final client = _client ??= _newClient!();
    var next = 0;
    Future<void> worker() async {
      while (!_closing && !b.stopping && next < b.jobs.length) {
        final index = next++;
        final part = b.jobs[index];
        final (host, port) = _endpoint!;
        final url = Uri(
          scheme: 'https',
          host: host,
          port: port,
          path: '$_root/data/${b.id}/$index',
        );
        final req = await client.postUrl(url).timeout(_timeout);
        if (b.stopping || _closing) return;
        req.followRedirects = false;
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_access');
        req.headers.set('X-Start', part.start);
        if (b.receiving) {
          req.contentLength = 0;
        } else {
          await _write(b, part, req, req.headers);
        }
        if (b.stopping || _closing) return;
        final reply = await req.close().timeout(const Duration(minutes: 5));
        if (b.stopping) return;
        if (b.receiving) {
          if (reply.statusCode != 200 ||
              reply.headers.value('X-Start') != '${part.start}') {
            throw Damaged();
          }
          await _read(b, part, reply, reply.headers);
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
        (b.receiving
            ? !_validBody(b, part, request.headers)
            : request.contentLength != 0 ||
                  request.headers.value(_blockHeader) != null)) {
      res.statusCode = 403;
      await res.close();
      return;
    }
    if (b.stopping) {
      await b.peerStopped!.future;
      res.statusCode = 409;
      await res.close();
      return;
    }
    b.remaining.remove(index);
    await _guard(() async {
      res.persistentConnection = true;
      if (b.receiving) {
        await _read(b, part, request, request.headers);
        res.statusCode = 204;
      } else {
        res.headers.contentType = ContentType.binary;
        res.headers.set('X-Start', part.start);
        await _write(b, part, res, res.headers);
        if (b.stopping || _closing) return;
      }
      await res.close();
      await _completed(b);
    });
  }

  static const _blockHeader = 'X-UFT-Blocks';
  static const _blockVersion = 'zstd-v1';

  bool _validBody(_SessionBatch b, _Part part, HttpHeaders headers) {
    final format = headers.value(_blockHeader);
    if (format == null) {
      return headers.contentLength == part.end - part.start;
    }
    return b.zstd &&
        format == _blockVersion &&
        part.end > part.start &&
        headers.chunkedTransferEncoding &&
        headers.contentLength == -1;
  }

  Future<void> _write(
    _SessionBatch b,
    _Part part,
    IOSink sink,
    HttpHeaders headers,
  ) async {
    final compress = await _compress(b, part.file);
    if (_closing || b.stopping) return;
    if (compress) {
      headers.set(_blockHeader, _blockVersion);
      headers.chunkedTransferEncoding = true;
    } else {
      headers.contentLength = part.end - part.start;
    }
    Stream<Uint8List> body() async* {
      await for (final block in _outgoing(b, part, compress)) {
        if (_closing || b.stopping) return;
        if (compress) {
          final header = ByteData(4)..setUint32(0, block.data.length);
          yield header.buffer.asUint8List();
        }
        _progress(b, part.file, block.original);
        yield block.data;
      }
    }

    await sink.addStream(body());
  }

  Future<void> _store(
    _SessionBatch b,
    Offer file,
    int offset,
    FileBlock block,
  ) async {
    final data = block.data.length == block.original
        ? block.data
        : await ZstdBlocks.decode(block.data, block.original);
    if (_closing || b.stopping) return;
    await b.staged[file.id]!.write(offset, data);
    _progress(b, file, data.length);
  }

  Future<void> _read(
    _SessionBatch b,
    _Part part,
    Stream<List<int>> data,
    HttpHeaders headers,
  ) async {
    if (!_validBody(b, part, headers)) throw Damaged();
    final blocks = FileBlocks(
      part.end - part.start,
      framed: headers.value(_blockHeader) != null,
      receiving: true,
    );
    var offset = part.start;
    await for (final chunk in data.timeout(const Duration(seconds: 30))) {
      if (_closing) throw Cancelled();
      if (b.stopping) {
        await b.peerStopped!.future;
        throw Cancelled();
      }
      for (final block in blocks.add(chunk)) {
        await _store(b, part.file, offset, block);
        if (_closing || b.stopping) break;
        offset += block.original;
      }
      if (chunk.isNotEmpty) _touch(b);
    }
    if (b.stopping) return;
    if (!blocks.complete || offset != part.end) throw Damaged();
    await _verify(b, part);
  }

  // RTC already multiplexes on one encrypted channel. Limit data in flight
  // until the receiver acknowledges writes, including on slow mobile storage.
  static const _frameSize = 16 * 1024, _window = 512 * 1024;
  // Reserve credit in original bytes. An encoded block must fit as a whole
  // because its receiver cannot acknowledge a partial decode.
  Future<bool> _reserve(_SessionBatch b, Offer file, int count) async {
    while (!_closing &&
        !b.stopping &&
        b.bytes - b.acknowledged + count > _window) {
      b.credit = Completer<void>();
      await b.credit!.future.timeout(const Duration(seconds: 30));
    }
    if (_closing || b.stopping) return false;
    _progress(b, file, count);
    return !_closing && !b.stopping;
  }

  Future<void> _sendFrames(_SessionBatch b) async {
    for (final part in b.jobs) {
      if (_closing || b.stopping) return;
      final file = part.file;
      final compress = await _compress(b, file);
      if (_closing || b.stopping) return;
      await for (final block in _outgoing(b, part, compress)) {
        if (_closing || b.stopping) return;
        final data = block.data;
        final encoded = data.length != block.original;
        if (encoded) {
          if (!await _reserve(b, file, block.original)) return;
          await _control(b, 'zstd', {'file': file.id, 'length': data.length});
        }
        for (var offset = 0; offset < data.length; offset += _frameSize) {
          final end = (offset + _frameSize).clamp(0, data.length);
          if (!encoded && !await _reserve(b, file, end - offset)) return;
          if (_closing || b.stopping) return;
          await _send(Uint8List.sublistView(data, offset, end))
              .timeout(_timeout);
        }
      }
      if (b.stopping) return;
      await _control(b, 'end-file', {'file': part.file.id});
      await _completed(b);
    }
  }

  Future<void> _receiveFrame(Uint8List packet) async {
    final b = _batch;
    if (b != null &&
        b.stopping &&
        b.receiving &&
        packet.isNotEmpty &&
        packet.length <= _frameSize) {
      return;
    }
    if (b == null ||
        !b.receiving ||
        b.selected == null ||
        b.nextFile >= b.jobs.length ||
        packet.isEmpty ||
        packet.length > _frameSize) {
      throw Rejected();
    }
    final file = b.jobs[b.nextFile].file;
    final target = b.staged[file.id]!;
    final packed = b.packed;
    if (packed != null) {
      if (!packed.add(packet)) {
        _touch(b);
        return;
      }
      b.packed = null;
      await _store(b, file, target.written, (
        data: packed.data,
        original: packed.original,
      ));
    } else {
      final blocks = b.blocks ??= FileBlocks(
        file.size - target.written,
        receiving: true,
      );
      for (final block in blocks.add(packet)) {
        await _store(b, file, target.written, block);
        if (_closing || b.stopping) return;
      }
    }
    // A short raw read can leave less than one frame of window space before
    // the next group fills. Release prior writes early, never buffered bytes.
    final written = b.bytes - b.acknowledged;
    final outstanding = written + (b.blocks?.buffered ?? 0);
    if (written >= _window ~/ 2 ||
        (written > 0 && outstanding > _window - _frameSize)) {
      b.acknowledged = b.bytes;
      await _control(b, 'credit', {'bytes': b.bytes});
    }
  }
}

class _PackedBlock {
  _PackedBlock(int length, this.original) : data = Uint8List(length);
  final int original;
  final Uint8List data;
  int offset = 0;
  bool add(Uint8List packet) {
    if (packet.length > data.length - offset) throw Rejected();
    data.setRange(offset, offset + packet.length, packet);
    offset += packet.length;
    return offset == data.length;
  }
}

class _SessionBatch {
  _SessionBatch(this.id, {required this.receiving});
  final String id;
  final bool receiving;
  final sources = <String, File>{};
  final probes = <String, Future<bool>>{};
  final staged = <String, _Incoming>{};
  late final PublishFile publish;
  final counts = <String, int>{};
  final remaining = <int, _Part>{};
  final watch = Stopwatch()..start();
  List<Offer> files = const [];
  List<Offer>? selected;
  List<_Part> jobs = const [];
  Directory? folder;
  int bytes = 0, finished = 0, acknowledged = 0;
  int nextFile = 0;
  Future<void>? verification;
  bool started = false, sent = false, receipt = false;
  bool supportsCancel = false;
  bool zstd = false;
  _PackedBlock? packed;
  FileBlocks? blocks;
  Completer<void>? peerStopped;
  bool get stopping => peerStopped != null;
  Completer<void>? credit;
  void wakeWorkers() {
    credit?.complete();
    credit = null;
    if (peerStopped?.isCompleted == false) peerStopped!.complete();
  }

  late final int total = selected!.fold<int>(0, (n, file) => n + file.size);

  Future<void> stage(Directory parent) async {
    folder = await _stageIncoming(parent, selected!, staged);
  }

  Future<void> discard() => _discardIncoming(folder, staged.values);
}

Map<String, Object> _manifest(List<Offer> files) => {
  for (final file in files)
    file.id: {'fileName': file.name, 'size': file.size, 'hash': file.hash},
};
