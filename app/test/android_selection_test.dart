import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/file_selection.dart';
import 'package:universal_file_transfer/invitation.dart' show token;
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/transfer_model.dart';

class _AndroidModel extends TransferModel {
  _AndroidModel() : super(addresses: () async => []);
  @override
  String get deviceName => 'Fixture';
  @override
  void start(Stream<void> changes) {}
  @override
  Future<void> chooseFiles(PickFiles pick) =>
      super.chooseFiles(pickAndroidFiles);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const chooser = MethodChannel('com.jeerovan.uft/files');
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final temp = Directory.systemTemp.createTempSync('uft-preview-');
  tearDownAll(() => temp.deleteSync(recursive: true));
  // Initialize the process-wide cache outside any individual widget clock.
  setUpAll(() async {
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    messenger.setMockMethodCallHandler(chooser, (_) async => []);
    await pickAndroidFiles();
  });

  for (final scenario in [
    'ready',
    'cancel',
    'reconnect',
    'failure',
    'unknown',
    'batch',
    'peer offer',
  ]) {
    testWidgets('Android picker preview and $scenario', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = _AndroidModel();
      final sent = <Object>[];
      late StreamController<Object> input;
      Future<void> pair() async {
        input = StreamController<Object>.broadcast();
        await model.attachChannel(
          FileSession.dataChannel(
            initiator: true,
            messages: input.stream,
            send: (frame) async => sent.add(frame),
            disconnect: input.close,
          ),
          'fixture',
        );
        await tester.pump();
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: ivoryTheme(
            scenario == 'batch' ? Brightness.dark : Brightness.light,
          ),
          home: TransferPage(createModel: () => model),
        ),
      );
      await pair();

      var calls = 0;
      final cancels = <String>[];
      late Completer<List<Object>> reply;
      late Map<Object?, Object?> options;
      late Directory folder;
      messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
      messenger.setMockMethodCallHandler(chooser, (call) async {
        if (call.method == 'cancelPick') {
          cancels.add(call.arguments as String);
          return null;
        }
        expect(call.method, 'choose');
        options = call.arguments as Map<Object?, Object?>;
        folder = Directory(p.join(temp.path, options['folder'] as String));
        calls++;
        return reply.future;
      });
      Future<void> pumpUntil(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(done(), isTrue);
      }

      Future<void> choose() async {
        final next = calls + 1;
        reply = Completer<List<Object>>();
        await tester.tap(find.text('Choose files'));
        await pumpUntil(() => calls == next);
        expect(options['maxFiles'], maxBatchFiles);
        expect(options['hash'], isTrue);
        expect(options['progress'], isTrue);
        expect(options.containsKey('maxBytes'), isFalse);
      }

      Future<void> announce(String method, Object data) async {
        await messenger.handlePlatformMessage(
          '${chooser.name}/${p.basename(folder.path)}',
          chooser.codec.encodeMethodCall(MethodCall(method, data)),
          null,
        );
        await tester.pump();
      }

      List<Object> staged(String name, [int index = 0]) {
        final parent = Directory(p.join(folder.path, '$index'))..createSync();
        final source = File(p.join(parent.path, name))
          ..writeAsStringSync('abcd');
        return [
          {
            'path': source.path,
            'size': 4,
            'modified': source.lastModifiedSync().millisecondsSinceEpoch,
            'sha256': sha256.convert(utf8.encode('abcd')).toString(),
          },
        ];
      }

      await choose();
      if (scenario == 'failure') {
        reply.complete([]);
        await pumpUntil(() => !folder.existsSync());
        expect(find.byType(SnackBar), findsNothing);
        await choose();
      }
      final initial = folder;
      await announce('selected', []);
      expect(find.text('Reading selection'), findsOneWidget);
      await announce('selected', [
        {'name': 'sample.bin', 'size': scenario == 'unknown' ? null : 4},
        if (scenario == 'batch') {'name': 'later.bin', 'size': 4},
      ]);
      await announce('copied', 2);
      expect(find.text('sample.bin'), findsOneWidget);
      final batch = scenario == 'batch';
      expect(
        find.text(batch ? 'Preparing files' : 'Preparing file'),
        findsOneWidget,
      );
      final sendButton = find.widgetWithText(
        FilledButton,
        batch ? 'Send files' : 'Send file',
      );
      expect(tester.widget<FilledButton>(sendButton).onPressed, isNull);
      if (batch) {
        expect(find.text('later.bin'), findsOneWidget);
        expect(find.text('2 B of 8 B'), findsOneWidget);
      } else if (scenario == 'unknown') {
        expect(find.text('0 B'), findsNothing);
        expect(find.textContaining('of 0 B'), findsNothing);
      } else {
        expect(find.text('4 B'), findsOneWidget);
        expect(find.text('2 B of 4 B'), findsOneWidget);
      }
      expect(find.text('Choose files'), findsNothing);
      await model.chooseFiles(pickAndroidFiles);
      expect(calls, scenario == 'failure' ? 2 : 1);
      expect(model.sources, isEmpty);
      await model.send();
      expect(sent, isEmpty);
      if (scenario == 'peer offer') {
        input.add(
          jsonEncode({
            'op': 'offer',
            'id': token(16),
            'files': {
              token(16): {
                'fileName': 'incoming.bin',
                'size': 1,
                'hash': sha256.convert([1]).toString(),
              },
            },
          }),
        );
        await pumpUntil(() => model.stage == Stage.review);
        expect(find.text('incoming.bin'), findsOneWidget);
        expect(cancels, [p.basename(folder.path)]);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, 'Accept'))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.text('Decline'));
        await tester.pump();
        expect(jsonDecode(sent.single as String)['op'], 'decline');
        reply.complete(staged('sample.bin'));
        await pumpUntil(() => !initial.existsSync());
        expect(model.stage, Stage.stopped);
        expect(model.sources, isEmpty);
        expect(find.text('sample.bin'), findsNothing);
      } else if (scenario == 'reconnect' || scenario == 'cancel') {
        if (scenario == 'cancel') {
          await tester.tap(find.text('Cancel'));
          await tester.pump();
          expect(model.stage, Stage.paired);
        } else {
          model.fail(Cancelled());
          await tester.pump();
          await pair();
        }
        expect(cancels, [p.basename(folder.path)]);
        await announce('copied', 4);
        reply.complete(staged('sample.bin'));
        await pumpUntil(() => !initial.existsSync());
        expect(find.text('sample.bin'), findsNothing);
        expect(model.sources, isEmpty);
        expect(model.stage, Stage.paired);
        expect(find.text('Choose files'), findsOneWidget);
        expect(sent, isEmpty);
      } else {
        if (scenario == 'failure') {
          reply.completeError(
            PlatformException(code: 'read', message: 'private-uri'),
          );
          await pumpUntil(
            () => !initial.existsSync() && model.stage == Stage.paired,
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.textContaining('Couldn’t access'), findsOneWidget);
          expect(find.textContaining('private-uri'), findsNothing);
          expect(find.text('sample.bin'), findsNothing);
          expect(sent, isEmpty);
          await choose();
        }
        final name = scenario == 'failure' ? 'retry.bin' : 'sample.bin';
        reply.complete([...staged(name), if (batch) ...staged('later.bin', 1)]);
        await pumpUntil(() => model.stage == Stage.ready);
        expect(calls, scenario == 'failure' ? 3 : 1);
        expect(find.text(name), findsOneWidget);
        expect(find.text('4 B'), findsNWidgets(batch ? 2 : 1));
        expect(tester.widget<FilledButton>(sendButton).onPressed, isNotNull);
        expect(find.text('Preparing file'), findsNothing);
        expect(sent, isEmpty);
        if (scenario == 'ready') {
          final history = <Stage>[];
          model.addListener(() => history.add(model.stage));
          await tester.tap(find.text('Send file'));
          await pumpUntil(() => model.stage == Stage.review);
          expect(history, isNot(contains(Stage.preparing)));
          expect(jsonDecode(sent.single as String)['op'], 'offer');
        }
      }
      await tester.pumpWidget(const SizedBox());
      await pumpUntil(() => !folder.existsSync());
      expect(tester.takeException(), isNull);
    });
  }
}
