import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart'
    show CircularProgressIndicator, ListTile, TextField;
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/main.dart' as app;
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';
import 'package:universal_file_transfer/wifi.dart';

// Supply native file dialog choices.
class _Picker extends FileSelectorPlatform {
  _Picker(this.folder);
  final Directory folder;
  String get source => p.join(folder.path, 'original.txt');
  String get extra => p.join(folder.path, 'second.txt');
  List<String> others = [];

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => [XFile(source), for (final path in others) XFile(path)];
}

// No writes to the user's real Downloads, including on a redirected desktop.
class _Downloads extends PathProviderPlatform {
  _Downloads(this.folder, this.platform);
  final Directory folder;
  final PathProviderPlatform platform;
  Completer<String?>? pending;

  @override
  Future<String?> getApplicationSupportPath() =>
      platform.getApplicationSupportPath();

  @override
  Future<String?> getTemporaryPath() => platform.getTemporaryPath();

  @override
  Future<String?> getDownloadsPath() async =>
      pending == null ? p.join(folder.path, 'inbox') : await pending!.future;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'desktop app sends and receives over pinned HTTPS with QR images',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('uft-desktop-');
      final picker = _Picker(root);
      final old = FileSelectorPlatform.instance;
      final downloads = _Downloads(root, PathProviderPlatform.instance);
      PathProviderPlatform.instance = downloads;
      FileSelectorPlatform.instance = picker;
      addTearDown(() async {
        PathProviderPlatform.instance = downloads.platform;
        FileSelectorPlatform.instance = old;
        await root.delete(recursive: true);
      });
      final file = await File(picker.source)
          .writeAsString('Local file fixture');
      Future<void> waitFor(
        bool Function() ready,
        String condition, {
        Duration timeout = const Duration(seconds: 90),
      }) async {
        final deadline = DateTime.now().add(timeout);
        while (!ready() && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(ready(), isTrue, reason: condition);
      }

      Future<void> button(String label) async {
        final target = find.text(label);
        await waitFor(() => target.evaluate().length == 1, label);
        await tester.ensureVisible(target);
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          target.hitTestable(),
          findsOneWidget,
          reason: 'Reachable $label',
        );
        await tester.tap(target);
        await tester.pump(const Duration(milliseconds: 250));
      }

      app.main();
      await tester.pump();
      final qr = find.byType(Image);
      await waitFor(() => qr.evaluate().isNotEmpty, 'initial QR');
      expect(find.byTooltip('Refresh code'), findsNothing);
      expect(find.byTooltip('Save QR image'), findsNothing);
      final model = tester
          .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
          .map((w) => w.listenable)
          .whereType<TransferModel>()
          .single;
      final pipes = Platform.environment['UFT_PAIR_PIPE'];
      if (pipes != null) {
        await _betweenDevices(model, button, waitFor, pipes, picker, file);
        return;
      }
      expect(find.text('Choose files'), findsNothing);
      expect(find.textContaining('Expires in'), findsOneWidget);
      expect(find.text('Share QR'), findsNothing);
      expect(find.text('Scan QR from file'), findsNothing);
      final controls = model.joiningCode == null
          ? findsNothing
          : findsOneWidget;
      expect(find.text('Join'), controls);
      expect(find.byType(TextField), controls);
      if (!model.internetReady) expect(model.joiningCode == null, isTrue);
      expect(find.text('Encrypted'), findsOneWidget);
      expect(find.text('Scan QR'), findsNothing);
      expect(find.text('Nearby devices'), findsOneWidget);
      expect(model.deviceName?.isNotEmpty, isTrue);
      expect(find.text(model.deviceName!).evaluate().length, 1);
      expect(find.byTooltip('Rename device'), findsOneWidget);
      final linuxAddress = Platform.environment['UFT_DESKTOP_WIFI_PEER'];
      if (linuxAddress != null) {
        WifiPeer? target() => model.discovery!.peers
            .where(
              (p) => p.platform == 'linux' && p.endpoint.$1 == linuxAddress,
            )
            .firstOrNull;
        await waitFor(
          () => target()?.name != null,
          'Named Linux announcement',
          timeout: const Duration(seconds: 18),
        );
        final label = target()!.label;
        await waitFor(
          () => find.text(label).evaluate().isNotEmpty,
          'Named Linux device listed',
          timeout: const Duration(seconds: 5),
        );
        expect(find.text('Linux').evaluate().isNotEmpty, isTrue);
        debugPrint('Wi-Fi named Linux device visible in Windows list');
      }
      expect(
        tester.getTopLeft(find.text('Nearby devices')).dy,
        greaterThan(tester.getBottomLeft(find.byType(Image)).dy),
      );
      final image = tester.widget<Image>(qr).image as MemoryImage;
      final invite = Invitation.parse(readCode(image.bytes), DateTime.now());
      expect(invite.deviceName == model.deviceName, isTrue);
      final scanner = await LanReceiver().pair(
        invite,
        deviceName: 'Test Phone',
      );
      addTearDown(scanner.close);
      await waitFor(
        () => model.stage == Stage.paired,
        'QR paired before file selection',
      );
      final label = model.pair;
      expect(model.peerName, 'Test Phone');
      await button('Choose files');
      await button('Send file');
      await waitFor(() => scanner.incoming, 'display offered one file');
      expect(scanner.files.single.name, 'original.txt');
      await button('Cancel');
      expect(
        model.paired,
        isTrue,
        reason: 'Cancelling review keeps the session',
      );
      expect(model.sending, isTrue);
      await waitFor(() => scanner.files.isEmpty, 'withdrawn from review');
      expect(find.text('You cancelled the offer.'), findsOneWidget);
      expect(find.text('Session log'), findsNothing);
      expect(find.byTooltip('Session log'), findsNothing);
      await button('Try again');
      await waitFor(() => scanner.incoming, 'retry needs new approval');
      expect(model.pair, label);
      expect(scanner.bytes, 0);
      expect(await root.list().where((e) => e is Directory).length, 0);
      final received = <File>[];
      scanner.onSaved = (_, f) => received.add(f);
      await scanner.accept(root, {scanner.files.single.id});
      await waitFor(() => model.stage == Stage.complete, 'first receipt');
      expect(await received.single.readAsString(), 'Local file fixture');
      await button('Done');
      expect(model.stage, Stage.paired);
      expect(model.pair, label);

      final extra = await File(picker.extra).writeAsString('Second fixture');
      await scanner.offer([file, extra]);
      await waitFor(
        () => find.text('Choose files to save').evaluate().isNotEmpty,
        'batch review',
      );
      expect(find.text('14 B'), findsOneWidget);
      downloads.pending = Completer<String?>();
      await button('Accept');
      await scanner.withdraw();
      await waitFor(() => model.stage == Stage.stopped, 'sender withdrew');
      expect(model.paired, isTrue);
      expect(model.sending, isFalse);
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Pair again'), findsNothing);
      await scanner.offer([file, extra]);
      await waitFor(() => model.stage == Stage.review, 'new review');
      downloads.pending!.complete(root.path);
      downloads.pending = null;
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        model.stage,
        Stage.review,
        reason: 'Resolving Downloads cannot approve a replacement offer',
      );
      expect(scanner.bytes, 0);
      expect(model.pair, label);
      await button('second.txt');
      await button('original.txt');
      expect(model.selected, isEmpty);
      await button('original.txt');
      expect(model.size, await file.length());
      await button('Accept');
      await waitFor(() => model.stage == Stage.complete, 'selected file saved');
      expect(
        await model.savedFiles.single.readAsString(),
        'Local file fixture',
      );
      expect(await model.savedFiles.single.parent.list().length, 1);
      final original = model.savedFiles.single;
      expect(original.path, p.join(root.path, 'inbox', 'original.txt'));
      expect(
        await File(p.join(root.path, 'inbox', 'second.txt')).exists(),
        isFalse,
      );
      await tester.pump();
      ListTile row(String name) => tester.widget<ListTile>(
        find.ancestor(of: find.text(name), matching: find.byType(ListTile)),
      );
      expect(row('original.txt').onTap, isNotNull);
      expect(row('second.txt').onTap, isNull);
      expect(find.text('Share or export'), findsNothing);
      await button('Done');
      final renamed = await file.copy(p.join(root.path, 'renamed.txt'));
      await scanner.offer([renamed]);
      await waitFor(() => model.stage == Stage.review, 'renamed copy');
      await tester.pump();
      expect(find.text('Already on this device'), findsNothing);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.textContaining(scanner.files.single.hash), findsNothing);
      expect(scanner.bytes, 0);
      await button('Accept');
      await waitFor(() => model.stage == Stage.complete, 'renamed copy saved');
      final renamedCopy = model.savedFiles.single;
      expect(renamedCopy.path, p.join(root.path, 'inbox', 'renamed.txt'));
      expect(await renamedCopy.readAsString(), 'Local file fixture');
      expect(await original.readAsString(), 'Local file fixture');
      await button('Done');
      await waitFor(
        () => model.stage == Stage.paired && scanner.files.isEmpty,
        'ready for another transfer',
      );
      await renamed.writeAsString('A new version');
      await scanner.offer([renamed]);
      await waitFor(() => model.stage == Stage.review, 'different bytes');
      await button('Accept');
      await waitFor(() => model.stage == Stage.complete, 'verified copy');
      expect(model.savedFiles.single.path, renamedCopy.path);
      expect(await renamedCopy.readAsString(), 'A new version');
      expect(p.basename(model.savedFiles.single.path), 'renamed.txt');
      expect(
        await model.savedFiles.single.readAsBytes(),
        await renamed.readAsBytes(),
      );
      await tester.pump();
      expect(row('renamed.txt').onTap, isNotNull);
      // Explicitly opt in on a test desktop with a registered text viewer.
      if (Platform.environment['UFT_OPEN_CHECK'] == '1') {
        await button('renamed.txt');
        await waitFor(
          () => !tester.any(find.byType(CircularProgressIndicator)),
          'Desktop accepted the received text file',
          timeout: const Duration(seconds: 5),
        );
        expect(find.text('Couldn’t open file'), findsNothing);
        expect(find.text('Done'), findsOneWidget);
        debugPrint('Desktop received file handed to a text viewer');
      }
      await model.savedFiles.single.delete();
      await button('renamed.txt');
      await waitFor(
        () => tester.any(find.text('Couldn’t open file')),
        'Missing file message',
      );
      await button('OK');
      await tester.pumpAndSettle();
      await button('Done');

      final other = await root.createTemp('other-');
      final changed = await File(p.join(other.path, 'original.txt'))
          .writeAsString('Other file fixture');
      expect(await changed.length(), await file.length());
      await scanner.offer([changed]);
      await waitFor(() => model.stage == Stage.review, 'changed contents');
      expect(find.text('Already on this device'), findsNothing);
      await button('Accept');
      await waitFor(() => model.stage == Stage.complete, 'changed file saved');
      expect(
        await model.savedFiles.single.readAsString(),
        'Other file fixture',
      );
      expect(model.savedFiles.single.path, original.path);
      expect(await original.readAsString(), 'Other file fixture');
      expect(await file.readAsString(), 'Local file fixture');
      await button('Done');
      await button('Disconnect');
      await waitFor(() => model.qr != null, 'new QR after disconnect');
      final fresh = Invitation.parse(readCode(model.qr!), DateTime.now());
      expect(fresh.id == invite.id, isFalse);
      final second = await LanReceiver().pair(fresh);
      addTearDown(second.close);
      await waitFor(() => model.stage == Stage.paired, 'paired again');
      await second.offer([file, extra]);
      await waitFor(
        () => model.stage == Stage.review,
        'prior receipt across pairings',
      );
      expect(model.selected.map((f) => f.name), ['original.txt', 'second.txt']);
      expect(find.text('Already on this device'), findsNothing);
      expect(second.bytes, 0);
      await button('Decline');
      await button('Done');
      await button('Choose files');
      await button('Send file');
      await waitFor(() => second.incoming, 'new offer');
      await button('Cancel');
      await waitFor(() => model.canRetry, 'retry available while paired');
      await second.close();
      await waitFor(
        () => model.stage == Stage.home && model.qr != null,
        'peer disconnect automatically renewed pairing',
        timeout: const Duration(seconds: 12),
      );
      await tester.pump();
      expect(find.text('Nearby devices'), findsOneWidget);
      expect(find.text('Pair again'), findsNothing);
      expect(find.text('Done'), findsNothing);
      expect(find.text('Try again'), findsNothing);
      expect(find.byTooltip('Session log'), findsNothing);
      expect(find.text('Session log'), findsNothing);
      expect(model.items, isEmpty);
      final afterClose = Invitation.parse(readCode(model.qr!), DateTime.now());
      expect(afterClose.id == fresh.id, isFalse);
      debugPrint(
        'Desktop batch peer disconnect returned to a new QR without a tap',
      );

      final paired = Completer<FileSession>();
      final approval = Completer<bool>();
      String? code;
      String? requestingName;
      final sending = await LanSender.listen(
        onSession: paired.complete,
        deviceName: 'Test Desktop',
        onNearby: (_, _, _, incoming, name) {
          requestingName = name;
          code = incoming;
          return approval.future;
        },
      );
      addTearDown(sending.cancel);
      if (const bool.fromEnvironment('UFT_CODE_CHECK')) {
        await waitFor(
          () =>
              model.joiningCode != null &&
              find.text('Join').evaluate().isNotEmpty,
          'online invitation required for manual entry',
          timeout: const Duration(seconds: 20),
        );
        final words = JoinCode.generate();
        sending.joiningCode = words;
        final advertiser = platformDiscovery()
          ..codeTag = words.tag(sending.invite.pin)
          ..start(sending.invite);
        addTearDown(advertiser.stop);
        await waitFor(
          () => model.discovery!.peers.any(
            (p) =>
                p.pin == sending.invite.pin && p.codeTag == advertiser.codeTag,
          ),
          'Wi-Fi code advertised',
          timeout: const Duration(seconds: 20),
        );
        final input = find.byType(TextField);
        await tester.ensureVisible(input);
        await tester.enterText(input, words.display);
        await button('Join');
        await waitFor(
          () => paired.isCompleted,
          'paired via six words',
          timeout: const Duration(seconds: 15),
        );
        expect(model.webRtc, isFalse);
        advertiser.stop();
        debugPrint(
          'Typed words joined a real Wi-Fi listener over pinned HTTPS',
        );
      } else if (const bool.fromEnvironment('UFT_WIFI_CHECK')) {
        final advertiser = platformDiscovery()..start(sending.invite);
        addTearDown(advertiser.stop);
        final discovery = model.discovery!;
        WifiPeer? fixture() => discovery.peers
            .where((e) => e.pin == sending.invite.pin)
            .firstOrNull;
        await waitFor(
          () => fixture() != null,
          'detected Wi-Fi test peer',
          timeout: const Duration(seconds: 16),
        );
        expect(fixture()!.label == 'Test Desktop', isTrue);
        await button(fixture()!.label);
        debugPrint(
          'Wi-Fi tap stage=${model.stage.name} '
          'client=${model.comparison != null} host=${code != null}',
        );
        await waitFor(
          () => code != null && model.comparison != null,
          'both devices received codes',
          timeout: const Duration(seconds: 10),
        );
        expect(model.comparison == code, isTrue);
        expect(
          requestingName == model.deviceName,
          isTrue,
          reason: 'Named request',
        );
        expect(find.text('Test Desktop'), findsOneWidget);
        expect(find.text('Compare pairing codes'), findsOneWidget);
        expect(paired.isCompleted || model.paired, isFalse);
        expect(discovery.peers, isEmpty);
        expect(discovery.state, isNot(DiscoveryState.listening));
        approval.complete(true);
        advertiser.stop();
        debugPrint('Wi-Fi list tap and code confirmation passed');
      } else {
        await model.receive(readCode(renderCode(sending.invite.encode())));
        await waitFor(() => paired.isCompleted, 'paired via decoded QR');
      }
      final display = await paired.future.timeout(const Duration(seconds: 10));
      await waitFor(() => model.stage == Stage.paired, 'scanner paired');
      expect(find.text('Share QR'), findsNothing);
      expect(find.text('Scan QR from file'), findsNothing);
      expect(find.textContaining('Expires in'), findsNothing);
      picker.others = [picker.extra];
      await button('Choose files');
      await button('Send files');
      await waitFor(() => display.incoming, 'scanner offered two files');
      expect(display.files.map((o) => o.name), ['original.txt', 'second.txt']);
      await button('Cancel');
      await waitFor(() => display.files.isEmpty, 'scanner withdrew');
      expect(model.paired, isTrue);
      await button('Try again');
      await waitFor(() => display.incoming, 'scanner requested fresh approval');
      expect(display.bytes, 0);
      final saved = <File>[];
      display.onSaved = (_, f) => saved.add(f);
      await display.accept(root, display.files.map((o) => o.id).toSet());
      await waitFor(
        () => model.stage == Stage.complete,
        'scanner received receipt',
      );
      expect(saved.length, 2);
      // The smaller file can finish first on another HTTPS connection.
      expect(
        {for (final f in saved) p.basename(f.path): await f.readAsString()},
        {'original.txt': 'Local file fixture', 'second.txt': 'Second fixture'},
      );
      await button('Done');
      await button('Disconnect');
      await waitFor(() => model.qr != null, 'ready for legacy sender');
      final legacyFile = await File(p.join(root.path, 'legacy.txt'))
          .writeAsString('Legacy file fixture');
      final legacy = await LanSender.start(legacyFile);
      addTearDown(legacy.cancel);
      await model.receive(readCode(renderCode(legacy.invite.encode())));
      await waitFor(
        () => find.text('Accept this file?').evaluate().isNotEmpty,
        'legacy review',
      );
      await button('Accept');
      await waitFor(
        () => model.stage == Stage.complete,
        'legacy verified save',
      );
      expect(
        await legacy.done.timeout(const Duration(seconds: 5)),
        Outcome.completed,
      );
      expect(
        await model.savedFiles.single.readAsString(),
        'Legacy file fixture',
      );
      debugPrint(
        'Desktop batch sent both files and saved only the accepted file',
      );
    },
  );
}

// Opt-in two-host fixture. The private FIFOs carry test synchronization
// and either a QR invitation or the expected Wi-Fi identity and code.
// Regular app endpoints carry the files and receipts.
Future<String> _exchange(String dir, int round, String? code) async {
  if (!RegExp(r'^/tmp/uft-check-[A-Za-z0-9]+$').hasMatch(dir)) {
    throw StateError('Unexpected test path');
  }
  final command =
      'timeout 150 sh -c "cat ${code == null ? '<' : '>'} $dir/pair$round"';
  final env = Platform.environment;
  final proc = Platform.isWindows
      ? await Process.start('ssh.exe', [
          '-T',
          '-o',
          'StrictHostKeyChecking=yes',
          '-o',
          'PreferredAuthentications=password',
          '-o',
          'NumberOfPasswordPrompts=1',
          '-o',
          'ConnectTimeout=8',
          '-o',
          'UserKnownHostsFile=${env['UFT_KNOWN_HOSTS']!}',
          env['UFT_PEER']!,
          command,
        ])
      : await Process.start('sh', ['-c', command]);
  final data = proc.stdout.transform(utf8.decoder).join();
  unawaited(proc.stderr.drain<void>());
  if (code != null) proc.stdin.write(code);
  await proc.stdin.close();
  final rc = await proc.exitCode.timeout(
    const Duration(seconds: 160),
    onTimeout: () {
      proc.kill();
      return -1;
    },
  );
  if (rc != 0) throw StateError('Pairing pipe failed ($rc)');
  return data;
}

Future<void> _betweenDevices(
  TransferModel model,
  Future<void> Function(String) button,
  Future<void> Function(bool Function(), String, {Duration timeout}) waitFor,
  String dir,
  _Picker picker,
  File file,
) async {
  final root = picker.folder;
  // Small whole files, three uneven ranges of a large file and a skipped file.
  const lengths = [1048576, 50000002, 262144, 65536, 0, 1024];
  picker.others = [
    for (var i = 1; i < lengths.length; i++) p.join(root.path, 'item-$i.bin'),
  ];
  final clock = Stopwatch()..start();
  var previous = model.stage;
  void logStage() {
    if (model.stage == previous) return;
    previous = model.stage;
    final detail = previous == Stage.stopped ? model.note : '';
    debugPrint(
      'LAN stage ${clock.elapsed.inSeconds}s ${previous.name} $detail',
    );
  }

  model.addListener(logStage);
  addTearDown(() => model.removeListener(logStage));
  await waitFor(() => model.qr != null, 'initial code');
  if (const bool.fromEnvironment('UFT_WIFI_CHECK')) {
    final discovery = model.discovery!;
    await waitFor(
      () => discovery.state == DiscoveryState.listening,
      'Wi-Fi discovery active',
      timeout: const Duration(seconds: 16),
    );
    if (Platform.isWindows) {
      // Identify the intended test device without supplying any endpoint
      // or QR capability. The app must find its listing on the network.
      final expected = await _exchange(dir, 1, null);
      WifiPeer? linux() => discovery.peers
          .where((p) => p.platform == 'linux' && p.pin == expected)
          .firstOrNull;
      await waitFor(
        () => linux() != null,
        'Debian announcement',
        timeout: const Duration(seconds: 18),
      );
      await button(linux()!.label);
      await waitFor(
        () => model.comparison != null,
        'desktop confirmation',
        timeout: const Duration(seconds: 8),
      );
      expect(find.text(model.comparison!).evaluate().length, 1);
      expect(model.paired, isFalse);
      await _exchange(dir, 3, model.comparison);
    } else {
      final invitation = Invitation.parse(readCode(model.qr!), DateTime.now());
      await _exchange(dir, 1, invitation.pin);
      final expected = await _exchange(dir, 3, null);
      await waitFor(
        () => model.comparison != null,
        'incoming request',
        timeout: const Duration(seconds: 12),
      );
      expect(model.comparison == expected && expected.isNotEmpty, isTrue);
      await waitFor(
        () => find.text(expected).evaluate().length == 1,
        'matching code displayed',
        timeout: const Duration(seconds: 5),
      );
      expect(model.paired, isFalse);
      await button('Allow');
    }
    debugPrint('Wi-Fi desktop peer discovered and matching code checked');
  } else if (Platform.isWindows) {
    await _exchange(dir, 1, readCode(model.qr!));
  } else {
    await model.receive(await _exchange(dir, 1, null));
  }
  await waitFor(() => model.stage == Stage.paired, 'session established');
  final label = model.pair;
  for (final round in [2, 1]) {
    final sender = Platform.isWindows == (round == 1);
    if (round == 1) {
      await _exchange(dir, 2, Platform.isWindows ? 'ready' : null);
    }
    expect(model.pair == label, isTrue);
    if (sender) {
      final paths = [file.path, ...picker.others];
      for (final (i, length) in lengths.indexed) {
        final out = File(paths[i]).openWrite();
        try {
          for (var offset = 0; offset < length; offset += 65536) {
            final n = (length - offset).clamp(0, 65536);
            out.add(
              List<int>.generate(n, (j) => (round + i + offset + j) % 251),
            );
            if (offset % 1048576 == 0) await out.flush();
          }
        } finally {
          await out.close();
        }
      }
      await button('Choose files');
      await button('Send files');
    } else {
      await waitFor(
        () => model.stage == Stage.review || model.stage == Stage.stopped,
        'file review',
      );
      expect(model.stage, Stage.review, reason: model.note);
      expect(model.items.map((item) => item.size), lengths);
      model.choose(model.items.last, false);
      expect(model.size, lengths.take(5).reduce((a, b) => a + b));
      expect(await root.list().where((f) => f is Directory).length, 0);
      await button('Accept');
    }
    await waitFor(
      () => model.stage == Stage.complete || model.stage == Stage.stopped,
      'confirmation',
      // The slower direction on this link measured about 0.2 MB/s.
      timeout: const Duration(minutes: 7),
    );
    expect(model.stage, Stage.complete, reason: model.note);
    if (!sender) {
      final saved = model.savedFiles;
      expect(saved.length, 5);
      expect(await saved.first.parent.list().length, saved.length);
      for (final (i, path) in saved.indexed) {
        var index = 0;
        await for (final chunk in path.openRead()) {
          for (final byte in chunk) {
            if (byte != (round + i + index++) % 251) {
              fail('Wrong byte in file $i');
            }
          }
        }
        expect(index, lengths[i]);
      }
    }
    expect(model.selected.length, 5);
    debugPrint(
      'LAN round $round ${sender ? 'receipt confirmed' : '5 selected files verified, including 50000002 bytes'}',
    );
    await button('Done');
  }
}
