import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/file_selection.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory scratch;
  late TransferModel model;
  late List<String> sent;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('uft-challenge-');
    addTearDown(() => scratch.delete(recursive: true));
    sent = [];
    final input = StreamController<Object>();
    final session = FileSession.dataChannel(
      initiator: true,
      messages: input.stream,
      send: (frame) async => sent.add(
        (jsonDecode(frame as String) as Map<String, dynamic>)['op'] as String,
      ),
      disconnect: () async {},
    );
    model = TransferModel();
    addTearDown(() async {
      model.dispose();
      await session.closed.timeout(const Duration(seconds: 3));
      await input.close();
    });
    await model.attachChannel(session, 'test');
    expect(model.stage, Stage.paired);
  });

  test(
    'picker-cache-recovery retries cache lookup after a transient error',
    () async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const chooser = MethodChannel('com.jeerovan.uft/files');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var unavailable = true;
      var opened = 0;
      messenger.setMockMethodCallHandler(paths, (call) async {
        expect(call.method, 'getTemporaryDirectory');
        if (unavailable) throw PlatformException(code: 'unavailable');
        return scratch.path;
      });
      messenger.setMockMethodCallHandler(chooser, (call) async {
        expect(call.method, 'choose');
        opened++;
        final folder = Directory(
          p.join(scratch.path, (call.arguments as Map)['folder'] as String),
        );
        expect(await folder.exists(), isTrue);
        final file = await File(p.join(folder.path, 'sample.bin'))
            .writeAsBytes([1, 2, 3]);
        return [file.path];
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(paths, null);
        messenger.setMockMethodCallHandler(chooser, null);
      });
      await expectLater(
        model.chooseFiles(pickAndroidFiles),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unavailable'),
        ),
      );
      expect(opened, 0);
      expect(model.stage, Stage.paired);
      unavailable = false;
      await model.chooseFiles(pickAndroidFiles);
      expect(opened, 1);
      expect(model.stage, Stage.ready);
      expect(await model.sources.single.readAsBytes(), [1, 2, 3]);
      expect(sent, isEmpty);
      final folder = model.sources.single.parent;
      model.reset();
      await expectRemoved(folder);
    },
  );

  test(
    'picker-withdraw-retry preserves only the active private copy',
    () async {
      final original = await File(p.join(scratch.path, 'original.bin'))
          .writeAsBytes([4, 5, 6]);
      final folder = await scratch.createTemp('uft-pick-');
      final staged = await original.copy(p.join(folder.path, 'sample.bin'));
      await model.chooseFiles(
        ({progress}) async => FileSelection([staged], folder),
      );
      expect(model.stage, Stage.ready);
      expect(sent, isEmpty);
      await model.send();
      expect(model.stage, Stage.review);
      await model.stop();
      expect(model.canRetry, isTrue);
      expect(await staged.readAsBytes(), [4, 5, 6]);
      await model.send();
      expect(model.stage, Stage.review);
      expect(sent.where((op) => op == 'offer'), hasLength(2));
      await model.stop();
      model.reset();
      expect(model.stage, Stage.paired);
      expect(model.sources, isEmpty);
      await expectRemoved(folder);
      expect(await original.readAsBytes(), [4, 5, 6]);
    },
  );
}

Future<void> expectRemoved(Directory folder) async {
  final timer = Stopwatch()..start();
  while (timer.elapsed < const Duration(seconds: 3) && await folder.exists()) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(await folder.exists(), isFalse);
}
