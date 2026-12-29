import 'dart:io';
import 'dart:math' show pi;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'device_name.dart';
import 'discovery.dart';
import 'file_selection.dart';
import 'internet.dart';
import 'invitation.dart' show Expired;
import 'ivory_palette.dart';
import 'ivory_theme.dart';
import 'qr_tools.dart';
import 'reach_view.dart';
import 'received_file.dart';
import 'transfer_model.dart';
import 'wifi.dart';

void main() {
  LicenseRegistry.addLicense(() async* {
    final notice = await rootBundle.loadString('THIRD_PARTY_NOTICES.md');
    final license = await rootBundle.loadString('licenses/LocalSend.txt');
    yield LicenseEntryWithLineBreaks(['LocalSend'], '$notice\n\n$license');
    yield LicenseEntryWithLineBreaks([
      'Zstandard',
    ], await rootBundle.loadString('licenses/Zstandard.txt'));
  });
  const endpoint = String.fromEnvironment(
    'UFT_SIGNALING',
    defaultValue: kReleaseMode
        ? ''
        : 'wss://uft-pairing-dev-281226.tojeevansingh.workers.dev',
  );
  final service = endpoint.isEmpty ? null : InternetPairing(endpoint);
  runApp(
    MainApp(
      openRoom: service == null
          ? null
          : (ticket) async {
              if (ticket == null &&
                  (await Connectivity().checkConnectivity()).contains(
                    ConnectivityResult.none,
                  )) {
                throw SignalingUnavailable();
              }
              return service.open(ticket);
            },
    ),
  );
}

bool get mobile =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

String amount(int value) {
  if (value < 1024) return '$value B';
  var n = value.toDouble();
  var unit = 0;
  while (n >= 1024 && unit < 4) {
    n /= 1024;
    unit++;
  }
  return '${n.toStringAsFixed(1)} ${['B', 'KiB', 'MiB', 'GiB', 'TiB'][unit]}';
}

class MainApp extends StatelessWidget {
  const MainApp({super.key, this.openRoom});
  final OpenRoom? openRoom;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Universal File Transfer',
    debugShowCheckedModeBanner: false,
    theme: ivoryTheme(Brightness.light),
    darkTheme: ivoryTheme(Brightness.dark),
    themeMode: ThemeMode.system,
    themeAnimationDuration: Duration.zero,
    builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemBars(Theme.of(context).colorScheme),
      child: child!,
    ),
    home: TransferPage(createModel: () => TransferPage._newModel(openRoom)),
  );
}

class TransferPage extends StatefulWidget {
  const TransferPage({super.key, this.createModel = _newModel});

  final TransferModel Function() createModel;

  static TransferModel _newModel([OpenRoom? openRoom]) => TransferModel(
    openRoom: openRoom,
    addresses: pairingAddresses,
    discovery: platformDiscovery(),
    names: DeviceNames(getApplicationSupportDirectory),
    publish: publishReceivedFile,
  );

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage> {
  late final model = widget.createModel();
  late final AppLifecycleListener _lifecycle;
  bool picking = false;
  File? opening;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: model.recordLifecycle);
    model.start(Connectivity().onConnectivityChanged.map<void>((_) {}));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    model.dispose();
    super.dispose();
  }

  Future<void> _pick(Future<void> Function() action) async {
    if (picking) return;
    setState(() => picking = true);
    try {
      await _reportPickerError(action);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> _reportPickerError(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Couldn’t access that file or device. Check permissions and try again.',
            ),
          ),
        );
      }
    }
  }

  // The model owns the selection lock. A peer offer can supersede a slow
  // document read and must remain actionable while that read winds down.
  Future<void> _choose() =>
      _reportPickerError(() => model.chooseFiles(pickTransferFiles));

  Future<void> _rename() async {
    final current = model.deviceName!;
    var input = current;
    model.pauseDiscovery(true);
    try {
      final next = await showDialog<String>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) {
            final name = DeviceNames.parse(input);
            // Use the current keyboard inset immediately on rotation. Tweening
            // from a portrait keyboard can leave no room for landscape controls.
            return Dialog(
              insetAnimationDuration: Duration.zero,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: LayoutBuilder(
                  builder: (context, space) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextFormField(
                                initialValue: current,
                                autofocus: true,
                                maxLength: DeviceNames.maxLength,
                                decoration: InputDecoration(
                                  labelText: 'Device name',
                                  hintText: 'Office laptop',
                                  errorText: name == null
                                      ? 'Use letters, numbers and spaces.'
                                      : null,
                                ),
                                onChanged: (value) =>
                                    update(() => input = value),
                                onFieldSubmitted: (value) {
                                  final valid = DeviceNames.parse(value);
                                  if (valid != null) {
                                    Navigator.pop(context, valid);
                                  }
                                },
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'This name is visible to other devices on your Wi-Fi and in your QR code.',
                              ),
                            ],
                          ),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: space.maxHeight * .5,
                        ),
                        child: SingleChildScrollView(
                          primary: false,
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                          child: OverflowBar(
                            alignment: MainAxisAlignment.end,
                            overflowAlignment: OverflowBarAlignment.end,
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Cancel'),
                              ),
                              FilledButton(
                                onPressed: name == null
                                    ? null
                                    : () => Navigator.pop(context, name),
                                child: const Text('Save'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
      if (mounted && next != null && next != current) {
        await model.renameDevice(next);
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t save the device name. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) model.pauseDiscovery(false);
    }
  }

  Future<void> _scan({bool fromFile = false}) async {
    if (!mounted || !_home) return;
    model.pauseDiscovery(true);
    try {
      final code = fromFile
          ? await pickQrFile(model.clock)
          : await Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (_) => const ScannerPage()),
            );
      if (mounted && _home && code != null) await model.receive(code);
    } on FormatException {
      if (mounted && _home) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Choose a clear PNG or JPEG of a transfer QR code (up to 12 MiB).',
            ),
          ),
        );
      }
    } on Expired {
      if (mounted && _home) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text(fresh)));
      }
    } finally {
      if (mounted) model.pauseDiscovery(false);
    }
  }

  Future<void> _save() async {
    final reviewed = model.items;
    bool current() =>
        model.stage == Stage.review && identical(reviewed, model.items);
    final Directory folder;
    try {
      folder = await receiveDirectory();
    } on Exception {
      if (mounted && current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Can’t access $defaultLocation. Check storage permissions and try again.',
            ),
          ),
        );
      }
      return;
    }
    // A slow system lookup or permission prompt can outlive the offer.
    if (mounted && current()) await model.accept(folder);
  }

  Future<void> _reveal(List<File> files) async {
    await Process.start(
      Platform.isWindows
          ? 'explorer.exe'
          : Platform.isMacOS
          ? 'open'
          : 'xdg-open',
      [files.first.parent.path],
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> _open(File file, bool Function() current) async {
    bool active() => mounted && current();
    if (opening != null || !active()) return;
    setState(() => opening = file);
    try {
      final message = await openReceivedFile(file, active);
      if (message == null || !mounted || !current()) return;
      setState(() => opening = null);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Couldn’t open file'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted && identical(opening, file)) setState(() => opening = null);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: model, builder: (_, _) => _screen());

  ColorScheme get _colors => Theme.of(context).colorScheme;

  bool get _home => model.stage == Stage.home && model.comparison == null;

  Widget _screen() => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, space) {
          final gutter = space.maxWidth < 370 ? 16.0 : 24.0;
          final panel = model.comparison != null
              ? _comparison(model.comparison!)
              : _home
              ? _pairing(space.maxWidth - 2 * gutter)
              : _status();
          final actions = _actions();
          final retained = _home ? model.lastStop?.files : null;
          final items = model.items;
          final count =
              retained?.length ??
              (items.length > 1 && model.comparison == null ? items.length : 0);
          final batch = count > 0;
          Widget row(BuildContext context, int i) => retained == null
              ? _file(items[i])
              : _savedFile(
                  retained[i],
                  () => _home && identical(retained, model.lastStop?.files),
                );
          if (mobile) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, viewport) {
                          return ReachView(
                            key: ValueKey(
                              model.comparison != null
                                  ? 'comparison'
                                  : _home
                                  ? 'home'
                                  : batch
                                  ? 'batch'
                                  : 'session',
                            ),
                            slivers: [
                              SliverToBoxAdapter(
                                child: Container(
                                  constraints: BoxConstraints(
                                    minHeight: batch ? 0 : viewport.maxHeight,
                                  ),
                                  padding: EdgeInsets.fromLTRB(
                                    gutter,
                                    16,
                                    gutter,
                                    batch ? 12 : 20,
                                  ),
                                  child: Column(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _header(),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 20,
                                        ),
                                        child: panel,
                                      ),
                                      if (!batch) const SizedBox.shrink(),
                                    ],
                                  ),
                                ),
                              ),
                              if (batch)
                                SliverPadding(
                                  padding: EdgeInsets.fromLTRB(
                                    gutter,
                                    0,
                                    gutter,
                                    16,
                                  ),
                                  sliver: SliverList.builder(
                                    itemCount: count,
                                    itemBuilder: row,
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: space.maxHeight * .48,
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        padding: EdgeInsets.fromLTRB(gutter, 10, gutter, 14),
                        child: actions,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          return SingleChildScrollView(
            padding: EdgeInsets.all(gutter),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(),
                    const SizedBox(height: 20),
                    Material(
                      color: _colors.surfaceContainer,
                      borderRadius: BorderRadius.circular(28),
                      child: Padding(
                        padding: EdgeInsets.all(gutter),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            panel,
                            if (batch) ...[
                              const SizedBox(height: 16),
                              SizedBox(
                                height: (count * 86.0).clamp(0.0, 300.0),
                                child: ListView.builder(
                                  primary: false,
                                  itemCount: count,
                                  itemBuilder: row,
                                ),
                              ),
                            ],
                            if (!_home) ...[
                              const SizedBox(height: 22),
                              actions,
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _encrypted(),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget _header() {
    final mark = DecoratedBox(
      decoration: BoxDecoration(
        color: _colors.primary,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Icon(
          Icons.swap_horiz_rounded,
          color: _colors.onPrimary,
          size: 28,
        ),
      ),
    );
    const title = Text(
      'Universal File Transfer',
      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.18),
    );
    final rename = Tooltip(
      message: 'Rename device',
      child: TextButton.icon(
        onPressed: picking ? null : () => _pick(_rename),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
        iconAlignment: IconAlignment.end,
        icon: const Icon(Icons.edit_outlined, size: 16),
        label: Text(model.deviceName!, overflow: TextOverflow.ellipsis),
      ),
    );
    return Row(
      children: [
        mark,
        const SizedBox(width: 14),
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            children: [title, if (_home) rename],
          ),
        ),
      ],
    );
  }

  Widget _encrypted() => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 6,
    children: [
      Icon(
        Icons.lock_outline_rounded,
        size: 16,
        color: _colors.onSurfaceVariant,
      ),
      Text(
        'Encrypted',
        style: TextStyle(
          color: _colors.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
    ],
  );

  Widget _pairing(double width) {
    final png = model.qr;
    final side = (mobile ? width - 12 : width - 48).clamp(
      0.0,
      mobile ? 344.0 : 244.0,
    );
    final unavailable = png == null && model.note.isNotEmpty;
    final offline = model.note == hotspot;
    return Column(
      children: [
        if (unavailable)
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: side),
            child: Center(
              child: Column(
                children: [
                  Icon(
                    offline ? Icons.wifi_off_rounded : Icons.qr_code_rounded,
                    size: 42,
                    color: _colors.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    offline ? 'Turn on a Wi-Fi hotspot' : 'QR code unavailable',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    offline
                        ? 'Connect the other device to your hotspot, or join the same Wi-Fi network on both devices.'
                        : model.note,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          )
        else
          Container(
            width: side,
            height: side,
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: const Color(Ivory.paper),
              borderRadius: BorderRadius.circular(28),
            ),
            clipBehavior: Clip.antiAlias,
            foregroundDecoration: _colors.brightness == Brightness.light
                ? const _Viewfinder()
                : null,
            child: png == null
                ? Center(
                    child: MediaQuery.disableAnimationsOf(context)
                        ? const Text(
                            'Preparing QR code…',
                            style: TextStyle(color: Color(Ivory.ink)),
                          )
                        : const CircularProgressIndicator(
                            semanticsLabel: 'Preparing QR code',
                            color: Color(Ivory.ink),
                          ),
                  )
                : Image.memory(
                    png,
                    filterQuality: FilterQuality.none,
                    fit: BoxFit.contain,
                    semanticLabel: 'One-time invitation QR code',
                  ),
          ),
        const SizedBox(height: 10),
        QrTools(
          key: ObjectKey(png),
          model: model,
          image: png,
          run: picking ? null : _pick,
          scanFile: () => _scan(fromFile: true),
        ),
        if (model.lastStop case final stop?) ...[
          if (stop.message != model.note)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(liveRegion: true, child: _detail(stop.message)),
            ),
          if (!mobile && stop.files.isNotEmpty)
            TextButton.icon(
              key: ObjectKey(stop.files),
              onPressed: picking
                  ? null
                  : () {
                      if (identical(stop.files, model.lastStop?.files)) {
                        _pick(() => _reveal(stop.files));
                      }
                    },
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Show in folder'),
            ),
        ],
        if (!mobile) _nearby(model.discovery!),
      ],
    );
  }

  Widget _nearby(WifiDiscovery discovery) {
    final peers = discovery.peers;
    final status = switch (discovery.state) {
      DiscoveryState.checking =>
        model.note.isEmpty
            ? 'Checking Wi-Fi…'
            : 'Connect to Wi-Fi to find devices.',
      DiscoveryState.offline => 'Connect to Wi-Fi to find devices.',
      DiscoveryState.listening => 'Looking for devices on this Wi-Fi…',
      DiscoveryState.unavailable =>
        'Discovery unavailable. A phone can still scan your QR code.',
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Column(
        children: [
          const Divider(height: 36),
          const Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Icon(Icons.wifi_rounded, size: 20),
              Text(
                'Nearby devices',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (peers.isEmpty)
            Text(
              status,
              textAlign: TextAlign.center,
              style: TextStyle(color: _colors.onSurfaceVariant),
            )
          else
            for (final device in peers)
              Padding(
                key: ObjectKey(device),
                padding: const EdgeInsets.only(top: 6),
                child: _row(
                  ListTile(
                    leading: Icon(
                      device.platform == 'ios' || device.platform == 'android'
                          ? Icons.smartphone_rounded
                          : Icons.computer_rounded,
                    ),
                    title: Text(device.label),
                    subtitle: device.name == null
                        ? null
                        : Text(WifiPeer.platforms[device.platform]!),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => model.connectNearby(device),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _comparison(String code) {
    final requester = model.requester;
    return Column(
      children: [
        _symbol(Icons.devices_rounded),
        const SizedBox(height: 16),
        _heading(
          requester == null ? 'Compare pairing codes' : 'Pair with $requester?',
        ),
        if (model.selectedPeer case final String name)
          Text(
            name,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, color: _colors.onSurfaceVariant),
          ),
        const SizedBox(height: 20),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: _colors.surfaceContainerHighest,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                code,
                style: const TextStyle(
                  fontSize: 28,
                  letterSpacing: 1.3,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _detail(
          requester == null
              ? 'If both codes match, tap Allow on the other device.'
              : 'Allow only if you recognize the request and both codes match.',
        ),
      ],
    );
  }

  Widget _symbol(IconData icon) => Center(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: _colors.surfaceContainerHighest,
        shape: BoxShape.circle,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Icon(icon, size: 32),
      ),
    ),
  );

  Widget _heading(String label) => Semantics(
    header: true,
    liveRegion: true,
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 25,
        height: 1.22,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _detail(String text) => Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(
      height: 1.4,
      color: _colors.onSurfaceVariant,
      fontSize: 15,
    ),
  );

  Widget _status() {
    final m = model;
    final send = m.sending;
    final stage = m.stage;
    final progress =
        stage == Stage.transferring ||
        stage == Stage.preparing ||
        stage == Stage.staging;
    final measured = progress && m.knownSize && m.size > 0;
    final done = stage == Stage.complete || stage == Stage.stopped;
    final batch = m.items.length > 1;
    final title = switch (stage) {
      Stage.home => 'Pair a device',
      Stage.paired => 'Device paired',
      Stage.waiting => 'Waiting for files',
      Stage.ready || Stage.offering => 'Ready to share?',
      Stage.staging when m.items.isEmpty => 'Reading selection',
      Stage.staging ||
      Stage.preparing => batch ? 'Preparing files' : 'Preparing file',
      Stage.connecting => 'Connecting securely',
      Stage.review =>
        send
            ? 'Waiting for approval'
            : batch
            ? 'Choose files to save'
            : 'Accept this file?',
      Stage.transferring =>
        send
            ? (batch ? 'Sending files' : 'Sending file')
            : (batch ? 'Receiving files' : 'Receiving file'),
      Stage.verifying =>
        send ? 'Waiting for verified save' : 'Verifying SHA-256',
      Stage.complete =>
        send
            ? 'Transfer confirmed'
            : m.savedFiles.length > 1
            ? 'Files saved'
            : 'File saved',
      Stage.stopped => 'Transfer stopped',
    };
    final detail = switch (stage) {
      Stage.ready || Stage.offering => 'Review your selection. The other device must accept before the transfer starts.',
      Stage.staging => 'You can review your selection now. Nothing is shared until you tap Send.',
      Stage.paired =>
        m.paired
            ? 'Choose files here to send, or wait for the other device to send you files.'
            : 'Choose files to offer to the paired device.',
      Stage.waiting => 'Waiting for an offer from this older device.',
      Stage.review =>
        send
            ? 'The paired device is reviewing your selection.'
            : mobile
            ? 'Photos and videos go to ${defaultTargetPlatform == TargetPlatform.iOS ? 'Photos' : 'Gallery'} when possible. Other files go to $defaultLocation. Files with the same name may be replaced.'
            : 'Files go to Downloads and replace files with the same name.',
      Stage.complete || Stage.stopped => m.note,
      _ => 'Keep both devices connected and the app open.',
    };
    final symbol = switch (stage) {
      Stage.complete => Icons.check_rounded,
      Stage.stopped => Icons.info_outline_rounded,
      Stage.paired => Icons.link_rounded,
      Stage.verifying => Icons.verified_user_outlined,
      _ => send ? Icons.north_east_rounded : Icons.south_west_rounded,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!batch || done) ...[_symbol(symbol), const SizedBox(height: 16)],
        _heading(title),
        if (m.peerName case final String name) ...[
          const SizedBox(height: 10),
          Text(
            name,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
        const SizedBox(height: 10),
        _detail(detail),
        if (m.name.isNotEmpty) ...[
          const SizedBox(height: 20),
          if (!batch &&
              m.items.single.saved != null &&
              !send &&
              m.items.single.selected)
            _file(m.items.single)
          else
            Material(
              color: _colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(
                      batch
                          ? Icons.folder_copy_outlined
                          : Icons.description_outlined,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.name,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            !m.knownSize ? 'Checking size…' : amount(m.size),
                            style: TextStyle(color: _colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
        if (progress ||
            stage == Stage.connecting ||
            stage == Stage.verifying) ...[
          const SizedBox(height: 18),
          if (measured || !MediaQuery.disableAnimationsOf(context))
            LinearProgressIndicator(
              value: measured ? (m.bytes / m.size).clamp(0, 1) : null,
              minHeight: 8,
              borderRadius: BorderRadius.circular(12),
              semanticsLabel: title,
            ),
          if (progress && (m.knownSize || m.bytes > 0)) ...[
            const SizedBox(height: 12),
            Text(
              m.knownSize
                  ? '${amount(m.bytes)} of ${amount(m.size)}${stage == Stage.transferring ? '  •  ${amount(m.speed.round())}/s' : ''}'
                  : '${amount(m.bytes)} prepared',
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ],
    );
  }

  // Keep hover, focus and press feedback. A ripple on top of all three
  // obscures small file sizes and platform labels in dark mode.
  Widget _row(Widget tile) => Focus(
    canRequestFocus: false,
    includeSemantics: false,
    child: Builder(
      builder: (context) {
        final focused = Focus.of(context).hasFocus;
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        return Theme(
          data: theme.copyWith(
            splashFactory: NoSplash.splashFactory,
            checkboxTheme: focused
                ? theme.checkboxTheme.copyWith(
                    side: BorderSide(color: colors.primary, width: 2),
                  )
                : theme.checkboxTheme,
          ),
          child: Material(
            color: mobile ? colors.surfaceContainer : colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: focused
                  ? BorderSide(color: colors.primary, width: 2)
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: tile,
          ),
        );
      },
    ),
  );

  Widget _savedFile(File file, bool Function() current, {int? size}) => Padding(
    key: ObjectKey(file),
    padding: const EdgeInsets.only(bottom: 8),
    child: _row(
      Semantics(
        hint: 'Open file',
        child: ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: Text(
            p.basename(file.path),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            'Saved to ${savedLocation(file)}${size == null ? '' : '  •  ${amount(size)}'}',
          ),
          trailing: identical(opening, file)
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.open_in_new_rounded),
          onTap: () => _open(file, current),
        ),
      ),
    ),
  );

  Widget _file(TransferItem item) {
    final m = model;
    final selectable = m.stage == Stage.review && !m.sending;
    final file = item.saved;
    if (file != null && item.selected && !m.sending && !selectable) {
      final items = m.items;
      return _savedFile(
        file,
        () =>
            identical(items, m.items) &&
            !m.sending &&
            item.selected &&
            identical(item.saved, file),
        size: item.size,
      );
    }
    final title = Text(
      item.name,
      style: const TextStyle(fontWeight: FontWeight.w600),
    );
    final details = Text(
      !item.knownSize
          ? 'Checking size…'
          : !item.selected && !selectable
          ? 'Skipped'
          : m.stage == Stage.transferring
          ? '${amount(item.bytes)} of ${amount(item.size)}'
          : amount(item.size),
    );
    return Padding(
      key: ObjectKey(item),
      padding: const EdgeInsets.only(bottom: 8),
      child: _row(
        selectable
            ? CheckboxListTile(
                value: item.selected,
                onChanged: picking
                    ? null
                    : (value) => m.choose(item, value == true),
                title: title,
                subtitle: details,
                controlAffinity: ListTileControlAffinity.leading,
              )
            : ListTile(
                title: title,
                subtitle: details,
                leading: const Icon(Icons.insert_drive_file_outlined),
              ),
      ),
    );
  }

  Widget _actions() {
    final m = model;
    final stage = m.stage;
    final send = m.sending;
    final batch = m.items.length > 1;
    final done = stage == Stage.complete || stage == Stage.stopped;
    // Dispose any in-flight gesture when the decision on screen changes.
    // Also reject callbacks dispatched after a swap but before the next frame.
    Object identity() => (
      m.stage,
      m.sending,
      ObjectKey(m.pair),
      ObjectKey(m.comparison),
      ObjectKey(m.items),
    );
    final rendered = identity();
    VoidCallback? guard(VoidCallback? callback) => callback == null
        ? null
        : () {
            if (mounted && rendered == identity()) callback();
          };

    Widget action(String label, IconData icon, VoidCallback? onPressed) =>
        FilledButton.icon(
          onPressed: picking ? null : guard(onPressed),
          icon: Icon(icon, size: 22),
          label: Text(label, textAlign: TextAlign.center),
        );

    return Column(
      key: ValueKey(rendered),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (m.comparison != null) ...[
          if (m.requester != null) ...[
            action('Allow', Icons.check_rounded, () => m.answerPairing(true)),
            TextButton(
              onPressed: guard(() => m.answerPairing(false)),
              child: const Text('Decline'),
            ),
          ] else
            TextButton(
              onPressed: guard(() => m.stop()),
              child: const Text('Cancel'),
            ),
        ] else if (_home && mobile)
          action('Scan QR', Icons.qr_code_scanner_rounded, () => _pick(_scan))
        else ...[
          if (stage == Stage.paired)
            action(
              'Choose files',
              Icons.file_open_outlined,
              m.choosingFiles ? null : _choose,
            ),
          if ((stage == Stage.ready ||
                  stage == Stage.staging ||
                  stage == Stage.offering) &&
              m.pair.isNotEmpty)
            action(
              batch ? 'Send files' : 'Send file',
              Icons.send_outlined,
              stage == Stage.ready ? m.send : null,
            ),
          if (stage == Stage.review && !send) ...[
            action(
              'Accept',
              Icons.download_rounded,
              m.selected.isEmpty ? null : () => _pick(_save),
            ),
            TextButton(
              onPressed: picking ? null : guard(() => m.stop(decline: true)),
              child: const Text('Decline'),
            ),
          ],
          if (done) ...[
            if (!mobile && m.saved != null)
              action(
                'Show in folder',
                Icons.folder_open_outlined,
                () => _pick(() => _reveal(m.savedFiles)),
              ),
            if (m.canRetry) action('Try again', Icons.refresh, m.send),
            TextButton(onPressed: guard(m.reset), child: const Text('Done')),
          ] else if (stage != Stage.home && (stage != Stage.review || send))
            TextButton(
              onPressed: m.cancelling || m.confirming
                  ? null
                  : guard(() => m.stop()),
              child: Text(
                m.cancelling
                    ? 'Cancelling…'
                    : m.confirming
                    ? 'Confirming…'
                    : stage == Stage.paired
                    ? 'Disconnect'
                    : 'Cancel',
              ),
            ),
        ],
        if (mobile) ...[const SizedBox(height: 12), _encrypted()],
      ],
    );
  }
}

class _Viewfinder extends Decoration {
  const _Viewfinder();

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _CornerPainter();
}

class _CornerPainter extends BoxPainter {
  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final side = configuration.size!.shortestSide;
    if (side < 100) return;
    final paint = Paint()
      ..color = const Color(Ivory.ink)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    final corner = Path()
      ..moveTo(2, 40)
      ..lineTo(2, 28)
      ..arcToPoint(const Offset(28, 2), radius: const Radius.circular(26))
      ..lineTo(40, 2);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    for (var i = 0; i < 4; i++) {
      canvas.drawPath(corner, paint);
      canvas.translate(side, 0);
      canvas.rotate(pi / 2);
    }
    canvas.restore();
  }
}

class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key});

  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  bool read = false;

  void _detect(BarcodeCapture capture) {
    if (read || !mounted || ModalRoute.isCurrentOf(context) != true) return;
    for (final barcode in capture.barcodes) {
      final data = barcode.rawValue;
      if (barcode.format == BarcodeFormat.qrCode && data != null) {
        read = true;
        Navigator.of(context).pop(data);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, viewport) {
                  return ReachView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.all(20),
                        sliver: SliverList.list(
                          children: [
                            const Text(
                              'Scan QR code',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 20),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(26),
                              child: ColoredBox(
                                color: colors.surfaceContainer,
                                child: SizedBox(
                                  height: (viewport.maxHeight - 100).clamp(
                                    280.0,
                                    800.0,
                                  ),
                                  child: MobileScanner(
                                    placeholderBuilder: (_) => Center(
                                      child:
                                          MediaQuery.disableAnimationsOf(
                                            context,
                                          )
                                          ? const Text('Starting camera…')
                                          : const CircularProgressIndicator(
                                              semanticsLabel: 'Starting camera',
                                            ),
                                    ),
                                    errorBuilder: (context, error) =>
                                        SingleChildScrollView(
                                          primary: false,
                                          padding: const EdgeInsets.all(24),
                                          child: Column(
                                            children: [
                                              const Icon(
                                                Icons.no_photography_outlined,
                                                size: 38,
                                              ),
                                              const SizedBox(height: 16),
                                              Text(
                                                error.errorCode ==
                                                        MobileScannerErrorCode
                                                            .permissionDenied
                                                    ? 'Camera access denied. Allow camera access in settings, or go back and let the other device scan your code.'
                                                    : 'Camera unavailable. Go back and try again, or let the other device scan your code.',
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                  height: 1.4,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    onDetect: _detect,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: const Text('Back'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
