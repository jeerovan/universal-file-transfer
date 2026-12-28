// Optional documentation preview. Never export a live pairing capability.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('desktop home preview uses a non-pairing sample', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: const MainApp()));
    final panel = find.byWidgetPredicate(
      (w) => w is ListenableBuilder && w.listenable is TransferModel,
    );
    final model =
        tester.widget<ListenableBuilder>(panel).listenable as TransferModel;
    final sample =
        'Universal File Transfer preview. This sample cannot pair devices. ' *
        3;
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
    expect(find.text('Mint Falcon'), findsOneWidget);
    expect(find.text('Scan QR'), findsNothing);
    expect(find.text('Nearby devices'), findsOneWidget);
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
      final sample =
          'Universal File Transfer preview. This sample cannot pair devices. ' *
          3;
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
                  child: const MainApp(),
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
        // Let the initial platform connectivity event renew the invitation
        // before replacing it with a non-pairing, verifiable sample.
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
