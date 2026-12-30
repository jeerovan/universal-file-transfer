import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

const _words = 'abandon ability able about above absent';
const _longWords = 'abstract accident acoustic announce attitude business';

class _Ethernet extends WifiDiscovery {
  _Ethernet()
    : super(readLinks: () async => [WifiLink.parse('192.168.2.3/24')!]);
  @override
  final peers = [
    WifiPeer(('192.168.2.4', 6000), 'p' * 44, 'linux', name: 'Desk fixture'),
  ];
}

class _Home extends TransferModel {
  _Home(DateTime Function() now) : super(clock: now, discovery: _Ethernet());

  @override
  String get deviceName => 'Fixture';
  @override
  void start(Stream<void> changes) {}
  @override
  DateTime? qrExpiresAt;
  @override
  String? joiningCode;
  @override
  bool get internetReady => joiningCode != null;
  @override
  bool get internetOnly => false;

  final submissions = <String>[];
  late final pending = Completer<String?>();

  @override
  Future<String?> joinByCode(String raw) {
    submissions.add(raw);
    return pending.future;
  }

  void disconnect() {
    qr = null;
    qrExpiresAt = null;
    joiningCode = null;
    note = hotspot;
    notifyListeners();
  }

  void display(String value, int seconds) {
    note = '';
    qr = renderCode(value);
    joiningCode = value;
    qrExpiresAt = clock().add(Duration(seconds: seconds));
    notifyListeners();
  }

  void displayLocal() {
    joiningCode = null;
    qr = renderCode('local only');
    notifyListeners();
  }
}

void main() {
  late _Home home;
  late DateTime now;
  final field = find.byType(TextField);
  final join = find.text('Join');
  final shortcutHint = find.textContaining('first four letters');
  final scan = find.text('Scan QR');
  final qr = find.byType(Image);

  void expectJoin(bool visible) {
    final count = visible ? findsOneWidget : findsNothing;
    expect(field, count);
    expect(join, count);
    expect(find.text('Other device’s six words'), count);
  }

  setUp(() {
    now = DateTime.utc(2026);
    home = _Home(() => now)..display(_words, 125);
  });

  Future<void> show(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ivoryTheme(Brightness.dark),
        home: TransferPage(createModel: () => home),
      ),
    );
  }

  group('copy joining words', () {
    final writes = <String>[];
    var failNext = false;

    setUp(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      writes.clear();
      failNext = false;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          writes.add(call.arguments['text'] as String);
          if (failNext) {
            failNext = false;
            throw PlatformException(code: 'clipboard_unavailable');
          }
        }
        return null;
      });
    });

    testWidgets('a tap copies all six words without joining', (tester) async {
      await show(tester);
      expect(writes, isEmpty);
      await tester.tap(find.text(_words));
      await tester.pump();
      expect(writes, [_words]);
      expect(home.submissions, isEmpty);
      expect(find.text('Joining code copied'), findsOneWidget);
    });

    testWidgets('each mouse click copies the renewed words, not the draft', (
      tester,
    ) async {
      await show(tester);
      tester.view.physicalSize = const Size(1200, 900);
      await tester.pump();
      await tester.enterText(field, 'other device');
      home.display(_longWords, 300);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(writes, isEmpty);
      for (var count = 1; count <= 2; count++) {
        await tester.tap(find.text(_longWords), kind: PointerDeviceKind.mouse);
        await tester.pump();
        expect(writes, List.filled(count, _longWords));
      }
      expect(find.text('other device'), findsOneWidget);
      expect(home.submissions, isEmpty);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Joining code copied'), findsNothing);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a press cannot carry over to a new invitation', (
      tester,
    ) async {
      await show(tester);
      final press = await tester.startGesture(
        tester.getCenter(find.text(_words)),
      );
      home.display(_longWords, 300);
      await tester.pump();
      await press.up();
      await tester.pump();
      expect(writes, isEmpty);
      await tester.tap(find.text(_longWords));
      await tester.pump();
      expect(writes, [_longWords]);
    });

    testWidgets(
      'a clipboard error allows a retry without a false confirmation',
      (tester) async {
        await show(tester);
        failNext = true;
        await tester.tap(find.text(_words));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Joining code copied'), findsNothing);
        expect(
          find.text('Couldn’t copy the joining code. Try again.'),
          findsOneWidget,
        );
        await tester.tap(find.text(_words));
        await tester.pump();
        expect(writes, [_words, _words]);
        expect(find.text('Joining code copied'), findsOneWidget);
      },
    );
  });

  testWidgets('pairing keeps the big QR between the status and joining code', (
    tester,
  ) async {
    await show(tester);
    final code = find.text(_words);
    expect(tester.getSize(qr), const Size.square(316));
    expect(
      tester.getBottomLeft(find.text('Local network or internet')).dy,
      lessThanOrEqualTo(tester.getTopLeft(qr).dy),
    );
    expect(
      tester.getBottomLeft(find.text('Expires in 2:05')).dy,
      lessThanOrEqualTo(tester.getTopLeft(qr).dy),
    );
    expect(
      tester.getTopLeft(code).dy,
      greaterThan(tester.getBottomLeft(qr).dy),
    );
    expect(
      tester.getTopLeft(field).dy,
      greaterThan(tester.getBottomLeft(code).dy),
    );
    expect(tester.getCenter(join).dy, closeTo(tester.getCenter(field).dy, 1));
    expect(
      tester.getCenter(join).dx,
      greaterThan(tester.getTopRight(field).dx),
    );
    expect(
      tester.getTopLeft(scan).dy,
      greaterThan(tester.getBottomLeft(field).dy),
    );
    expect(find.text('Share QR'), findsNothing);
    expect(find.text('Scan QR from file'), findsNothing);
    expect(shortcutHint, findsNothing);
  });

  testWidgets('countdown follows the deadline, renewal and network loss', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Expires in 2:05'), findsOneWidget);
    expectJoin(true);
    now = now.add(const Duration(seconds: 70));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Expires in 0:55'), findsOneWidget);
    now = now.add(const Duration(seconds: 58));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Renewing QR…'), findsOneWidget);
    expect(find.text(_words), findsNothing);
    expectJoin(false);
    expect(qr, findsNothing);
    home.display(_longWords, 300);
    await tester.pump();
    expect(find.text('Expires in 5:00'), findsOneWidget);
    expect(find.text(_longWords), findsOneWidget);
    expect(qr, findsOneWidget);
    expectJoin(true);
    home.disconnect();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Turn on a Wi-Fi hotspot'), findsOneWidget);
    expect(find.textContaining('Expires in'), findsNothing);
    expect(find.text(_longWords), findsNothing);
    expectJoin(false);
    expect(scan, findsOneWidget);
    home.displayLocal();
    await tester.pump();
    expect(qr, findsOneWidget);
    expectJoin(false);
    home.display(_words, 300);
    await tester.pump();
    expectJoin(true);
  });

  testWidgets(
    'Join and keyboard Done submit once and allow retry after an error',
    (tester) async {
      await show(tester);
      expect(find.text('Other device’s six words'), findsOneWidget);
      expect(shortcutHint, findsNothing);
      await tester.enterText(field, 'partial');
      await tester.pumpAndSettle();
      expect(join.hitTestable(), findsOneWidget);
      await tester.tap(join);
      expect(home.submissions, ['partial']);
      await tester.tap(join);
      await tester.pump();
      expect(home.submissions, ['partial']);
      home.pending.complete('Enter all six words.');
      await tester.pump();
      expect(find.text('Enter all six words.'), findsOneWidget);
      const input = 'abst-acci-acou-anno-atti-busi';
      await tester.enterText(field, input);
      await tester.pump();
      expect(find.text('Enter all six words.'), findsNothing);
      expect(shortcutHint, findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(home.submissions, ['partial', input]);
    },
  );

  testWidgets(
    'a draft survives QR loss, replacement, rotation and the keyboard',
    (tester) async {
      await show(tester);
      await tester.ensureVisible(field);
      await tester.enterText(field, 'abst acci');
      final editing = tester.widget<EditableText>(find.byType(EditableText));
      final selection = editing.controller.selection;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(field.hitTestable(), findsOneWidget);
      expect(join.hitTestable(), findsOneWidget);
      home.display(_longWords, 300);
      await tester.pump();
      expect(find.text('abst acci'), findsOneWidget);
      expect(editing.focusNode.hasFocus, isTrue);
      home.disconnect();
      await tester.pump();
      expectJoin(false);
      expect(tester.testTextInput.isVisible, isFalse);
      home.display(_longWords, 300);
      tester.view.physicalSize = const Size(844, 390);
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text(_longWords), findsOneWidget);
      expect(find.text('abst acci'), findsOneWidget);
      final restored = tester.widget<EditableText>(find.byType(EditableText));
      expect(restored.controller.selection, selection);
      expect(restored.focusNode.hasFocus, isFalse);
      await tester.ensureVisible(field);
      await tester.pump();
      expect(join.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small screen allows large words, Join and the camera', (
    tester,
  ) async {
    home.display(_longWords, 300);
    await show(tester);
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();
    for (final target in [find.text(_longWords), field, join]) {
      await tester.ensureVisible(target);
      await tester.pump();
      expect(target.hitTestable(), findsOneWidget);
      expect(scan.hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop keeps a large QR, code entry and nearby devices', (
    tester,
  ) async {
    await show(tester);
    tester.view.physicalSize = const Size(1200, 900);
    await tester.pump();
    expect(tester.getSize(qr), const Size.square(330));
    expectJoin(true);
    home.displayLocal();
    await tester.pump();
    expect(find.text(_words), findsNothing);
    expect(find.text('Local network'), findsOneWidget);
    expect(qr, findsOneWidget);
    expect(find.textContaining('Expires in'), findsOneWidget);
    expect(scan, findsNothing);
    expectJoin(false);
    expect(shortcutHint, findsNothing);
    final nearby = find.text('Nearby devices');
    expect(find.text('Desk fixture'), findsOneWidget);
    expect(
      tester.getTopLeft(nearby).dy,
      greaterThan(tester.getBottomLeft(qr).dy),
    );
    home.display(_words, 300);
    await tester.pump();
    expectJoin(true);
    tester.view.physicalSize = const Size(320, 420);
    await tester.pump();
    await tester.ensureVisible(join);
    await tester.pump();
    expect(join.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.desktop());
}
