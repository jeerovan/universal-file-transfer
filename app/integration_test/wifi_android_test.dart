// Opt in with UFT_ADB_DEVICE pointing to an authorized, unlocked Android
// test device on the same Wi-Fi. ADB drives only the phone UI. Pairing
// uses the app's real advertisements, list, TLS and approval screens.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/main.dart' as app;
import 'package:universal_file_transfer/transfer_model.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final device = Platform.environment['UFT_ADB_DEVICE'];
  testWidgets('Wi-Fi pairing with an authorized Android test device', (
    tester,
  ) async {
    const package = 'com.jeerovan.universal_file_transfer';
    Future<String> shell(List<String> args) async {
      final result = await Process.run('adb', [
        '-s',
        device!,
        'shell',
        '-tt',
        ...args,
      ]).timeout(const Duration(seconds: 8));
      if (result.exitCode != 0) throw StateError('Device UI unavailable');
      return result.stdout as String;
    }

    Future<String> screen() async {
      for (var attempt = 0; attempt < 3; attempt++) {
        final xml = await shell([
          'uiautomator',
          'dump',
          '--compressed',
          '/dev/tty',
        ]);
        if (xml.contains('package="$package"')) {
          expect(
            xml.contains('Session log') || xml.contains('Copy log'),
            isFalse,
            reason: 'Android session controls stay out of the UI',
          );
          return xml;
        }
        if (xml.contains('<node')) break;
        // A sleeping display can yield an empty tree during a long test.
        await shell(['input', 'keyevent', '224']);
        await tester.pump(const Duration(milliseconds: 500));
      }
      throw StateError('Test app must be visible on the phone');
    }

    Future<void> tap(String xml, String label, {bool fileRow = false}) async {
      final button = RegExp(r'<node [^>]+>')
          .allMatches(xml)
          .map((m) => m[0]!)
          .where(
            (node) =>
                node.contains('package="$package"') &&
                node.contains('clickable="true"') &&
                node.contains('enabled="true"') &&
                (node.contains('content-desc="$label"') ||
                    node.contains('text="$label"') ||
                    (fileRow && node.contains(label))),
          )
          .single;
      final match = RegExp(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
          .firstMatch(button)!;
      int mid(int i) => (int.parse(match[i]!) + int.parse(match[i + 2]!)) ~/ 2;
      await shell(['input', 'tap', mid(1).toString(), mid(2).toString()]);
    }

    Future<void> waitFor(bool Function() condition, String action) async {
      final deadline = DateTime.now().add(const Duration(seconds: 18));
      while (!condition() && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(condition(), isTrue, reason: action);
    }

    final link = await shell(['ip', '-o', '-4', 'addr', 'show', 'wlan0']);
    final ip = RegExp(r'\binet\s+([0-9.]+)/').firstMatch(link)?.group(1);
    expect(ip != null, isTrue, reason: 'Android Wi-Fi link');
    await shell(['input', 'keyevent', '224']);
    expect((await screen()).contains('Scan QR'), isTrue, reason: 'Phone home');
    app.main();
    await tester.pump();
    final model = tester
        .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
        .map((w) => w.listenable)
        .whereType<TransferModel>()
        .single;
    final discovery = model.discovery!;
    String reason() => model.lastStop?.message ?? model.note;
    void state() {
      debugPrint(
        'Wi-Fi stage=${model.stage.name} '
        'code=${model.comparison != null} '
        'rejected=${reason().contains("declined")} '
        'routeError=${reason().contains("hotspot")} '
        'certError=${reason().contains("verify")}',
      );
    }

    model.addListener(state);
    addTearDown(() => model.removeListener(state));
    await waitFor(
      () => discovery.state == DiscoveryState.listening,
      'Wi-Fi active',
    );
    WifiPeer? phone() => discovery.peers
        .where((p) => p.platform == 'android' && p.endpoint.$1 == ip)
        .firstOrNull;
    await waitFor(() => phone() != null, 'Phone announcement received');
    debugPrint('Wi-Fi Android announcement received');
    final phoneName = phone()!.name;
    expect(phoneName != null, isTrue, reason: 'Android name advertised');
    final entry = find.text(phone()!.label);
    await tester.ensureVisible(entry);
    await tester.pump();
    await tester.tap(entry);
    await waitFor(
      () => model.comparison != null || model.lastStop != null,
      'Desktop matching code',
    );
    var xml = '';
    for (var i = 0; i < 3 && model.comparison != null; i++) {
      await tester.pump(const Duration(milliseconds: 900));
      xml = await screen();
      if (xml.contains('Allow') && xml.contains('Decline')) break;
    }
    await tester.pump();
    final code = model.comparison;
    debugPrint(
      'Wi-Fi pending=${model.stage.name} '
      'desktop=${code != null && find.text(code).evaluate().length == 1} '
      'phone=${xml.contains("Decline")} '
      'matches=${code != null && xml.contains(code)} '
      'rejected=${reason().contains("declined")} '
      'routeError=${reason().contains("hotspot")}',
    );
    expect(
      code != null &&
          xml.contains(code) &&
          find.text(code).evaluate().length == 1,
      isTrue,
      reason: 'Same code on both devices',
    );
    expect(model.paired, isFalse);
    expect(
      xml.contains(model.deviceName!),
      isTrue,
      reason: 'Desktop name in request',
    );
    expect(find.text('Choose files'), findsNothing);
    await tap(xml, 'Allow');
    await waitFor(() => model.paired, 'Approval paired desktop');
    await waitFor(
      () => find.text('Choose files').evaluate().length == 1,
      'Windows ready',
    );
    expect(discovery.peers, isEmpty);
    expect(discovery.state, isNot(DiscoveryState.listening));
    var paired = await screen();
    if (!paired.contains('Choose files')) paired = await screen();
    expect(paired.contains('Choose files'), isTrue);
    expect(
      model.peerName == phoneName && paired.contains(model.deviceName!),
      isTrue,
    );
    debugPrint('Wi-Fi names verified on both devices');
    expect(find.text('Choose files'), findsOneWidget);
    debugPrint('Wi-Fi matching codes and explicit Android approval verified');
    // Opt in to sending a small generated image and invoking a native viewer.
    if (Platform.environment['UFT_OPEN_CHECK'] == '1') {
      final tmp = await Directory.systemTemp.createTemp('uft-open-');
      addTearDown(() => tmp.delete(recursive: true));
      const name = 'UFT-viewer-test.png';
      final file = await File(p.join(tmp.path, name)).writeAsBytes(
        img.encodePng(
          img.fill(
            img.Image(width: 32, height: 32),
            color: img.ColorRgb8(56, 100, 82),
          ),
        ),
      );
      await model.selectFiles([file]);
      await waitFor(() => tester.any(find.text('Send file')), 'File ready');
      await tester.tap(find.text('Send file'));
      await waitFor(() => model.stage == Stage.review, 'Waiting for approval');
      var offer = await screen();
      if (!offer.contains('Accept and save')) offer = await screen();
      expect(offer.contains(name), isTrue, reason: 'Fixture in phone offer');
      await tap(offer, 'Accept and save');
      await waitFor(
        () => model.stage == Stage.complete,
        'Android verified save',
      );
      final receipt = await screen();
      expect(receipt.contains('File saved') && receipt.contains(name), isTrue);
      expect(receipt.contains('Share or export'), isFalse);
      debugPrint('Wi-Fi image receipt verified');
      await tap(receipt, name, fileRow: true);
      await tester.pump(const Duration(seconds: 1));
      final activities = await shell(['dumpsys', 'activity', 'activities']);
      final opened =
          activities.contains('android.intent.action.VIEW') &&
          activities.contains('content://$package.received/') &&
          activities.contains(name);
      expect(opened, isTrue, reason: 'Read-only image VIEW intent');
      debugPrint('Wi-Fi image viewer or chooser opened');
      await shell(['input', 'keyevent', '4']);
      await tester.pump(const Duration(milliseconds: 800));
      final returned = await screen();
      expect(returned.contains(name), isTrue);
      await tap(returned, 'Done');
      await tester.tap(find.text('Done'));
      await waitFor(
        () => model.stage == Stage.paired,
        'Session remains paired',
      );
      paired = await screen();
    }
    await tap(paired, 'Disconnect');
    await waitFor(() => !model.paired, 'Android disconnect ended the session');
    await waitFor(
      () =>
          model.stage == Stage.home &&
          model.qr != null &&
          discovery.state == DiscoveryState.listening,
      'Desktop restored QR and Wi-Fi discovery automatically',
    );
    await tester.pump();
    expect(find.text('Nearby devices'), findsOneWidget);
    expect(find.text('Pair again'), findsNothing);
    expect(find.text('Done'), findsNothing);
    var home = await screen();
    if (!home.contains('Scan QR')) home = await screen();
    expect(home.contains('Scan QR'), isTrue);
    expect(home.contains('Pair again'), isFalse);
    debugPrint('Wi-Fi both devices returned to pairing without a result tap');
  }, skip: device == null);
}
