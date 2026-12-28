import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/qr_tools.dart';
import 'package:universal_file_transfer/transfer_model.dart';

class _Home extends TransferModel {
  _Home(DateTime Function() now) : super(clock: now);
  @override
  String get deviceName => 'Fixture';
  @override
  void start(Stream<void> changes) {}

  @override
  DateTime? qrExpiresAt;
  final scans = <String>[];
  @override
  Future<void> receive(String code) async => scans.add(code);
  @override
  Future<bool> canShareQr(Uint8List image) async =>
      identical(image, qr) && qrExpiresAt!.isAfter(clock());

  void disconnect() {
    qr = null;
    qrExpiresAt = null;
    note = hotspot;
    notifyListeners();
  }

  void display(String value, int seconds) {
    qr = renderCode(value);
    qrExpiresAt = clock().add(Duration(seconds: seconds));
    notifyListeners();
  }
}

class _Picker extends FileSelectorPlatform {
  int opens = 0;
  XFile? image;
  Completer<XFile?>? pending;
  String? savePath;
  int saves = 0;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    opens++;
    return pending == null ? image : await pending!.future;
  }

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    saves++;
    return savePath == null ? null : FileSaveLocation(savePath!);
  }
}

class _TooBig extends XFile {
  _TooBig() : super('oversize.png');
  @override
  Future<int> length() async => maxImageBytes + 1;
  bool read = false;
  @override
  Stream<Uint8List> openRead([int? start, int? end]) {
    read = true;
    return const Stream.empty();
  }

  @override
  Future<Uint8List> readAsBytes() async {
    read = true;
    return Uint8List(0);
  }
}

void main() {
  late _Home home;
  late _Picker picker;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026);
    home = _Home(() => now)..display('first', 125);
    final old = FileSelectorPlatform.instance;
    picker = _Picker();
    FileSelectorPlatform.instance = picker;
    addTearDown(() => FileSelectorPlatform.instance = old);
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

  final share = find.text('Share QR');
  final scan = find.text('Scan QR from file');
  VoidCallback onPress(WidgetTester tester, Finder label) => tester
      .widget<TextButton>(
        find.ancestor(
          of: label,
          matching: find.byWidgetPredicate((w) => w is TextButton),
        ),
      )
      .onPressed!;

  testWidgets(
    'countdown follows the actual deadline, renewal and network loss',
    (tester) async {
      await show(tester);
      expect(find.text('Expires in 2:05'), findsOneWidget);
      expect(share.hitTestable(), findsOneWidget);
      expect(scan.hitTestable(), findsOneWidget);
      now = now.add(const Duration(seconds: 70));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Expires in 0:55'), findsOneWidget);
      now = now.add(const Duration(seconds: 58));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Renewing QR…'), findsOneWidget);
      expect(share, findsNothing);
      home.display('replacement', 300);
      await tester.pump();
      expect(find.text('Expires in 5:00'), findsOneWidget);
      home.disconnect();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Turn on a Wi-Fi hotspot'), findsOneWidget);
      expect(find.textContaining('Expires in'), findsNothing);
      expect(share, findsNothing);
      expect(scan, findsOneWidget);
      expect(find.text('Scan QR'), findsOneWidget);
    },
  );

  testWidgets('small screen supports larger QR action labels and camera', (
    tester,
  ) async {
    await show(tester);
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();
    for (final label in [share, scan]) {
      await tester.ensureVisible(label);
      await tester.pump();
      expect(label.hitTestable(), findsOneWidget);
      expect(find.text('Scan QR').hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('only one QR chooser can run, cancellation permits retry', (
    tester,
  ) async {
    await show(tester);
    picker.pending = Completer<XFile?>();
    final start = onPress(tester, scan);
    start();
    start();
    await tester.pump();
    expect(picker.opens, 1);
    picker.pending!.complete(null);
    await tester.pump();
    await tester.tap(scan);
    await tester.pump();
    expect(picker.opens, 2);
    expect(home.scans, isEmpty);
    expect(share, findsOneWidget);
  });

  testWidgets('reject a large image before reading any bytes and allow retry', (
    tester,
  ) async {
    await show(tester);
    final file = _TooBig();
    picker.image = file;
    await tester.tap(scan);
    await tester.pump();
    expect(file.read, isFalse);
    expect(find.textContaining('12 MiB'), findsOneWidget);
    expect(home.scans, isEmpty);
    picker.image = null;
    await tester.tap(scan);
    await tester.pump();
    expect(picker.opens, 2);
  });

  testWidgets('invalid image can be retried with a real invitation PNG', (
    tester,
  ) async {
    await show(tester);
    final original = home.qr;
    final code = Invitation.issue(
      [('10.0.0.2', 12345)],
      List.filled(32, 1),
      now,
      session: true,
    ).encode();
    Future<void> choose(Uint8List data) async {
      picker.image = XFile.fromData(data);
      await tester.runAsync(() => tester.tap(scan));
      for (var i = 0; i < 100; i++) {
        await tester.pump();
        if (home.scans.isNotEmpty ||
            find.textContaining('clear PNG').evaluate().isNotEmpty &&
                picker.opens == 1) {
          return;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
      }
      fail('QR selection did not finish');
    }

    await choose(Uint8List(10));
    expect(find.textContaining('clear PNG'), findsOneWidget);
    expect(home.scans, isEmpty);
    expect(identical(original, home.qr), isTrue);
    await choose(renderCode(code));
    expect(picker.opens, 2);
    expect(home.scans.length, 1);
    expect(home.scans.single == code, isTrue);
    expect(home.sources, isEmpty);
  });

  test(
    'unrelated and expired QR images are rejected before connection',
    () async {
      addTearDown(home.dispose);
      picker.image = XFile.fromData(renderCode('other app'));
      await expectLater(pickQrFile(home.clock), throwsFormatException);
      final old = Invitation.issue(
        [('10.0.0.2', 12345)],
        List.filled(32, 1),
        now.subtract(Invitation.lifetime),
        session: true,
      );
      picker.image = XFile.fromData(renderCode(old.encode()));
      await expectLater(pickQrFile(home.clock), throwsA(isA<Expired>()));
    },
  );

  testWidgets(
    'stale taps cannot share and a new tap shares only the displayed PNG',
    (tester) async {
      await show(tester);
      const channel = MethodChannel('dev.fluttercommunity.plus/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      final paths = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        paths.add((args['paths'] as List).single as String);
        expect(args['mimeTypes'], ['image/png']);
        expect(args['text'], isNull);
        return '';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final folder = await tester.runAsync(
        () => Directory.systemTemp.createTemp('uft-share-test-'),
      );
      final output = File(p.join(folder!.path, 'saved.png'));
      addTearDown(() => folder.delete(recursive: true));
      picker.savePath = output.path;
      final oldTap = onPress(tester, share);
      now = home.qrExpiresAt!;
      oldTap();
      await tester.pump();
      home.display('new', 300);
      oldTap();
      await tester.pump();
      oldTap();
      await tester.pump();
      expect(paths.length + picker.saves, 0);
      await tester.runAsync(() async {
        await tester.tap(share);
        for (
          var i = 0;
          i < 100 &&
              paths.isEmpty &&
              (!await output.exists() ||
                  await output.length() != home.qr!.length);
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(paths.length + picker.saves, 1);
        final file = paths.isEmpty ? output : File(paths.single);
        final displayed =
            tester.widget<Image>(find.byType(Image)).image as MemoryImage;
        expect(await file.readAsBytes(), orderedEquals(displayed.bytes));
      });
      await tester.pump();
      expect(share, findsOneWidget);
      expect(home.stage, Stage.home);
    },
  );
}
