import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/received_file.dart';
import 'package:universal_file_transfer/transfer_model.dart';

class _Receipt extends TransferModel {
  @override
  String get deviceName => 'Fixture';
  @override
  void start(Stream<void> changes) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.jeerovan.uft/files');
  late Directory root, gallery, downloads;
  late List<String> calls;
  late bool denied;
  late bool cancelDuringPermission;
  File? rejectedPreview;
  const bytes = [5, 12, 255, 1];
  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft-gallery-');
    downloads = await Directory(p.join(root.path, 'Download')).create();
    gallery = Directory(p.join(root.path, 'Pictures'));
    calls = [];
    denied = false;
    cancelDuringPermission = false;
    rejectedPreview = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'requestPhotos') {
            cancelDuringPermission = true;
            return !denied;
          }
          if (call.method == 'scan') return null;
          final args = call.arguments as Map;
          final file = File(args['path'] as String);
          expect(await file.readAsBytes(), bytes);
          if (denied || args['video'] == true) {
            if (call.method == 'addPhoto') rejectedPreview = file;
            throw PlatformException(code: 'denied');
          }
          if (call.method == 'galleryDirectory') return gallery.path;
          if (call.method == 'addPhoto') return true;
          fail(call.method);
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  Future<File> save(String name) async {
    final part = await File(p.join(root.path, 'verified.part'))
        .writeAsBytes(bytes);
    return publishReceivedFile(
      part,
      File(p.join(downloads.path, name)),
      true,
      () => false,
    );
  }

  test('photo reaches gallery, rejected video and document keep their own Downloads destinations', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final photo = await save('photo.JPG');
    final video = await save('video.mov');
    final document = await save('report.pdf');
    expect(photo.parent.path, gallery.path);
    expect(video.parent.path, downloads.path);
    expect(document.parent.path, downloads.path);
    expect(savedLocation(photo), 'Gallery');
    expect(savedLocation(video), 'Downloads');
    expect(savedLocation(document), 'Downloads');
    expect(calls.where((e) => e == 'galleryDirectory'), hasLength(2));
    for (final file in [photo, video, document]) {
      expect(await file.readAsBytes(), bytes);
    }
  });

  test('failed gallery and failed Downloads do not report a save', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    denied = true;
    final blocked = await Directory(p.join(downloads.path, 'photo.png'))
        .create();
    await expectLater(save('photo.png'), throwsA(isA<FileSystemException>()));
    expect(await blocked.exists(), isTrue);
    expect(calls, ['galleryDirectory']);
  });

  testWidgets(
    'each verified row identifies its own gallery or fallback location',
    (tester) async {
      final files = await tester.runAsync(
        () async => [await save('photo.jpg'), await save('clip.mp4')],
      );
      final model = _Receipt()
        ..stage = Stage.complete
        ..sending = false
        ..items = [
          for (final file in files!)
            TransferItem(p.basename(file.path), bytes.length)..saved = file,
        ];
      await tester.pumpWidget(
        MaterialApp(
          theme: ivoryTheme(Brightness.light),
          home: TransferPage(createModel: () => model),
        ),
      );
      for (final entry in {
        'photo.jpg': 'Gallery',
        'clip.mp4': 'Downloads',
      }.entries) {
        final row = find.widgetWithText(ListTile, entry.key);
        expect(
          find.descendant(
            of: row,
            matching: find.textContaining('Saved to ${entry.value}'),
          ),
          findsOneWidget,
        );
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  test('Photos success keeps a preview, rejection saves in Files', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final photo = await save('photo.jpeg');
    expect(savedLocation(photo), 'Photos');
    expect(await photo.readAsBytes(), bytes);
    expect(await downloads.list().length, 0);
    await photo.delete();
    await photo.parent.delete();
    final video = await save('fallback.mp4');
    expect(video.path, p.join(downloads.path, 'fallback.mp4'));
    expect(savedLocation(video), 'Files → GlobalSend');
    expect(await video.readAsBytes(), bytes);
    final preview = rejectedPreview!;
    expect(await preview.exists(), isFalse);
    expect(await preview.parent.exists(), isFalse);
  });

  test(
    'stop during Photos permission cannot insert a photo or replace a document',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final old = await File(p.join(downloads.path, 'photo.jpg'))
          .writeAsString('original');
      final part = await File(p.join(root.path, 'verified.part'))
          .writeAsBytes(bytes);
      await expectLater(
        publishReceivedFile(part, old, true, () => cancelDuringPermission),
        throwsA(isA<Cancelled>()),
      );
      expect(calls, ['requestPhotos']);
      expect(await old.readAsString(), 'original');
      expect(await part.readAsBytes(), bytes);
    },
  );

  test('cancellation before publish leaves the original and makes no gallery request', () async {
    final old = await File(p.join(downloads.path, 'photo.jpg'))
        .writeAsString('previous');
    final part = await File(p.join(root.path, 'verified.part'))
        .writeAsBytes(bytes);
    await expectLater(
      publishReceivedFile(part, old, true, () => true),
      throwsA(isA<Cancelled>()),
    );
    expect(await old.readAsString(), 'previous');
    expect(calls, isEmpty);
  });
}
