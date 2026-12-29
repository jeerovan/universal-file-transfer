import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:universal_file_transfer/main.dart';

import 'ivory_test.dart' show current, phone, redraw;

void main() {
  for (final timing in ['during', 'after']) {
    testWidgets(
      'rename stays editable on rotation when typed $timing keyboard opening',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(const MainApp());
        await tester.tap(find.byTooltip('Rename device'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        tester.view.viewInsets = const FakeViewPadding(bottom: 230);
        final field = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(EditableText),
        );
        if (timing == 'after') {
          await tester.pump();
          for (var frame = 0; frame < 30; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
        }
        await tester.enterText(field, 'Desk');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(field.hitTestable(), findsOneWidget);
        tester.view.physicalSize = const Size(568, 320);
        tester.view.viewInsets = const FakeViewPadding(bottom: 155);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(tester.widget<EditableText>(field).controller.text, 'Desk');
        expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
        expect(field.hitTestable(), findsOneWidget);
        await tester.enterText(field, '@');
        await tester.pump();
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
              .onPressed,
          isNull,
        );
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        tester.view.resetViewInsets();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.text('Scan QR').hitTestable(), findsOneWidget);
        expect(field, findsNothing);
      },
    );
  }

  testWidgets(
    'long pairing requests keep code and decline reachable after a pull',
    (tester) async {
      await phone(tester, size: const Size(320, 568), scale: 1.8);
      final model = current(tester)
        ..requester = 'Workshop laptop upstairs'
        ..comparison = 'SAMPLE';
      await redraw(tester);
      final code = find.text('SAMPLE');
      final decline = find.text('Decline');
      final allow = find.text('Allow');
      final fixed = tester.getCenter(decline);
      expect(allow.hitTestable(), findsOneWidget);
      expect(decline.hitTestable(), findsOneWidget);
      expect(find.text('Scan QR'), findsNothing);
      await tester.dragFrom(const Offset(90, 120), const Offset(0, 160));
      await tester.pump();
      for (var i = 0; i < 12 && code.hitTestable().evaluate().isEmpty; i++) {
        await tester.dragFrom(const Offset(90, 300), const Offset(0, -120));
        await tester.pump();
      }
      expect(code.hitTestable(), findsOneWidget);
      expect(tester.getCenter(decline), fixed);
      expect(model.paired, isFalse);
      tester.view.physicalSize = const Size(568, 320);
      await tester.pump();
      expect(allow.hitTestable(), findsOneWidget);
      expect(decline.hitTestable(), findsOneWidget);
      expect(model.paired, isFalse);
    },
  );
}
