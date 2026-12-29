import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/main.dart' as app;
import 'package:universal_file_transfer/received_file.dart';
import 'package:universal_file_transfer/transfer_model.dart';

// Build only through prepare_android_check.dart. Never target the installed
// app with the Flutter integration test runner. An external check can inspect
// and the media index during the final receipt, before fixture cleanup.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android Accept saves to public storage and opens a verified photo',
    (tester) async {
      final support = await getApplicationSupportDirectory();
      expect(p.split(support.path), contains('com.jeerovan.uft.locatecheck'));
      final root = await support.createTemp('receive-');
      final fixtures = <String, List<int>>{
        'uft-test-${p.basename(root.path)}.txt': [65, 66],
        'uft-test-${p.basename(root.path)}.png': img.encodePng(
          img.Image(width: 8, height: 8),
        ),
        'uft-test-${p.basename(root.path)}.mov': [23, 42],
      };
      final saved = <String, File>{};
      // A local channel fixture supplies only the paired link. QR parsing
      // correctly rejects loopback and the phone can be entirely offline.
      final up = StreamController<Object>(), down = StreamController<Object>();
      final sender = FileSession.dataChannel(
        initiator: true,
        messages: up.stream,
        send: (packet) async => down.add(packet),
        disconnect: () async {},
      );
      final incoming = FileSession.dataChannel(
        initiator: false,
        messages: down.stream,
        send: (packet) async => up.add(packet),
        disconnect: () async {},
      );
      addTearDown(() async {
        await Future.wait([sender.close(), incoming.close()]);
        await Future.wait([up.close(), down.close()]);
        for (final entry in saved.entries) {
          final file = entry.value;
          if (await file.exists() &&
              _matches(await file.readAsBytes(), fixtures[entry.key]!)) {
            await file.delete();
          }
        }
        await root.delete(recursive: true);
      });
      Future<void> waitFor(bool Function() ready, String stage) async {
        final until = DateTime.now().add(const Duration(seconds: 20));
        while (!ready() && DateTime.now().isBefore(until)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(ready(), isTrue, reason: stage);
      }

      Future<void> tap(String label) async {
        await waitFor(
          () => find.text(label).evaluate().length == 1,
          'render control',
        );
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).hitTestable());
        await tester.pump(const Duration(milliseconds: 240));
      }

      app.main();
      await tester.pump();
      final model = tester
          .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
          .map((w) => w.listenable)
          .whereType<TransferModel>()
          .single;
      await waitFor(() => model.stage == Stage.home, 'home');
      await model.attachChannel(incoming, 'fixture');
      await waitFor(() => model.paired, 'paired');
      debugPrint('LOCATE paired');
      for (var i = 0; i < 2; i++) {
        if (i == 1) {
          await tap('Done');
          fixtures[fixtures.keys.first] = [67, 68, 69];
        }
        final inputs = <File>[];
        for (final entry in fixtures.entries) {
          inputs.add(
            await File(p.join(root.path, entry.key)).writeAsBytes(entry.value),
          );
        }
        await sender.offer(inputs);
        await waitFor(() => model.stage == Stage.review, 'review');
        expect(model.savedFiles, isEmpty);
        await tap('Accept');
        await waitFor(
          () =>
              model.stage == Stage.complete ||
              model.stage == Stage.stopped ||
              model.stage == Stage.home,
          'save',
        );
        await tester.pumpAndSettle();
        debugPrint(
          'LOCATE result ${model.stage} count ${model.savedFiles.length}',
        );
        for (final file in model.savedFiles) {
          final name = p.basename(file.path);
          expect(fixtures.containsKey(name), isTrue);
          if (i == 1) expect(saved[name]?.path == file.path, isTrue);
          saved[name] = file;
          expect(await file.readAsBytes(), fixtures[name]);
          final gallery = name.endsWith('.png');
          expect(
            p.basename(file.parent.path),
            gallery ? 'Pictures' : 'Download',
          );
          expect(savedLocation(file), gallery ? 'Gallery' : 'Downloads');
        }
        expect(model.stage, Stage.complete);
        expect(model.savedFiles, hasLength(3));
        expect(find.textContaining('Saved to Gallery'), findsOneWidget);
        expect(find.textContaining('Saved to Downloads'), findsNWidgets(2));
      }
      debugPrint('LOCATE verified destinations and replacement');
      await tester.pump(const Duration(seconds: 12));
      await tap(fixtures.keys.elementAt(1));
      debugPrint('LOCATE tapped photo');
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Couldn’t open file'), findsNothing);
      await sender.close();
    },
  );
}

bool _matches(List<int> a, List<int> b) =>
    a.length == b.length && a.indexed.every((pair) => pair.$2 == b[pair.$1]);
