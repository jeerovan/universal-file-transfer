import 'dart:async';
import 'dart:convert';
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
  _Offline({this.network = const Stream.empty()})
    : super(discovery: platformDiscovery(), addresses: () async => []);
  final Stream<void> network;
  @override
  void start(Stream<void> changes) => super.start(network);
  @override
  String get deviceName => 'Test device';
}

class _LocalReceiver extends _Offline {
  _LocalReceiver(this.peerName);
  @override
  final String? peerName;
  @override
  bool get paired => true;
  @override
  void start(Stream<void> changes) {}

  void stopReceiving() {
    stage = Stage.stopped;
    notifyListeners();
  }
}

void main() {
  void expectPeerOnly(String? name, String pair) {
    for (final text in ['You are the', 'Paired device', 'WebRTC', pair]) {
      expect(find.textContaining(text), findsNothing);
    }
    if (name != null) expect(find.text(name), findsOneWidget);
  }

  for (final name in ['Willow Laptop', null]) {
    testWidgets('local receiver status with peer name $name', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.reset);
      final model = _LocalReceiver(name)
        ..pair = 'SAMPLE'
        ..stage = Stage.transferring
        ..sending = false
        ..items = [TransferItem('sample.pdf', 100)]
        ..size = 100
        ..bytes = 50;
      await tester.pumpWidget(
        MaterialApp(
          theme: ivoryTheme(Brightness.light),
          home: TransferPage(createModel: () => model),
        ),
      );
      expect(find.text('Receiving file'), findsOneWidget);
      expectPeerOnly(name, model.pair);
      expect(find.textContaining('50 B of 100 B'), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);

      model.stopReceiving();
      await tester.pump();
      expect(find.text('Transfer stopped'), findsOneWidget);
      expectPeerOnly(name, model.pair);
      expect(find.text('Try again'), findsNothing);
    });
  }

  void expectNoHistory() {
    expect(find.text('Session log'), findsNothing);
    expect(find.byTooltip('Session log'), findsNothing);
    expect(find.byIcon(Icons.history_rounded), findsNothing);
    expect(find.text('Copy log'), findsNothing);
  }

  testWidgets(
    'Cancel drains the batch and Done returns to the same paired device',
    (tester) async {
      final model = _Offline();
      final folder = Directory.systemTemp.createTempSync('uft-cancel-ui-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File(p.join(folder.path, 'sample.bin'))
        ..writeAsBytesSync(Uint8List(600000));
      await tester.pumpWidget(
        MaterialApp(
          theme: ivoryTheme(Brightness.dark),
          home: TransferPage(createModel: () => model),
        ),
      );
      late StreamController<Object> wire;
      String? marker;
      await tester.runAsync(() async {
        wire = StreamController<Object>();
        final sending = Completer<void>();
        final session = FileSession.dataChannel(
          initiator: true,
          peerName: 'Maple Phone',
          messages: wire.stream,
          send: (packet) async {
            if (packet is String) {
              final message = jsonDecode(packet) as Map<String, dynamic>;
              if (message['op'] == 'offer') {
                wire.add(
                  jsonEncode({
                    'id': message['id'],
                    'op': 'accept',
                    'batchCancel': true,
                    'files': (message['files'] as Map).keys.toList(),
                  }),
                );
              } else if (message['op'] == 'cancel') {
                marker = packet;
              }
            } else if (!sending.isCompleted) {
              sending.complete();
            }
          },
          disconnect: () async {},
        );
        await model.attachChannel(session, 'original');
        await model.selectFiles([file]);
        await model.send();
        await sending.future.timeout(const Duration(seconds: 5));
      });
      await tester.pump();
      expect(model.bytes, greaterThan(0));
      expect(find.text('Sending file'), findsOneWidget);
      expectPeerOnly('Maple Phone', 'original');
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Cancelling…'), findsOneWidget);
      expect(model.paired, isTrue);
      expect(model.canRetry, isFalse);
      await tester.runAsync(() async {
        wire.add(marker!);
        for (var i = 0; i < 100 && !model.canRetry; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
      expect(find.text('Try again'), findsOneWidget);
      expect(
        find.text('Transfer cancelled. You’re still paired.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(find.text('Choose files'), findsOneWidget);
      expect(model.pair, 'original');
      expectPeerOnly('Maple Phone', 'original');
      expectNoHistory();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => wire.close());
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );

  testWidgets(
    'Cancel with a legacy peer keeps verified files accessible on home',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = mobile
          ? const Size(360, 740)
          : const Size(850, 720);
      addTearDown(tester.view.reset);
      final changes = StreamController<void>.broadcast(sync: true);
      addTearDown(changes.close);
      final model = _Offline(network: changes.stream);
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
      expect(find.text('Receiving files'), findsOneWidget);
      expectPeerOnly(null, 'sample');
      await tester.ensureVisible(find.text('Cancel'));
      expectNoHistory();
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(model.stage, Stage.home);
      expect(find.text('Pair again'), findsNothing);
      expect(find.text('Done'), findsNothing);
      expect(find.text('Transfer stopped'), findsNothing);
      expect(find.text('Transfer cancelled.'), findsOneWidget);
      changes.add(null);
      // An unrelated QR refresh can supersede the debounced network refresh.
      unawaited(model.refresh());
      await tester.pump(const Duration(milliseconds: 180));
      expect(find.text('Transfer cancelled.'), findsNothing);
      expect(find.text('Turn on a Wi-Fi hotspot'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.text(mobile ? 'Scan QR' : 'Nearby devices'), findsOneWidget);
      expect(find.text('Share or export'), findsNothing);
      if (!mobile) expect(find.text('Show in folder'), findsOneWidget);
      expectNoHistory();
      expect(find.text('unfinished.txt'), findsNothing);
      expect(model.lastStop!.files.single, same(verified));
      expect(opened, isEmpty);
      if (mobile) {
        await tester.scrollUntilVisible(
          find.text('complete.txt'),
          220,
          scrollable: find.byType(Scrollable).first,
        );
      } else {
        await tester.ensureVisible(find.text('complete.txt'));
      }
      expect(
        find.textContaining(RegExp('Downloads|Files → GlobalSend')),
        findsOneWidget,
      );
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
