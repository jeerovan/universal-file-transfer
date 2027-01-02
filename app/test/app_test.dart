import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/wifi.dart';

void main() {
  testWidgets(
    'only iOS omits discovery while keeping the LAN address provider',
    (tester) async {
      await tester.pumpWidget(const MainApp());
      final page = tester.widget<TransferPage>(find.byType(TransferPage));
      final model = page.createModel();
      addTearDown(model.dispose);
      expect(model.addresses, pairingAddresses);
      expect(
        model.discovery,
        defaultTargetPlatform == TargetPlatform.iOS ? isNull : isNotNull,
      );
    },
    variant: TargetPlatformVariant.all(excluding: {TargetPlatform.fuchsia}),
  );

  testWidgets(
    'iOS explains device name visibility without claiming LAN advertising',
    (tester) async {
      await tester.pumpWidget(const MainApp());
      await tester.tap(find.byTooltip('Rename device'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('your QR code'), findsOneWidget);
      expect(find.textContaining('on your local network'), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets('rename explains Wi-Fi visibility and rejects unusable names', (
    tester,
  ) async {
    await tester.pumpWidget(const MainApp());
    await tester.tap(find.byTooltip('Rename device'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Device name'), findsOneWidget);
    expect(find.textContaining('on your local network'), findsOneWidget);
    final name = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(name, '@');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
    await tester.enterText(name, 'Office Tablet');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Office Tablet'), findsNothing);
  });

  testWidgets(
    'home offers scanning and a compact encryption label',
    (tester) async {
      await tester.pumpWidget(const MainApp());
      expect(find.text('Scan QR'), findsOneWidget);
      expect(find.text('Scan QR from file'), findsNothing);
      expect(find.text('Share QR'), findsNothing);
      expect(find.text('Join'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Nearby devices'), findsNothing);
      expect(find.byTooltip('Refresh code'), findsNothing);
      expect(find.byTooltip('Save QR image'), findsNothing);
      for (final text in [
        'This device',
        'Either device',
        'Use the same Wi-Fi',
        'Direct HTTPS',
        'Choose files',
      ]) {
        expect(find.textContaining(text), findsNothing);
      }
      expect(find.text('Encrypted'), findsOneWidget);
      expect(
        tester.getCenter(find.byIcon(Icons.lock_outline_rounded)).dx,
        lessThan(tester.getCenter(find.text('Encrypted')).dx),
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('desktop shows nearby devices instead of the camera', (
    tester,
  ) async {
    await tester.pumpWidget(const MainApp());
    expect(find.text('Scan QR'), findsNothing);
    expect(find.text('Scan QR from file'), findsNothing);
    expect(find.text('Share QR'), findsNothing);
    expect(find.text('Join'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Nearby devices'), findsOneWidget);
    expect(find.text('Encrypted'), findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());
}
