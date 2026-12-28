import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/transfer_model.dart';
import 'package:universal_file_transfer/wifi.dart';

class _Offline extends TransferModel {
  _Offline() : super(discovery: platformDiscovery(), addresses: () async => []);
  @override
  void start(Stream<void> changes) => super.start(const Stream.empty());
  @override
  String get deviceName => 'Test device';
}

void main() {
  void expectNoHistory() {
    expect(find.text('Session log'), findsNothing);
    expect(find.byTooltip('Session log'), findsNothing);
    expect(find.byIcon(Icons.history_rounded), findsNothing);
    expect(find.text('Copy log'), findsNothing);
  }

  testWidgets(
    'Cancel keeps verified files accessible without session history',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = mobile
          ? const Size(360, 740)
          : const Size(850, 720);
      addTearDown(tester.view.reset);
      final model = _Offline();
      final folder = Directory.systemTemp.createTempSync('uft-home-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final verified = File(p.join(folder.path, 'complete.txt'))
        ..writeAsStringSync('done');
      const channel = MethodChannel('com.jeerovan.uft/files');
      final opened = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'open');
        opened.add(call.arguments as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ivoryTheme(Brightness.light),
          home: TransferPage(createModel: () => model),
        ),
      );
      final wire = StreamController<Object>.broadcast();
      final session = FileSession.dataChannel(
        initiator: false,
        messages: wire.stream,
        send: (_) async {},
        disconnect: () async {},
      );
      await model.attachChannel(session, 'sample');
      await tester.pump();
      expect(find.text('Choose files'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      expectNoHistory();
      // Render one already verified file and one incomplete file. No platform
      // picker is invoked by this test.
      model
        ..sending = false
        ..items = [
          TransferItem('complete.txt', 4)..saved = verified,
          TransferItem('unfinished.txt', 4),
        ];
      session.report!(Phase.transferring, 5);
      await tester.pump();
      await tester.ensureVisible(find.text('Cancel'));
      expectNoHistory();
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(model.stage, Stage.home);
      expect(find.text('Pair again'), findsNothing);
      expect(find.text('Done'), findsNothing);
      expect(find.text('Transfer stopped'), findsNothing);
      expect(find.text('Transfer cancelled.'), findsOneWidget);
      expect(find.text('Turn on a Wi-Fi hotspot'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.text(mobile ? 'Scan QR' : 'Nearby devices'), findsOneWidget);
      expect(find.text('Share or export'), findsNothing);
      if (!mobile) expect(find.text('Show in folder'), findsOneWidget);
      expectNoHistory();
      expect(find.text('unfinished.txt'), findsNothing);
      expect(model.lastStop!.files.single, same(verified));
      expect(opened, isEmpty);
      await tester.ensureVisible(find.text('complete.txt'));
      await tester.pump();
      await tester.tap(find.text('complete.txt').hitTestable());
      for (var i = 0; i < 100 && opened.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(opened, [verified.path]);
      expect(model.stage, Stage.home);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(wire.hasListener, isFalse);
      unawaited(wire.close());
      await tester.pump();
      expect(wire.isClosed, isTrue);
    },
    variant: TargetPlatformVariant.all(excluding: {TargetPlatform.fuchsia}),
  );
}
