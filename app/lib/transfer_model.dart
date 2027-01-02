import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'device_name.dart';
import 'discovery.dart';
import 'file_selection.dart';
import 'internet.dart';
import 'invitation.dart';
import 'lan.dart';
import 'qr_image.dart';

enum Stage {
  home,
  paired,
  staging,
  waiting,
  ready,
  offering,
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
  SignalingUnavailable() =>
    'The pairing service is unavailable. Try again or use the same Wi-Fi.',
  DirectConnectionFailed() => 'Couldn’t connect directly. Try another network or join the same Wi-Fi hotspot and scan again.',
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
  TransferItem(this.name, this.size, {this.knownSize = true})
    : id = null,
      contentHash = null;
  TransferItem.fromOffer(Offer offer)
    : name = offer.name,
      size = offer.size,
      knownSize = true,
      id = offer.id,
      contentHash = offer.hash;
  final String name;
  final int size;
  final bool knownSize;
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
    this.openRoom,
    this.names,
    this.publish = commitFile,
  }) {
    discovery?.onChanged = _discoveryChanged;
  }
  final WifiDiscovery? discovery;
  final PublishFile publish;
  final OpenRoom? openRoom;
  PairingRoom? _room;
  Invitation? _online;
  Timer? _retryRoom;
  bool get internetReady => _online != null && qr != null;
  bool get internetOnly => internetReady && _sender == null;
  bool get webRtc => _session?.webRtc == true;

  void _dropRoom() {
    _retryRoom?.cancel();
    _online = null;
    final room = _room;
    _room = null;
    unawaited(room?.close());
  }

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
    _dropRoom();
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
  bool get cancelling => _session?.cancelling == true;
  bool get confirming => _session?.confirming == true;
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
        // An expiry or a new pairing can supersede the delayed restart.
        // Retire only the message that belongs to the previous network.
        if (lastStop?.message.isNotEmpty == true) {
          _clearStopMessage();
          notifyListeners();
        }
        _debounce?.cancel();
        final gen = _generation;
        _debounce = Timer(const Duration(milliseconds: 150), () {
          if (_advertising && gen == _generation) {
            unawaited(refresh());
          }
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
  PickProgress? _picker;
  bool get choosingFiles => _picker != null;
  bool get knownSize =>
      stage != Stage.staging ||
      (items.isNotEmpty && items.every((item) => item.knownSize));
  FileSelection? _selectionFiles;
  Future<Map<File, PreparedHash>>? _preparation;
  List<TransferItem> items = const [];
  Map<String, TransferItem> _byId = const {};
  Iterable<TransferItem> get selected => items.where((item) => item.selected);
  List<TransferItem>? _accepting;

  List<File> get savedFiles =>
      items.map((item) => item.saved).nonNulls.toList();
  File? get saved => savedFiles.firstOrNull;
  String get name => items.isEmpty
      ? ''
      : items.length == 1
      ? items.single.name
      : '${selected.length} of ${items.length} files';
  String note = '', pair = '';
  // A network change retires the explanation, but verified files remain
  // accessible until the next pairing attempt.
  ({String message, List<File> files})? lastStop;

  void _clearStopMessage() {
    final stop = lastStop;
    if (stop == null) return;
    lastStop = stop.files.isEmpty ? null : (message: '', files: stop.files);
  }

  int size = 0, bytes = 0;
  double speed = 0;
  Uint8List? qr;
  DateTime? get qrExpiresAt =>
      qr == null ? null : (_online ?? _sender?.invite)?.expires;

  String? get joiningCode => qrExpiresAt?.isAfter(clock()) == true
      ? _online?.room?.hostCode?.display
      : null;

  void _publishQr(Uint8List? image, JoinCode? code) {
    qr = image;
    final host = _sender;
    if (host != null) {
      host.joiningCode = code;
      discovery?.codeTag = code?.tag(host.invite.pin);
    }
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
    _accepting = null;
    sending = true;
    _releaseSelection();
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
    _dropRoom();
    _timer?.cancel();
    _stopDiscovery();
    _session = session;
    _receiver = null;
    qr = null;
    _clear();
    pair = label;
    session.onStatusChanged = () {
      if (_session == session) notifyListeners();
    };
    session.onOffer = (files) {
      if (_session != session) return;
      _clear();
      sending = false;
      _review(files);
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
      _preparation = null;
      if (result == Outcome.completed) {
        _releaseSelection();
        note = sending
            ? 'The other device verified and saved ${selected.length == 1 ? "the file" : "${selected.length} files"}.'
            : 'Length and SHA-256 verified.';
        _set(Stage.complete);
      } else if (result == Outcome.expired) {
        note = 'The offer expired after one minute. You’re still paired.';
        _set(Stage.stopped);
      } else if (result == Outcome.cancelled) {
        note = stage == Stage.transferring || stage == Stage.verifying
            ? 'Transfer cancelled. You’re still paired.'
            : sending
            ? 'You cancelled the offer.'
            : 'The sender cancelled the offer.';
        _set(Stage.stopped);
      } else {
        note = sending ? 'No files were accepted.' : 'Transfer declined.';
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

  void _releaseSelection() {
    _picker?.cancel();
    _picker = null;
    final pending = _preparation;
    _preparation = null;
    final selection = _selectionFiles;
    _selectionFiles = null;
    // Let a cancelled background read close its handle before removing the
    // picker's private folder. Windows rejects deletion of an open file.
    if (selection != null) {
      unawaited(
        pending?.whenComplete(selection.release) ?? selection.release(),
      );
    }
  }

  Future<void> chooseFiles(PickFiles pick) async {
    if (_picker != null || stage != Stage.paired) return;
    final gen = _generation;
    final session = _session;
    late final PickProgress progress;
    bool current() =>
        gen == _generation &&
        _session == session &&
        _picker == progress &&
        (stage == Stage.paired || stage == Stage.staging);
    progress = PickProgress(
      (files) {
        if (!current()) return;
        items = [
          for (final doc in files)
            TransferItem(doc.name, doc.size ?? 0, knownSize: doc.size != null),
        ];
        bytes = 0;
        _updateSize();
        _set(Stage.staging);
      },
      (count) {
        if (!current() || stage != Stage.staging || count <= bytes) return;
        bytes = count;
        notifyListeners();
      },
    );
    _picker = progress;
    notifyListeners();
    if (kDebugMode) {
      debugPrint('UFT picker opened ${webRtc ? "WebRTC" : "LAN"}');
    }
    FileSelection? selection;
    try {
      selection = await pick(progress: progress);
      if (!current()) {
        if (kDebugMode) debugPrint('UFT picker discarded');
        return;
      }
      if (selection.files.isEmpty) {
        if (kDebugMode) debugPrint('UFT picker cancelled');
        if (stage == Stage.staging) reset();
        return;
      }
      await _selectFiles(selection.files, selection);
      if (gen == _generation && _session == session && stage == Stage.ready) {
        if (selection.staged.isEmpty) {
          final files = sources;
          // Publish the task before its first cancellation check. Withdrawing
          // an offer invalidates this pass even if Send is retried immediately.
          late final Future<Map<File, PreparedHash>> task;
          task = Future.microtask(
            () => prepareSelection(
              files,
              () =>
                  !identical(_preparation, task) ||
                  (stage != Stage.ready && stage != Stage.preparing),
              (count) {
                if (stage == Stage.preparing) _progress(Phase.preparing, count);
              },
            ),
          );
          _preparation = task;
        }
        if (kDebugMode) debugPrint('UFT picker ready');
      }
    } catch (_) {
      if (!current()) return;
      if (stage == Stage.staging) reset();
      if (kDebugMode) debugPrint('UFT picker failed');
      rethrow;
    } finally {
      if (_picker == progress) {
        _picker = null;
        if (stage == Stage.paired) notifyListeners();
      }
      if (_selectionFiles != selection) await selection?.release();
    }
  }

  Future<void> selectFiles(List<File> files) => _selectFiles(files, null);

  Future<void> _selectFiles(List<File> files, FileSelection? selection) async {
    if (files.isEmpty ||
        (selection == null && _picker != null) ||
        (stage != Stage.paired && stage != Stage.staging) ||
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
    final initial = stage;
    final picker = _picker;
    bool current() =>
        gen == _generation && stage == initial && _picker == picker;
    try {
      final picked = <TransferItem>[];
      for (final file in files) {
        final name = p.basename(file.path);
        if (!validName(name)) throw const FormatException();
        picked.add(TransferItem(name, await file.length()));
        if (!current()) return;
      }
      sending = true;
      bytes = 0;
      _selectionFiles = selection;
      sources = List.unmodifiable(files);
      items = picked;
      _updateSize();
      _set(Stage.ready);
    } catch (e) {
      if (current()) _selectionError(e);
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

  void _review(List<Offer> offers) {
    note = '';
    _showOffers(offers);
    _set(Stage.review);
  }

  void _updateSize() {
    size = selected.fold(0, (n, item) => n + item.size);
  }

  void choose(TransferItem item, bool value) {
    if (sending ||
        stage != Stage.review ||
        identical(_accepting, items) ||
        !items.contains(item)) {
      return;
    }
    item.selected = value;
    _updateSize();
    notifyListeners();
  }

  void fail(Object error, {String? message}) {
    _generation++;
    _dropRoom();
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

  Future<void> refresh({bool networkChanged = false}) async {
    if (!_advertising) return;
    _debounce?.cancel();
    if (networkChanged) _clearStopMessage();
    _stopDiscovery();
    _dropRoom();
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
          _dropRoom();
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
      // A pending network refresh will close this listener. Don't display
      // a code that can expire while the other device is scanning it.
      if (current && !host.claimed && _debounce?.isActive != true) {
        // Expiry can win the race with the address poll. Compare hosts,
        // ignoring the ephemeral ports that change on every renewal.
        if (offline ||
            old != null &&
                !setEquals(
                  old.invite.endpoints.map((e) => e.$1).toSet(),
                  host.invite.endpoints.map((e) => e.$1).toSet(),
                )) {
          _clearStopMessage();
        }
        _publishQr(png, null);
        _updateDiscovery();
        notifyListeners();
        if (openRoom != null) unawaited(_advertiseInternet(gen, host, png));
      }
      final result = await host.done;
      if (gen != _generation) return;
      if (result == Outcome.networkChanged || result == Outcome.expired) {
        unawaited(refresh(networkChanged: result == Outcome.networkChanged));
        return;
      }
      _sender = null;
      _timer?.cancel();
      qr = null;
      final noun = selected.length == 1
          ? 'the file'
          : '${selected.length} files';
      note = switch (result) {
        Outcome.completed => 'The receiver verified and saved $noun.',
        Outcome.declined => 'No files were accepted.',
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
      if (old != null && note == hotspot) _clearStopMessage();
      notifyListeners();
      if (openRoom != null) {
        unawaited(_advertiseInternet(gen, null, null, recovering: offline));
        return;
      }
      _timer = Timer(const Duration(seconds: 3), () {
        if (gen == _generation) unawaited(refresh());
      });
    }
  }

  // LAN publishes independently. An online room upgrades that same QR,
  // preserving the LAN capability and its original expiry.
  Future<void> _advertiseInternet(
    int gen,
    LanSender? lan,
    Uint8List? localQr, {
    bool recovering = false,
  }) async {
    bool available() =>
        gen == _generation && _advertising && identical(lan, _sender);
    if (!available()) return;
    final start = clock();
    PairingRoom? room;
    try {
      room = await openRoom!(null);
      if (!available()) {
        await room.close();
        return;
      }
      _room = room;
      final invite =
          (lan?.invite ??
                  Invitation.issue(
                    [],
                    [],
                    start,
                    session: true,
                    deviceName: deviceName,
                  ))
              .withRoom(room.ticket);
      final image = await compute(renderCode, invite.encode());
      if (lan != null && !await lan.checkInvitation()) return;
      if (!available()) return;
      if (_debounce?.isActive == true) {
        _dropRoom();
        return;
      }
      if (recovering) _clearStopMessage();
      _online = invite;
      _publishQr(image, room.ticket.hostCode);
      pair = invite.id.substring(0, 6);
      note = '';
      notifyListeners();
      if (lan == null) {
        _timer = Timer.periodic(const Duration(seconds: 3), (_) async {
          if (!available()) return;
          var local = false;
          try {
            local = (await addresses()).isNotEmpty;
          } on Exception {
            // Continue serving a working internet invitation.
          }
          if (available() && (local || !invite.expires.isAfter(clock()))) {
            unawaited(refresh(networkChanged: local));
          }
        });
      }
      await room.waitForJoin();
      if (!available() ||
          comparison != null ||
          !invite.expires.isAfter(clock())) {
        throw Expired();
      }
      // Claim the invitation synchronously before awaiting listener shutdown.
      final attempt = ++_generation;
      _timer?.cancel();
      _stopDiscovery();
      _sender = null;
      _online = null;
      qr = null;
      _set(Stage.connecting);
      try {
        await lan?.cancel();
        if (attempt != _generation) return;
        final session = await room.connect(invite, deviceName);
        _attach(session, attempt, room.ticket.id.substring(0, 6));
      } catch (error) {
        if (attempt == _generation) fail(error);
      }
    } catch (_) {
      if (!available()) return;
      if (_online?.expires.isAfter(clock()) == true) _clearStopMessage();
      _timer?.cancel();
      _dropRoom();
      if (!identical(qr, localQr)) {
        _publishQr(localQr, null);
      }
      if (lan == null) {
        note = hotspot;
        pair = '';
      }
      notifyListeners();
      // A dropped signaling socket never retires a usable LAN listener.
      final expired = clock().difference(start) >= Invitation.lifetime;
      _retryRoom = Timer(
        expired ? Duration.zero : Duration(seconds: lan == null ? 3 : 15),
        () {
          if (!available()) return;
          if (lan == null) {
            unawaited(refresh());
          } else {
            unawaited(_advertiseInternet(gen, lan, localQr, recovering: true));
          }
        },
      );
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
    // Android already hashed the private files as it copied them. Keep the
    // review visible during the final stat checks. A changed file reports
    // real preparation progress if it needs to be hashed again.
    _set(
      _selectionFiles?.staged.isNotEmpty == true
          ? Stage.offering
          : Stage.preparing,
    );
    final preparation = _preparation;
    try {
      final PreparedFiles staged =
          preparation ??
          _selectionFiles?.staged ??
          const <File, PreparedHash>{};
      if (session != null) {
        await session.offer(sources, staged: staged);
        return;
      }
      await host!.shareFiles(sources, staged: staged);
      if (gen != _generation) return;
      _showOffers(host.offers);
      _set(Stage.review);
    } catch (e) {
      if (gen != _generation) return;
      if (session != null &&
          (stage == Stage.preparing || stage == Stage.offering)) {
        _selectionError(e);
      } else {
        fail(e);
      }
    } finally {
      if (identical(_preparation, preparation)) _preparation = null;
    }
  }

  Future<String?> joinByCode(String raw) async {
    if (!_advertising ||
        _checking ||
        _background ||
        _discoveryPaused ||
        comparison != null ||
        _decision != null) {
      return null;
    }
    final code = JoinCode.parse(raw);
    if (code == null) return 'Enter all six words or their first four letters.';
    if (code.display == joiningCode) return 'Enter the other device’s words.';

    final service = discovery;
    WifiPeer? local;
    if (service != null) {
      final peer = service.peers
          .where((p) => p.codeTag != null && code.tag(p.pin) == p.codeTag)
          .firstOrNull;
      if (peer != null) {
        final gen = _generation;
        _checking = true;
        try {
          if (await service.check(peer) != null) local = peer;
        } on Exception {
          // The OS may stop reporting an adapter while Join is checking it.
          // A valid internet invitation can still be used.
        } finally {
          _checking = false;
        }
        if (gen != _generation ||
            !_advertising ||
            _background ||
            _discoveryPaused ||
            comparison != null) {
          return null;
        }
      }
    }
    if (local == null && openRoom == null) {
      return 'No matching device. Check the words or use Nearby devices.';
    }
    await _receive(
      () => code.invitation(
        clock().add(Invitation.lifetime),
        endpoint: local?.endpoint,
        pin: local?.pin ?? '',
        name: local?.name,
        internet: openRoom != null,
      ),
      manual: code,
    );
    return null;
  }

  Future<void> receive(String code) =>
      _receive(() => Invitation.parse(code, clock()));

  Future<void> _receive(
    Invitation Function() resolve, {
    JoinCode? manual,
  }) async {
    if (!_advertising) return;
    _stopDiscovery();
    final gen = ++_generation;
    _dropRoom();
    sending = false;
    _timer?.cancel();
    qr = null;
    final old = _sender;
    _sender = null;
    _set(Stage.connecting);
    try {
      await old?.cancel();
      if (gen != _generation) return;
      final invite = resolve();
      final peer = _receiver = LanReceiver();
      if (invite.session) {
        FileSession session;
        try {
          if (invite.endpoints.isEmpty ||
              (invite.room != null && (await addresses()).isEmpty)) {
            throw Unreachable();
          }
          if (gen != _generation) return;
          session = await peer.pair(invite, deviceName: deviceName);
        } on Unreachable {
          final ticket = invite.room;
          if (ticket == null || openRoom == null) rethrow;
          if (gen != _generation) return;
          if (!invite.expires.isAfter(clock())) throw Expired();
          final room = await openRoom!(ticket);
          if (gen != _generation) {
            await room.close();
            return;
          }
          _room = room;
          session = await room.connect(
            manual?.invitation(invite.expires) ?? invite,
            deviceName,
          );
        }
        _attach(
          session,
          gen,
          (session.webRtc ? invite.room!.id : invite.id).substring(0, 6),
        );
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
      pair = invite.id.substring(0, 6);
      _review(offers);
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
        fail(
          e,
          message: manual != null && (e is Rejected || e is Expired)
              ? 'These words are incorrect, expired or already used. Check the current words and try again.'
              : null,
        );
      }
    }
  }

  Future<void> accept(Directory folder) async {
    if (stage != Stage.review ||
        sending ||
        selected.isEmpty ||
        _accepting == items) {
      return;
    }
    final batch = _accepting = items;
    final gen = _generation;
    try {
      _timer?.cancel();
      if (_session != null) {
        await _session!.accept(
          folder,
          selected.map((item) => item.id!).toSet(),
          publish: publish,
        );
        return;
      }
      _progress(Phase.transferring, 0);
      await _receiver!.acceptFiles(
        folder,
        publish: publish,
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
    } finally {
      if (identical(_accepting, batch)) _accepting = null;
    }
  }

  Future<void> stop({bool decline = false}) async {
    if (stage == Stage.staging) {
      reset();
      return;
    }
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
        (stage == Stage.review ||
            stage == Stage.preparing ||
            stage == Stage.offering)) {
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
    if (session != null &&
        session.supportsBatchCancel &&
        (stage == Stage.transferring || stage == Stage.verifying)) {
      await session.cancelTransfer();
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
    _releaseSelection();
    _dropRoom();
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
