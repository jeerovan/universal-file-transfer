// Optional documentation preview. Never export a live pairing capability.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:universal_file_transfer/device_name.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

// No listener or real credentials are ever created for a documentation preview.
class _Preview extends TransferModel {
  _Preview()
    : super(
        names: DeviceNames(() async => Directory.systemTemp),
        discovery: WifiDiscovery(readLinks: () async => []),
      );
  @override
  void start(Stream<void> changes) {
    qr = renderCode('GlobalSend preview');
  }

  @override
  bool get internetReady => true;
  @override
  bool get internetOnly => false;
  @override
  String get joiningCode => 'apple river planet garden ocean sun';
  @override
  DateTime get qrExpiresAt =>
      clock().add(const Duration(minutes: 4, seconds: 28));
}

Widget _previewApp() => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: ivoryTheme(Brightness.light),
  darkTheme: ivoryTheme(Brightness.dark),
  home: TransferPage(createModel: _Preview.new),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final sample = 'GlobalSend preview. This sample cannot pair devices. ' * 3;
  testWidgets('desktop home preview uses a non-pairing sample', (tester) async {
    final key = GlobalKey();
    // Show the entire pairing panel even on a short test display.
    await tester.pumpWidget(
      FittedBox(
        child: SizedBox(
          width: 1024,
          height: 944,
          child: RepaintBoundary(key: key, child: _previewApp()),
        ),
      ),
    );
    final panel = find.byWidgetPredicate(
      (w) => w is ListenableBuilder && w.listenable is TransferModel,
    );
    final model =
        tester.widget<ListenableBuilder>(panel).listenable as TransferModel;
    final demo = renderCode(sample);
    await tester.pump(const Duration(milliseconds: 600));
    for (var n = 0; n < 100 && model.qr == null; n++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(model.qr, isNotNull);
    model.pauseDiscovery(true);
    model.names!.value = 'Mint Falcon';
    model.discovery!.state = DiscoveryState.listening;
    model.qr = demo;
    tester.element(panel).markNeedsBuild();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final image = tester.widget<Image>(find.byType(Image));
    expect(identical((image.image as MemoryImage).bytes, demo), isTrue);
    expect(model.discovery!.peers, isEmpty);
    expect(find.text('GlobalSend'), findsOneWidget);
    expect(find.text('Mint Falcon'), findsOneWidget);
    expect(find.text('Scan QR'), findsNothing);
    expect(find.text('Nearby devices'), findsOneWidget);
    expect(find.text('Encrypted').hitTestable(), findsOneWidget);
    final paint =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final preview = await paint.toImage();
    final bytes = await preview.toByteData(format: ui.ImageByteFormat.png);
    preview.dispose();
    expect(readCode(bytes!.buffer.asUint8List()) == sample, isTrue);
    final output = Platform.environment['UFT_PREVIEW_FILE'];
    if (output != null) {
      await File(output).writeAsBytes(bytes.buffer.asUint8List(), flush: true);
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('phone layout and QR readback in ${brightness.name}', (
      tester,
    ) async {
      const size = Size(390, 844);
      final demo = renderCode(sample);
      final key = GlobalKey();
      final original = debugDefaultTargetPlatformOverride;
      try {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        await tester.pumpWidget(
          FittedBox(
            child: SizedBox.fromSize(
              size: size,
              child: RepaintBoundary(
                key: key,
                child: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    platformBrightness: brightness,
                  ),
                  child: _previewApp(),
                ),
              ),
            ),
          ),
        );
        final panel = find.byWidgetPredicate(
          (w) => w is ListenableBuilder && w.listenable is TransferModel,
        );
        final model =
            tester.widget<ListenableBuilder>(panel).listenable as TransferModel;
        // Replace the placeholder with the sample used for QR readback.
        await tester.pump(const Duration(milliseconds: 600));
        for (var n = 0; n < 100 && model.qr == null; n++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(model.qr, isNotNull);
        model.pauseDiscovery(true);
        model.names!.value = 'Mint Falcon';
        model.qr = demo;
        tester.element(panel).markNeedsBuild();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        void checkSample() {
          final image = tester.widget<Image>(find.byType(Image));
          expect(identical((image.image as MemoryImage).bytes, demo), isTrue);
          expect(model.discovery!.peers, isEmpty);
          expect(find.text('GlobalSend'), findsOneWidget);
          expect(find.text('Mint Falcon'), findsOneWidget);
          expect(find.text('Scan QR'), findsOneWidget);
          expect(find.text('Nearby devices'), findsNothing);
        }

        checkSample();
        final paint =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final preview = await paint.toImage(pixelRatio: 2);
        final data = await preview.toByteData(format: ui.ImageByteFormat.png);
        preview.dispose();
        checkSample();
        final bytes = data!.buffer.asUint8List();
        expect(readCode(bytes) == sample, isTrue);
        final folder = Platform.environment['UFT_PHONE_PREVIEWS'];
        if (folder != null) {
          await File('$folder/mobile-ivory-${brightness.name}.png')
              .writeAsBytes(bytes, flush: true);
        }
      } finally {
        debugDefaultTargetPlatformOverride = original;
      }
    });
  }
}
