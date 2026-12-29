import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/transfer_model.dart';

// Exercise real buttons and pointer dispatch. Record decisions at the model
// boundary so an unintended Allow cannot pass just because no peer is listening.
class _Decisions extends TransferModel {
  @override
  String get deviceName => 'Fixture phone';
  @override
  void start(Stream<void> changes) {}

  final decisions = <String>[];

  @override
  void answerPairing(bool allow) {
    if (comparison != null) decisions.add(allow ? 'allowed' : 'declined');
  }

  @override
  Future<void> accept(Directory folder) async {
    decisions.add(items.single.name);
  }

  @override
  Future<void> stop({bool decline = false}) async {
    decisions.add(decline ? 'declined' : 'cancelled');
  }

  void request(String comparisonCode) {
    comparison = comparisonCode;
    requester = 'Fixture desktop';
    notifyListeners();
  }

  void offer(String filename) {
    stage = Stage.review;
    sending = false;
    items = [TransferItem(filename, 1)];
    notifyListeners();
  }
}

void main() {
  for (final original in [
    'Scan QR',
    'Allow',
    'Choose files',
    'Accept',
    'Decline',
  ]) {
    final replacement = switch (original) {
      'Scan QR' || 'Allow' => 'Allow',
      'Decline' => 'Decline',
      _ => 'Accept',
    };
    for (final redraw in [true, false]) {
      testWidgets(
        'held $original cannot trigger $replacement when redraw is $redraw',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(tester.view.reset);
          final m = _Decisions();
          if (original == 'Allow') m.request('FIRST');
          if (original == 'Choose files') m.stage = Stage.paired;
          if (original == 'Accept' || original == 'Decline') {
            m.offer('First');
          }
          const channel = MethodChannel('com.jeerovan.uft/files');
          var lookups = 0;
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'downloads') lookups++;
            return Directory.systemTemp.path;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          await tester.pumpWidget(
            MaterialApp(
              theme: ivoryTheme(Brightness.light),
              home: TransferPage(createModel: () => m),
            ),
          );
          final finger = await tester.startGesture(
            tester.getCenter(find.text(original).hitTestable()),
          );
          await tester.pump(const Duration(milliseconds: 120));
          if (replacement == 'Allow') {
            m.request('SECOND');
          } else {
            m.offer('Second');
          }
          if (redraw) await tester.pump();
          await finger.up();
          await tester.pump();
          await tester.pump();
          expect(lookups, 0);
          expect(m.decisions, isEmpty);
          expect(find.byType(ScannerPage), findsNothing);
          await tester.tap(find.text(replacement).hitTestable());
          await tester.pump();
          for (var i = 0; i < 80 && m.decisions.isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(m.decisions, [
            switch (replacement) {
              'Allow' => 'allowed',
              'Decline' => 'declined',
              _ => 'Second',
            },
          ]);
        },
      );
    }
  }
}
