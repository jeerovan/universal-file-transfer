import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/transfer_model.dart';
import 'package:universal_file_transfer/wifi.dart';

class _Picker extends FileSelectorPlatform {
  final calls = <Completer<List<XFile>>>[];
  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) {
    final result = Completer<List<XFile>>();
    calls.add(result);
    return result.future;
  }
}

class _Model extends TransferModel {
  _Model() : super(addresses: () async => [], discovery: platformDiscovery());
  @override
  String get deviceName => 'Fixture';
  @override
  void start(Stream<void> changes) {}
}

void main() {
  for (final scenario in ['cancel then error', 'peer lost', 'new peer']) {
    testWidgets('Choose files with $scenario', (tester) async {
      final picker = _Picker();
      final old = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = old);
      final model = _Model();
      final sent = <Object>[];
      Future<void> connect() async {
        final input = StreamController<Object>.broadcast();
        await model.attachChannel(
          FileSession.dataChannel(
            initiator: false,
            messages: input.stream,
            send: (msg) async => sent.add(msg),
            disconnect: input.close,
          ),
          'synthetic',
        );
        await tester.pump();
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: ivoryTheme(Brightness.light),
          home: TransferPage(createModel: () => model),
        ),
      );
      await connect();
      final logs = <String>[];
      final saved = debugPrint;
      debugPrint = (String? value, {int? wrapWidth}) => logs.add(value ?? '');
      try {
        Future<void> choose() async {
          await tester.tap(find.text('Choose files'));
          await tester.pump();
        }

        await choose();
        expect(picker.calls.length, 1);
        if (scenario == 'cancel then error') {
          picker.calls.single.complete([]);
          await tester.pump();
          expect(find.byType(SnackBar), findsNothing);
          await choose();
          picker.calls.last.completeError(
            PlatformException(
              code: 'fake',
              message: 'content://private/document.bin?secret=test',
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.textContaining('Couldn’t access'), findsOneWidget);
          expect(model.stage, Stage.paired);
          await choose();
          expect(picker.calls.length, 3);
          picker.calls.last.complete([]);
          await tester.pump();
          expect(logs.any((s) => s.contains('picker cancelled')), isTrue);
          expect(logs.any((s) => s.contains('picker failed')), isTrue);
          expect(
            logs.join(),
            isNot(contains(RegExp('content:|private|document.bin|secret'))),
          );
        } else {
          final dir = Directory.systemTemp.createTempSync('picker-return-');
          addTearDown(() => dir.deleteSync(recursive: true));
          final file = File.fromUri(dir.uri.resolve('sample.txt'))
            ..writeAsStringSync('fixture');
          await model.stop();
          await tester.pump();
          if (scenario == 'new peer') await connect();
          picker.calls.single.complete([XFile(file.path)]);
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
          expect(
            model.stage,
            scenario == 'new peer' ? Stage.paired : Stage.home,
          );
          expect(model.sources, isEmpty);
          expect(logs.any((s) => s.contains('picker discarded')), isTrue);
        }
        expect(sent, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        debugPrint = saved;
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
