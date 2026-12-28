import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'device_name.dart';
import 'discovery.dart';
import 'invitation.dart';
import 'lan.dart';
import 'qr_image.dart';

enum Stage {
  home,
  paired,
  waiting,
  ready,
  preparing,
  connecting,
  review,
  transferring,
  verifying,
  complete,
  stopped,
}

const hotspot =
    'Connect both devices to the same Wi-Fi, or turn on a hotspot on one and join it from the other. Scan the new code when it appears.';
const fresh = 'Ask the sender for a new QR code.';
String describe(Object problem) => switch (problem) {
  Expired() ||
  Rejected() => 'This invitation expired or was already used. $fresh',
  IdentityMismatch() =>
    'We couldn’t verify this device. Scan a fresh code from the sender.',
  Unreachable() => hotspot,
  BatchUnsupported() => 'This peer supports one file per transfer. Choose one file or update both apps.',
  Damaged() => 'The file changed or failed verification. Start again with the original file.',
  FileSystemException() => 'Couldn’t read or save the file. Check permission and free space, then try again.',
  FormatException() =>
    'Choose a valid transfer QR or a file with a supported name.',
  SocketException() ||
  HttpException() ||
  TimeoutException() => 'The connection closed. $hotspot',
  _ => 'Couldn’t finish the transfer. Try again with a new code.',
};

class TransferItem {
  TransferItem(this.name, this.size) : id = null, contentHash = null;
  TransferItem.fromOffer(Offer offer)
    : name = offer.name,
      size = offer.size,
      id = offer.id,
      contentHash = offer.hash;
  final String name;
  final int size;
  final String? id, contentHash;
  bool selected = true;
  int bytes = 0;
  File? saved;
}

class TransferModel extends ChangeNotifier {
  TransferModel({
    this.addresses = localAddresses,
    this.clock = DateTime.now,
    this.discovery,
    this.names,
  }) {
    discovery?.onChanged = _discoveryChanged;
  }
  final WifiDiscovery? discovery;
  final DeviceNames? names;
  late final _nameReady = names?.load();
  String? get deviceName => names?.value;
  String? get peerName => _session?.peerName;
  String? selectedPeer;

  Future<void> renameDevice(String value) async {
    if (!_advertising || names == null) return;
    await _nameReady;
    await names!.save(value);
    if (_advertising && hasListeners) unawaited(refresh());
  }

  String? comparison, requester;
  Completer<bool>? _decision;
  bool _background = false, _discoveryPaused = false, _checking = false;
  final _sinceRequest = Stopwatch();

  void _discoveryChanged() {
    if (discovery?.state != DiscoveryState.listening) answerPairing(false);
    if (_advertising) notifyListeners();
  }

  void _updateDiscovery() {
    final host = _sender;
    if (_advertising &&
        host != null &&
        qr != null &&
        !_background &&
        !_discoveryPaused) {
      discovery?.start(host.invite);
    } else {
      _stopDiscovery();
    }
  }

  void _stopDiscovery() {
    answerPairing(false);
    comparison = requester = selectedPeer = null;
    discovery?.stop();
  }

  void pauseDiscovery(bool value) {
    _discoveryPaused = value;
    _updateDiscovery();
  }

  Future<bool> _incoming(
    int gen,
    String local,
    String remote,
    String platform,
    String code,
    String? name,
  ) async {
    final service = discovery;
    bool available() =>
        gen == _generation &&
        _advertising &&
        !_background &&
        !_discoveryPaused &&
        !_checking &&
        qr != null;
    if (service == null ||
        !available() ||
        _decision != null ||
        (_sinceRequest.isRunning && _sinceRequest.elapsed.inSeconds < 3) ||
        !await service.allows(local, remote) ||
        !available()) {
      return false;
    }
    _sinceRequest
      ..reset()
      ..start();
    final decision = _decision = Completer<bool>();
    comparison = code;
    requester = name ?? WifiPeer.platforms[platform];
    notifyListeners();
    try {
      final approved = await decision.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => false,
      );
      if (!approved ||
          !available() ||
          !await service.allows(local, remote) ||
          !available()) {
        return false;
      }
      pair = code;
      return true;
    } finally {
      if (_decision == decision) {
        _decision = null;
        comparison = requester = null;
        if (gen == _generation && _advertising) notifyListeners();
      }
    }
  }

  void answerPairing(bool allow) {
    final decision = _decision;
    if (decision != null && !decision.isCompleted) decision.complete(allow);
  }

  Future<void> connectNearby(WifiPeer device) async {
    final service = discovery;
    if (!_advertising ||
        service == null ||
        _checking ||
        _decision != null ||
        _discoveryPaused ||
        _background) {
      return;
    }
    final current = _generation;
    _checking = true;
    String? local;
    try {
      local = await service.check(device);
    } catch (_) {
      // A disappearing interface invalidates the entry.
    } finally {
      _checking = false;
    }
    if (current != _generation ||
        !_advertising ||
        _background ||
        _discoveryPaused) {
      return;
    }
    if (local == null) {
      unawaited(refresh());
      return;
    }
    final gen = ++_generation;
    _stopDiscovery();
    final old = _sender;
    _sender = null;
    _timer?.cancel();
    qr = null;
    pair = '';
    final peer = _receiver = LanReceiver();
    _set(Stage.connecting);
    try {
      await old?.cancel();
      if (gen != _generation) return;
      final session = await peer.pairNearby(
        device.endpoint,
        device.pin,
        local,
        deviceName: deviceName,
        peerName: device.name,
        onCode: (code) {
          if (gen != _generation) return;
          selectedPeer = device.label;
          comparison = code;
          notifyListeners();
        },
      );
      _attach(session, gen, comparison ?? '');
    } catch (error) {
      if (gen != _generation) return;
      _receiver = null;
      comparison = null;
      fail(
        error,
        message: error is Rejected || error is TimeoutException
            ? 'Pairing was declined or timed out. Try again from the device list.'
            : null,
      );
    }
  }

  final Addresses addresses;
  final DateTime Function() clock;
  StreamSubscription<void>? _changes;
  Timer? _debounce;
  FileSession? _session;
  bool get paired => _session != null;
  bool get canRetry =>
      stage == Stage.stopped && paired && sending && sources.isNotEmpty;

  void recordLifecycle(AppLifecycleState state) {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (state == AppLifecycleState.inactive) return;
    final background = state != AppLifecycleState.resumed;
    if (_background == background) return;
    _background = background;
    _updateDiscovery();
  }

  bool get _advertising =>
      stage == Stage.home && _session == null && _sender?.claimed != true;

  void start(Stream<void> changes) {
    _changes = changes.listen(
      (_) {
        if (!_advertising) return;
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 150), () {
          if (_advertising) unawaited(refresh());
        });
      },
      onError: (Object _) {
        /* Interface polling stays active. */
      },
    );
    unawaited(refresh());
  }

  bool sending = true;
  Stage stage = Stage.home;
  List<File> sources = const [];
  List<TransferItem> items = const [];
  Map<String, TransferItem> _byId = const {};
  Iterable<TransferItem> get selected => items.where((item) => item.selected);
  bool receivedBefore(TransferItem item) {
    final hash = item.contentHash;
    return stage == Stage.review &&
        !sending &&
        hash != null &&
        _session?.hasReceived(hash) == true;
  }

  List<File> get savedFiles =>
      items.map((item) => item.saved).nonNulls.toList();
  File? get saved => savedFiles.firstOrNull;
  String get name => items.isEmpty
      ? ''
      : items.length == 1
      ? items.single.name
      : '${selected.length} of ${items.length} files';
  String note = '', pair = '';
  // A disconnected transfer must not keep an offer or retry alive. Retain
  // only the explanation and any already verified files until the next pair.
  ({String message, List<File> files})? lastStop;
  int size = 0, bytes = 0;
  double speed = 0;
  Uint8List? qr;
  DateTime? get qrExpiresAt => qr == null ? null : _sender?.invite.expires;

  /// Check the exact image the user tapped, including after a native dialog.
  Future<bool> canShareQr(Uint8List image) async {
    final host = _sender;
    bool current() =>
        _advertising &&
        comparison == null &&
        identical(image, qr) &&
        identical(host, _sender) &&
        _debounce?.isActive != true;
    return host != null &&
        current() &&
        await host.checkInvitation() &&
        current() &&
        host.invite.expires.isAfter(clock());
  }

  LanSender? _sender;
  LanReceiver? _receiver;
  Timer? _timer;
  int _generation = 0;
  final _elapsed = Stopwatch();
  int _lastUpdate = 0;

  void _set(Stage next) {
    stage = next;
    if (next != Stage.home) lastStop = null;
    notifyListeners();
  }

  void _clear() {
    sending = true;
    sources = const [];
    items = const [];
    _byId = const {};
    note = '';
    size = bytes = 0;
    speed = 0;
  }

  void reset() {
    if (_session != null || _sender?.claimed == true) {
      _clear();
      _set(Stage.paired);
    } else {
      _returnHome();
    }
  }

  void _returnHome([String? message]) {
    lastStop = message == null ? null : (message: message, files: savedFiles);
    stage = Stage.home;
    // refresh clears the old batch and notifies home before its first await.
    unawaited(refresh());
  }

  void _selection(List<Offer> accepted) {
    final copies = {for (final offer in accepted) (offer.hash, offer.id)};
    for (final item in items) {
      item.selected = copies.contains((item.contentHash, item.id));
    }
    _updateSize();
  }

  void _attach(FileSession session, int gen, String label) {
    if (gen != _generation) {
      unawaited(session.close());
      return;
    }
    _timer?.cancel();
    _stopDiscovery();
    _session = session;
    _receiver = null;
    qr = null;
    _clear();
    pair = label;
    session.onOffer = (files) {
      if (_session != session) return;
      _clear();
      sending = false;
      _showOffers(files);
      _set(Stage.review);
    };
    session.onSelected = (files) {
      if (_session == session) _selection(files);
    };
    session.onFileProgress = (id, count) {
      if (_session == session) _byId[id]?.bytes = count;
    };
    session.report = (state, count) {
      if (_session != session) return;
      if (state == Phase.review) _showOffers(session.files);
      _progress(state, count);
    };
    session.onSaved = (id, file) {
      if (_session != session) return;
      _byId[id]?.saved = file;
      notifyListeners();
    };
    session.onResult = (result) {
      if (_session != session) return;
      if (result == Outcome.completed) {
        note = sending
            ? 'The other device verified and saved ${selected.length == 1 ? "the file" : "${selected.length} files"}.'
            : 'Length and SHA-256 verified.';
        _set(Stage.complete);
      } else if (result == Outcome.expired) {
        note = 'The offer expired after one minute. You’re still paired.';
        _set(Stage.stopped);
      } else if (result == Outcome.cancelled) {
        note = sending
            ? 'You cancelled the offer.'
            : 'The sender cancelled the offer.';
        _set(Stage.stopped);
      } else {
        note = sending
            ? 'The other device declined the transfer.'
            : 'Transfer declined.';
        _set(Stage.stopped);
      }
    };
    session.onDisconnect = (error) {
      if (_session != session) return;
      _session = null;
      _sender = null;
      _generation++;
      if (stage == Stage.complete ||
          (!sending &&
              savedFiles.isNotEmpty &&
              savedFiles.length == selected.length)) {
        if (stage != Stage.complete) {
          note = 'Verified and saved. Confirmation was interrupted.';
        }
        _set(Stage.complete);
        return;
      }
      _returnHome(switch (error) {
        Cancelled() => 'The other device disconnected.',
        TimeoutException() => 'The transfer timed out. Reconnect to try again.',
        _ => describe(error),
      });
    };
    _set(Stage.paired);
  }

  /// Both transports enter the same UI after authenticating the peer.
  Future<void> attachChannel(FileSession session, String label) async {
    if (!session.webRtc || stage != Stage.home || _sender?.claimed == true) {
      throw Rejected();
    }
    final gen = ++_generation;
    _timer?.cancel();
    final old = _sender;
    _sender = null;
    await old?.cancel();
    _attach(session, gen, label);
  }

  Future<void> selectFiles(List<File> files) async {
    if (files.isEmpty ||
        stage != Stage.paired ||
        (!paired && _sender?.claimed != true)) {
      return;
    }
    if (files.length > maxBatchFiles) {
      _selectionError(
        const FormatException(),
        message: 'Choose up to $maxBatchFiles files at once.',
      );
      return;
    }
    final gen = _generation;
    try {
      final picked = <TransferItem>[];
      for (final file in files) {
        final name = p.basename(file.path);
        if (!validName(name)) throw const FormatException();
        picked.add(TransferItem(name, await file.length()));
        if (gen != _generation || stage != Stage.paired) return;
      }
      sending = true;
      sources = List.unmodifiable(files);
      items = picked;
      _updateSize();
      _set(Stage.ready);
    } catch (e) {
      if (gen == _generation && stage == Stage.paired) _selectionError(e);
    }
  }

  void _selectionError(Object error, {String? message}) {
    if (!paired) {
      fail(error, message: message);
      return;
    }
    note = message ?? describe(error);
    _set(Stage.stopped);
  }

  void _showOffers(List<Offer> offers) {
    _byId = {for (final o in offers) o.id: TransferItem.fromOffer(o)};
    items = _byId.values.toList();
    _updateSize();
  }

  void _updateSize() {
    size = selected.fold(0, (n, item) => n + item.size);
  }

  void choose(TransferItem item, bool value) {
    if (sending || stage != Stage.review) return;
    item.selected = value;
    _updateSize();
    notifyListeners();
  }

  void fail(Object error, {String? message}) {
    _generation++;
    unawaited(_session?.close());
    _session = null;
    unawaited(_sender?.cancel());
    _sender = null;
    unawaited(_receiver?.cancel());
    _receiver = null;
    qr = null;
    _timer?.cancel();
    _returnHome(message ?? describe(error));
  }

  void _progress(Phase state, int count) {
    final next = switch (state) {
      Phase.preparing => Stage.preparing,
      Phase.review => Stage.review,
      Phase.transferring => Stage.transferring,
      Phase.verifying => Stage.verifying,
    };
    if (next != stage) {
      _elapsed
        ..reset()
        ..start();
      _lastUpdate = 0;
    }
    bytes = count;
    final ms = _elapsed.elapsedMilliseconds;
    if (next == stage && count != size && ms - _lastUpdate < 100) return;
    if (next == Stage.transferring && ms > 0) speed = count * 1000 / ms;
    _lastUpdate = ms;
    _set(next);
  }

  Future<void> refresh() async {
    if (!_advertising) return;
    _stopDiscovery();
    final gen = ++_generation;
    _timer?.cancel();
    final old = _sender;
    _sender = null;
    // Keep the hotspot prompt steady during the periodic offline check.
    final offline = note == hotspot;
    pair = '';
    qr = null;
    _clear();
    if (offline) note = hotspot;
    _set(Stage.home);
    try {
      await old?.cancel();
      await _nameReady;
      if (gen != _generation) return;
      final host = await LanSender.listen(
        deviceName: deviceName,
        addresses: addresses,
        clock: clock,
        stopped: () => gen != _generation,
        onSession: (session) => _attach(session, gen, pair),
        onNearby: discovery == null
            ? null
            : (local, remote, platform, code, name) =>
                  _incoming(gen, local, remote, platform, code, name),
        onPaired: () {
          if (gen != _generation) return;
          _timer?.cancel();
          _stopDiscovery();
          qr = null;
          _set(Stage.paired);
        },
        onSelected: (accepted) {
          if (gen == _generation) _selection(accepted);
        },
        onFileProgress: (id, count) {
          if (gen == _generation) _byId[id]?.bytes = count;
        },
        report: (state, value) {
          if (gen == _generation) _progress(state, value);
        },
      );
      if (gen != _generation) {
        await host.cancel();
        return;
      }
      _sender = host;
      note = '';
      pair = host.invite.id.substring(0, 6);
      final png = await compute(renderCode, host.invite.encode());
      // The network can disappear while generating the certificate or QR.
      final current = await host.checkInvitation();
      if (gen != _generation) return;
      if (current && !host.claimed) {
        qr = png;
        _updateDiscovery();
        notifyListeners();
      }
      final result = await host.done;
      if (gen != _generation) return;
      _sender = null;
      _timer?.cancel();
      qr = null;
      if (result == Outcome.networkChanged || result == Outcome.expired) {
        unawaited(refresh());
        return;
      }
      final noun = selected.length == 1
          ? 'the file'
          : '${selected.length} files';
      note = switch (result) {
        Outcome.completed => 'The receiver verified and saved $noun.',
        Outcome.declined => 'The receiver declined the transfer.',
        Outcome.cancelled => 'The receiver cancelled the transfer.',
        _ => 'The session ended without a confirmed save. Try again.',
      };
      if (result == Outcome.completed) {
        _set(Stage.complete);
      } else {
        _returnHome(note);
      }
    } catch (e) {
      if (gen != _generation) return;
      if (stage != Stage.home) {
        fail(e);
        return;
      }
      // A failed listener or QR encoder is already on home. Do not recurse
      // through fail() and immediately start the same failing setup again.
      unawaited(_sender?.cancel());
      _sender = null;
      note = e is Unreachable || e is SocketException
          ? hotspot
          : 'Couldn’t prepare a QR code. Retrying automatically.';
      notifyListeners();
      _timer = Timer(const Duration(seconds: 3), () {
        if (gen == _generation) unawaited(refresh());
      });
    }
  }

  Future<void> send() async {
    final session = _session;
    final host = _sender;
    if ((!canRetry && stage != Stage.ready) ||
        (session == null && host?.claimed != true)) {
      return;
    }
    final gen = _generation;
    note = '';
    bytes = 0;
    _set(Stage.preparing);
    try {
      if (session != null) {
        await session.offer(sources);
        return;
      }
      await host!.shareFiles(sources);
      if (gen != _generation) return;
      _showOffers(host.offers);
      _set(Stage.review);
    } catch (e) {
      if (gen != _generation) return;
      if (session != null && stage == Stage.preparing) {
        _selectionError(e);
      } else {
        fail(e);
      }
    }
  }

  Future<void> receive(String code) async {
    if (!_advertising) return;
    _stopDiscovery();
    final gen = ++_generation;
    sending = false;
    _timer?.cancel();
    qr = null;
    final old = _sender;
    _sender = null;
    _set(Stage.connecting);
    try {
      await old?.cancel();
      if (gen != _generation) return;
      final invite = Invitation.parse(code, clock());
      final peer = _receiver = LanReceiver();
      if (invite.session) {
        final session = await peer.pair(invite, deviceName: deviceName);
        _attach(session, gen, invite.id.substring(0, 6));
        return;
      }
      final offers = await peer.connectFiles(
        invite,
        onWaiting: () {
          if (gen != _generation) return;
          pair = invite.id.substring(0, 6);
          _set(Stage.waiting);
        },
      );
      if (gen != _generation) {
        await peer.cancel();
        return;
      }
      _showOffers(offers);
      pair = invite.id.substring(0, 6);
      _set(Stage.review);
      // Older peers use a single-use connection and periodic status checks.
      const poll = Duration(seconds: 4);
      _timer = Timer.periodic(poll, (timer) async {
        if (poll * timer.tick >= approvalTimeout) {
          unawaited(peer.cancel());
          _receiver = null;
          fail(
            Expired(),
            message:
                'The offer expired after one minute. Pair again to continue.',
          );
          return;
        }
        try {
          await peer.checkActive();
        } catch (_) {
          if (gen == _generation && stage == Stage.review) {
            unawaited(peer.cancel());
            _receiver = null;
            fail(Rejected());
          }
        }
      });
    } catch (e) {
      if (gen == _generation) {
        _receiver = null;
        fail(e);
      }
    }
  }

  Future<void> accept(Directory folder) async {
    if (stage != Stage.review || sending || selected.isEmpty) return;
    _timer?.cancel();
    final gen = _generation;
    _progress(Phase.transferring, 0);
    try {
      if (_session != null) {
        await _session!.accept(
          folder,
          selected.map((item) => item.id!).toSet(),
        );
        return;
      }
      await _receiver!.acceptFiles(
        folder,
        selected: selected.map((item) => item.id!).toSet(),
        onFileProgress: (id, count) {
          if (gen == _generation) _byId[id]?.bytes = count;
        },
        onSaved: (id, file) {
          if (gen == _generation) {
            _byId[id]?.saved = file;
            notifyListeners();
          }
        },
        onProgress: (count) {
          if (gen == _generation) _progress(Phase.transferring, count);
        },
        onVerifying: () {
          if (gen == _generation) _progress(Phase.verifying, size);
        },
      );
      if (gen != _generation) return;
      _receiver = null;
      note = 'Length and SHA-256 verified.';
      _set(Stage.complete);
    } catch (e) {
      if (gen != _generation) return;
      _receiver = null;
      if (e is ReceiptLost) {
        note = 'Verified and saved. The sender didn’t receive confirmation.';
        _set(Stage.complete);
      } else {
        fail(e);
      }
    }
  }

  Future<void> stop({bool decline = false}) async {
    if (comparison != null && stage == Stage.connecting) {
      final peer = _receiver;
      _receiver = null;
      comparison = null;
      reset();
      await peer?.cancel();
      return;
    }
    final session = _session;
    if (session != null &&
        (stage == Stage.review || stage == Stage.preparing)) {
      try {
        if (decline && session.incoming) {
          await session.decline();
        } else if (sending && !decline) {
          await session.withdraw();
        }
      } catch (e) {
        if (_session == session) fail(e);
      }
      return;
    }
    if (session != null && stage == Stage.ready) {
      reset();
      return;
    }
    if (stage == Stage.home ||
        stage == Stage.stopped ||
        stage == Stage.complete) {
      return;
    }
    final leaving = stage == Stage.paired;
    _session = null;
    _timer?.cancel();
    final peer = _receiver;
    final host = _sender;
    _receiver = null;
    _sender = null;
    _returnHome(
      leaving
          ? null
          : decline
          ? 'Transfer declined.'
          : 'Transfer cancelled.',
    );
    final gen = _generation;
    try {
      await session?.close();
      await host?.cancel();
      if (decline) {
        await peer?.decline();
      } else {
        await peer?.cancel();
      }
    } catch (_) {
      if (gen == _generation) {
        lastStop = (
          message: 'Stopped locally. The other device may still be waiting.',
          files: lastStop?.files ?? const [],
        );
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    discovery?.onChanged = null;
    _stopDiscovery();
    _debounce?.cancel();
    unawaited(_session?.close());
    unawaited(_changes?.cancel());
    _timer?.cancel();
    unawaited(_sender?.cancel());
    unawaited(_receiver?.cancel());
    super.dispose();
  }
}
