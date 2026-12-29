import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/transfer_model.dart';

import 'android_peer.dart';

/// Android is the sender. Only the synthetic, 4 KiB selection may be offered.
Future<void> checkAndroidPicker(
  AndroidPeer phone,
  TransferModel peer,
  Directory folder,
  String tag,
) async {
  if (!RegExp(r'^UFTpc[0-9]{6}$').hasMatch(tag)) throw ArgumentError();
  final large = '${tag}L.txt';
  final tiny = '${tag}S.txt';
  final process = await phone.shell(['pidof', AndroidPeer.package]);

  Future<String> choose(String name) async {
    await phone.tap(await phone.screen(), 'Choose files');
    await phone.tester.pump(const Duration(milliseconds: 850));
    for (var i = 0; i < 4; i++) {
      final xml = await phone.shell([
        'uiautomator',
        'dump',
        '--compressed',
        '/dev/tty',
      ]);
      // DocumentsUI on some Samsung devices ignores injected taps on
      // document rows. Use its keyboard navigation and verify focus again
      // before activation, even if sorting changes while the picker is open.
      final rows = RegExp(
        r'<node [^>]*resource-id="com\.(?:google\.)?android\.documentsui:id/item_root"[^>]*>',
      ).allMatches(xml).toList();
      final names = 'text="$name"'.allMatches(xml).toList();
      if (rows.isNotEmpty && names.length == 1) {
        final target = rows.lastIndexWhere((r) => r.start < names.single.start);
        final focus = rows.indexWhere((r) => r[0]!.contains('focused="true"'));
        if (target < 0) fail('RTC fixture outside picker list');
        if (focus == target && rows[focus][0]!.contains('enabled="true"')) {
          await phone.shell(['input', 'keyevent', '23']);
          debugPrint('RTC activated verified Android document');
          break;
        }
        final delta = focus == -1 ? 1 : target - focus;
        if (delta.abs() > 15) fail('RTC fixture outside visible test rows');
        await phone.shell([
          'input',
          'keyevent',
          ...List.filled(delta.abs(), delta > 0 ? '20' : '19'),
        ]);
      }
      if (i == 3) {
        debugPrint(
          'RTC system picker visible=${xml.contains("documentsui")} exact fixture visible=${xml.contains(name)}',
        );
        fail('RTC no unambiguous synthetic document');
      }
      await phone.tester.pump(const Duration(milliseconds: 450));
    }
    for (var i = 0; i < 10; i++) {
      await phone.tester.pump(const Duration(milliseconds: 550));
      final state = await phone.screen();
      if (state.contains('Ready to share') &&
          state.contains('Send file') &&
          state.contains(name)) {
        expect(
          (await phone.shell(['pidof', AndroidPeer.package])) == process,
          isTrue,
        );
        expect(peer.stage, Stage.paired);
        return state;
      }
    }
    fail('RTC Android selection never became ready');
  }

  final largeState = await choose(large);
  debugPrint('RTC large file ready, same process, no offer');
  await phone.tap(largeState, 'Cancel');
  await phone.tester.pump(const Duration(milliseconds: 400));
  final smallState = await choose(tiny);
  expect(smallState.contains(large), isFalse);
  await phone.tap(smallState, 'Send file');
  Future<void> waitFor(Stage stage) async {
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (peer.paired && peer.stage != stage && DateTime.now().isBefore(end)) {
      await phone.tester.pump(const Duration(milliseconds: 100));
    }
    expect(peer.stage, stage);
  }

  await waitFor(Stage.review);
  expect(
    peer.items.single.name == tiny && peer.items.single.size == 4096,
    isTrue,
  );
  expect(peer.bytes, 0);
  await peer.accept(folder);
  await waitFor(Stage.complete);
  expect(
    await peer.savedFiles.single.readAsBytes(),
    orderedEquals(List.filled(4096, 0)),
  );
  debugPrint(
    'RTC Android sent only 4096 approved bytes and Windows verified all bytes',
  );
  await phone.tap(await phone.screen(), 'Done');
  peer.reset();
  await peer.stop();
  expect((await phone.screen()).contains('Scan QR'), isTrue);
}
