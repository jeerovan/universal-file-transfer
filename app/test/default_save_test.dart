import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/transfer_model.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  int calls = 0;
  Completer<String?>? pending;
  @override
  Future<String?> getDownloadsPath() async {
    calls++;
    return pending != null
        ? await pending!.future
        : p.join(root.path, 'Redirected');
  }

  @override
  Future<String> getApplicationDocumentsPath() async {
    calls++;
    return p.join(root.path, 'Documents');
  }
}

class _Picker extends FileSelectorPlatform {
  int calls = 0;
  @override
  Future<String?> getDirectoryPathWithOptions(FileDialogOptions options) async {
    calls++;
    return null;
  }
}

class _Receiver extends TransferModel {
  @override
  String get deviceName => 'Fixture';
  final destinations = <Directory>[];
  @override
  void start(Stream<void> changes) {}
  @override
  Future<void> accept(Directory folder) async => destinations.add(folder);
  void offer(String name) {
    stage = Stage.review;
    sending = false;
    items = [TransferItem(name, 1)];
    notifyListeners();
  }
}

void main() {
  const channel = MethodChannel('com.jeerovan.uft/files');
  late Directory root;
  late _Paths paths;
  late _Picker picker;
  late _Receiver receiver;
  var androidLookups = 0;
  setUp(() {
    root = Directory.systemTemp.createTempSync('uft-default-');
    paths = _Paths(root);
    picker = _Picker();
    receiver = _Receiver()..offer('notes.txt');
    androidLookups = 0;
    final previous = PathProviderPlatform.instance;
    final oldPicker = FileSelectorPlatform.instance;
    PathProviderPlatform.instance = paths;
    FileSelectorPlatform.instance = picker;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'downloads');
      androidLookups++;
      return p.join(root.path, 'Public');
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      FileSelectorPlatform.instance = oldPicker;
      PathProviderPlatform.instance = previous;
      root.deleteSync(recursive: true);
    });
  });
  Future<void> render(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: ivoryTheme(Brightness.light),
      home: TransferPage(createModel: () => receiver),
    ),
  );
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 80 && receiver.destinations.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  testWidgets(
    'one Accept uses the system location with no destination picker',
    (tester) async {
      await render(tester);
      expect(receiver.destinations, isEmpty);
      expect(paths.calls + androidLookups, 0);
      expect(
        find.textContaining(
          defaultTargetPlatform == TargetPlatform.iOS ? 'Files' : 'Downloads',
        ),
        findsOneWidget,
      );
      final accept = find.text('Accept').hitTestable();
      await tester.tap(accept);
      await tester.tap(accept);
      await settle(tester);
      expect(picker.calls, 0);
      expect(paths.calls + androidLookups, 1);
      final expected = switch (defaultTargetPlatform) {
        TargetPlatform.android => 'Public',
        TargetPlatform.iOS => 'Documents',
        _ => 'Redirected',
      };
      final folder = receiver.destinations.single;
      expect(folder.path, p.join(root.path, expected));
      expect(folder.existsSync(), isTrue);
    },
    variant: TargetPlatformVariant.all(excluding: {TargetPlatform.fuchsia}),
  );

  testWidgets('a pending Downloads lookup cannot approve a later offer', (
    tester,
  ) async {
    paths.pending = Completer<String?>();
    await render(tester);
    await tester.tap(find.text('Accept'));
    await tester.pump();
    expect(paths.calls, 1);
    receiver.offer('new.txt');
    paths.pending!.complete(root.path);
    await tester.pumpAndSettle();
    expect(receiver.destinations, isEmpty);
    expect(picker.calls, 0);
    expect(find.text('new.txt'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
}
