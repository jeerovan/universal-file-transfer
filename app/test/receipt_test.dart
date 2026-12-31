import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/transfer_model.dart';

class _Receipt extends TransferModel {
  @override
  String get deviceName => 'Fixture';
  @override
  void start(Stream<void> changes) {}
}

void main() {
  const channel = MethodChannel('com.jeerovan.uft/files');
  late Directory folder;
  late File first, copy;
  late _Receipt model;
  late List<String> requests;
  late Future<bool> Function() respond;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('uft-receipt-');
    first = File(p.join(folder.path, 'report.txt'))..writeAsStringSync('one');
    copy = File(p.join(folder.path, 'report (1).txt'))
      ..writeAsStringSync('two');
    model = _Receipt()
      ..stage = Stage.complete
      ..sending = false
      ..items = [TransferItem('report.txt', 3)..saved = first];
    respond = () async => true;
    requests = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'open');
          requests.add(call.arguments as String);
          return respond();
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    folder.deleteSync(recursive: true);
  });
  Future<void> render(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ivoryTheme(Brightness.light),
        darkTheme: ivoryTheme(Brightness.dark),
        home: TransferPage(createModel: () => model),
      ),
    );
    expect(requests, isEmpty);
  }

  Future<void> tap(WidgetTester tester, String name) async {
    final label = find.text(name);
    await tester.ensureVisible(label);
    await tester.pump();
    await tester.tap(label.hitTestable());
    await tester.pump();
    for (
      var i = 0;
      i < 100 &&
          tester.any(find.byType(CircularProgressIndicator)) &&
          !tester.any(find.byType(AlertDialog));
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('single receipt opens the saved path once and stays available', (
    tester,
  ) async {
    await render(tester);
    final location = defaultTargetPlatform == TargetPlatform.iOS
        ? 'Files → GlobalSend'
        : 'Downloads';
    expect(find.textContaining(location), findsOneWidget);
    await tap(tester, 'report.txt');
    expect(requests, [first.path]);
    expect(find.text('Share or export'), findsNothing);
    expect(find.text('Done'), findsOneWidget);
  }, variant: TargetPlatformVariant.all(excluding: {TargetPlatform.fuchsia}));

  testWidgets(
    'mixed batch opens each saved copy by its final path, skips the rest',
    (tester) async {
      model.items = [
        TransferItem('skip.txt', 3)..selected = false,
        ...model.items,
        TransferItem('report.txt', 3)..saved = copy,
      ];
      await render(tester);
      await tap(tester, 'skip.txt');
      expect(requests, isEmpty);
      await tap(tester, 'report (1).txt');
      await tap(tester, 'report.txt');
      await tap(tester, 'skip.txt');
      expect(requests, [copy.path, first.path]);
      expect(find.text('Share or export'), findsNothing);
    },
  );

  testWidgets('failed open shows a message, then allows a retry', (
    tester,
  ) async {
    respond = () async => false;
    await render(tester);
    await tap(tester, 'report.txt');
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t open file'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    respond = () async => true;
    await tap(tester, 'report.txt');
    expect(requests, [first.path, first.path]);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets(
    'deleted file stays on the receipt and never reaches the system',
    (tester) async {
      await render(tester);
      first.deleteSync();
      await tap(tester, 'report.txt');
      await tester.pumpAndSettle();
      expect(find.textContaining('no longer available'), findsOneWidget);
      expect(requests, isEmpty);
      expect(find.text('Done'), findsOneWidget);
    },
  );

  testWidgets(
    'desktop does not run programs or shortcuts received from a peer',
    (tester) async {
      final program = File(p.join(folder.path, 'report.txt.EXE'))
        ..writeAsStringSync('one');
      final shortcut = File(p.join(folder.path, 'report.lnk'))
        ..writeAsStringSync('two');
      model.items = [
        TransferItem('report.txt.EXE', 3)..saved = program,
        TransferItem('report.lnk', 3)..saved = shortcut,
      ];
      await render(tester);
      for (final name in ['report.txt.EXE', 'report.lnk']) {
        await tap(tester, name);
        await tester.pumpAndSettle();
        expect(find.textContaining('For safety'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'Show in folder asks Finder for the parent and retries a declined open',
    (tester) async {
      await render(tester);
      await tap(tester, 'Show in folder');
      expect(requests, [folder.absolute.path]);
      expect(find.text('Done'), findsOneWidget);
      respond = () async => false;
      await tap(tester, 'Show in folder');
      await tester.pump(const Duration(milliseconds: 300));
      expect(requests, [folder.absolute.path, folder.absolute.path]);
      expect(find.textContaining('Check permissions'), findsOneWidget);
      expect(find.textContaining(folder.path), findsNothing);
      expect(model.stage, Stage.complete);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      respond = () async => true;
      await tap(tester, 'Show in folder');
      expect(requests, List.filled(3, folder.absolute.path));
      expect(find.textContaining('Check permissions'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets('native error details remain private', (tester) async {
    respond = () async =>
        throw PlatformException(code: 'error', message: first.path);
    await render(tester);
    await tap(tester, 'report.txt');
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t open file'), findsOneWidget);
    expect(find.textContaining(folder.path), findsNothing);
    expect(requests, [first.path]);
  });
}
