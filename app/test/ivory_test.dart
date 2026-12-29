import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:universal_file_transfer/ivory_theme.dart';
import 'package:universal_file_transfer/reach_view.dart';
import 'package:universal_file_transfer/main.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

void main() {
  testWidgets(
    'GlobalSend logo keeps its space beside the title and rename action',
    (tester) async {
      await tester.pumpWidget(const MainApp());
      final logo = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).image?.image ==
                const AssetImage('assets/logo.png'),
      );
      expect(logo, findsOneWidget);
      expect(tester.getSize(logo), const Size.square(48));
      expect(find.text('GlobalSend'), findsOneWidget);
      expect(find.byTooltip('Rename device').hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('Ivory follows the system while a rename is in progress', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(const MainApp());
    ThemeData theme() => Theme.of(tester.element(find.byType(Scaffold).first));
    expect(theme().scaffoldBackgroundColor.toARGB32(), 0xfffffff0);
    await tester.tap(find.byTooltip('Rename device'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    final field = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, '@');
    await tester.pump();
    final focus = tester.widget<EditableText>(field).focusNode;
    expect(focus.hasFocus, isTrue);
    FilledButton save() =>
        tester.widget(find.widgetWithText(FilledButton, 'Save'));
    expect(save().onPressed, isNull);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(theme().scaffoldBackgroundColor.toARGB32(), 0xff181812);
    expect(tester.widget<EditableText>(field).controller.text, '@');
    expect(focus.hasFocus, isTrue);
    expect(find.textContaining('visible'), findsOneWidget);
    expect(save().onPressed, isNull);
    await tester.enterText(field, 'Field kit');
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Field kit'), findsNothing);
  });

  test('Ivory QR keeps a four-module margin and reads back', () {
    const sample = 'Transfer sample for appearance checks';
    final bytes = renderCode(sample);
    expect(readCode(bytes), sample);
    final image = img.decodePng(bytes)!;
    int rgb(int x, int y) {
      final px = image.getPixel(x, y);
      return (px.r.toInt() << 16) | (px.g.toInt() << 8) | px.b.toInt();
    }

    final colors = <int>{};
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        colors.add(rgb(x, y));
        if (x < 32 ||
            y < 32 ||
            x >= image.width - 32 ||
            y >= image.height - 32) {
          if (rgb(x, y) != 0xfffff0) fail('QR quiet zone changed');
        }
      }
    }
    expect(colors, {0xfffff0, 0x333326});
  });

  testWidgets('Portrait pulls are retained with stationary Scan QR', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MainApp());
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'GlobalSend',
    );
    final title = find.text('GlobalSend');
    final scan = find.text('Scan QR');
    final top = tester.getTopLeft(title).dy;
    final bottom = tester.getCenter(scan).dy;
    await tester.dragFrom(const Offset(60, 180), const Offset(0, 140));
    await tester.pump(const Duration(milliseconds: 650));
    expect(tester.getTopLeft(title).dy, greaterThan(top + 80));
    expect(tester.getCenter(scan).dy, closeTo(bottom, 1));
    expect(bottom, greaterThan(600));
    final model = tester
        .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
        .map((e) => e.listenable)
        .whereType<TransferModel>()
        .single;
    expect(model.paired, isFalse);
  });
  testWidgets('small phone keeps Scan available while waiting for a network', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await phone(tester, size: const Size(320, 568), scale: 1.7);
    expect(find.text('Preparing QR code…'), findsOneWidget);
    final model = current(tester);
    model.note = hotspot;
    await redraw(tester);
    expect(find.text('Turn on a Wi-Fi hotspot'), findsOneWidget);
    expect(find.textContaining('join the same Wi-Fi network'), findsOneWidget);
    expect(find.text('Scan QR').hitTestable(), findsOneWidget);
    expect(find.text('Nearby devices'), findsNothing);
    expect(find.text('Choose files'), findsNothing);
    expect(find.byTooltip('Rename device'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);
    expect(find.text('Encrypted'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'file details stay readable while focused and pressed in $brightness',
      (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await phone(tester, size: const Size(390, 844), scale: 1);
        current(tester)
          ..stage = Stage.review
          ..sending = false
          ..items = [
            TransferItem('First', 640)..selected = false,
            TransferItem('Second', 980),
          ];
        await redraw(tester);
        final details = find.text('640 B');
        expect(
          tester.widget<Checkbox>(find.byType(Checkbox).first).value,
          isFalse,
        );
        final bounds = tester.getRect(details);
        Focus.of(tester.element(details)).requestFocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(Focus.of(tester.element(details)).hasFocus, isTrue);
        expect(tester.getRect(details), bounds);
        final material = tester.widget<Material>(
          find.ancestor(of: details, matching: find.byType(Material)).first,
        );
        final ring = (material.shape as OutlinedBorder?)?.side;
        expect(ring?.width ?? 0, greaterThanOrEqualTo(2));
        final element = tester.element(details);
        final style = DefaultTextStyle.of(element).style
            .merge(tester.widget<Text>(details).style);
        final ink = tester.widget<InkWell>(
          find.ancestor(of: details, matching: find.byType(InkWell)).first,
        );
        final theme = Theme.of(element);
        final fg = style.color!;
        final focus = ink.focusColor ?? theme.focusColor;
        final hover = ink.hoverColor ?? theme.hoverColor;
        final pressed = ink.highlightColor ?? theme.highlightColor;
        final splash = ink.splashColor ?? theme.splashColor;
        final ripple =
            (ink.splashFactory ?? theme.splashFactory) !=
            NoSplash.splashFactory;
        for (final bg in [
          theme.colorScheme.surfaceContainer,
          theme.colorScheme.surface,
        ]) {
          for (final layers in [
            [focus],
            [pressed, if (ripple) splash],
            [focus, hover, pressed, if (ripple) splash],
          ]) {
            final result = layers.fold<Color>(
              bg,
              (under, over) => Color.alphaBlend(over, under),
            );
            expect(ratio(fg, result), greaterThanOrEqualTo(4.5));
            expect(ratio(ring!.color, result), greaterThanOrEqualTo(3));
            expect(
              ratio(theme.checkboxTheme.side!.color, result),
              greaterThanOrEqualTo(3),
            );
          }
        }
        expect(fg, theme.listTileTheme.textColor);
      },
    );

    test('Ivory contrast, control states and system bars in $brightness', () {
      final theme = ivoryTheme(brightness);
      final c = theme.colorScheme;

      for (final bg in [
        c.surface,
        c.surfaceContainer,
        c.surfaceContainerHigh,
        c.surfaceContainerHighest,
      ]) {
        for (final fg in [c.onSurface, c.onSurfaceVariant]) {
          expect(ratio(fg, bg), greaterThanOrEqualTo(4.5));
        }
        expect(ratio(c.outline, bg), greaterThanOrEqualTo(3));
      }
      expect(theme.dividerColor.a, closeTo(.4, .005));
      expect(ratio(c.onPrimary, c.primary), greaterThan(4.5));
      for (final style in [
        theme.iconButtonTheme.style!,
        theme.textButtonTheme.style!,
        theme.outlinedButtonTheme.style!,
        theme.filledButtonTheme.style!,
      ]) {
        final states = {WidgetState.focused};
        final background = style.backgroundColor?.resolve(states) ?? c.surface;
        final overlay = style.overlayColor!.resolve(states)!;
        final side = style.side!.resolve(states)!;
        expect(
          ratio(side.color, Color.alphaBlend(overlay, background)),
          greaterThanOrEqualTo(3),
        );
      }
      final focus = theme.inputDecorationTheme.focusedBorder!.borderSide;
      expect(
        focus.width,
        greaterThan(theme.inputDecorationTheme.enabledBorder!.borderSide.width),
      );
      expect(
        ratio(focus.color, theme.inputDecorationTheme.fillColor!),
        greaterThan(3),
      );
      final fill = theme.filledButtonTheme.style!.backgroundColor!;
      expect(fill.resolve({}), c.primary);
      expect(fill.resolve({WidgetState.disabled})!.a, closeTo(.55, .005));
      final bars = systemBars(c);
      expect(bars.statusBarIconBrightness, isNot(brightness));
      expect(bars.systemNavigationBarColor, c.surface);
    });
  }

  testWidgets(
    'incoming and initiating comparisons keep distinct consent controls',
    (tester) async {
      await phone(tester, size: const Size(320, 568), scale: 1.5);
      final model = current(tester)
        ..comparison = 'SAMPLE'
        ..requester = 'Test laptop';
      await redraw(tester);
      expect(find.text('Pair with Test laptop?'), findsOneWidget);
      expect(find.text('SAMPLE'), findsOneWidget);
      expect(find.text('Allow').hitTestable(), findsOneWidget);
      expect(find.text('Decline').hitTestable(), findsOneWidget);
      expect(find.text('Scan QR'), findsNothing);
      expect(find.byTooltip('Rename device'), findsNothing);
      expect(find.text('Choose files'), findsNothing);
      model.requester = null;
      model.selectedPeer = 'Test phone';
      await redraw(tester);
      expect(find.text('Compare pairing codes'), findsOneWidget);
      expect(find.text('SAMPLE'), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      expect(find.text('Allow'), findsNothing);
      expect(find.text('Decline'), findsNothing);
      model.comparison = null;
      await redraw(tester);
      expect(find.text('Scan QR').hitTestable(), findsOneWidget);
      expect(model.paired, isFalse);
    },
  );

  testWidgets('file review scrolls to the last offer with actions in place', (
    tester,
  ) async {
    await phone(tester, size: const Size(360, 680), scale: 1.35);
    final model = current(tester)
      ..stage = Stage.review
      ..sending = false
      ..pair = 'SAMPLE'
      ..items = List.generate(
        18,
        (i) =>
            TransferItem('Invoice with a long title $i.pdf', 640 + i)
              ..selected = i == 17,
      );
    await redraw(tester);
    expect(find.text('Choose files to save'), findsOneWidget);
    final accept = find.text('Accept');
    final button = find.ancestor(
      of: accept,
      matching: find.byWidgetPredicate((w) => w is FilledButton),
    );
    final at = tester.getCenter(accept);
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    final last = find.text(model.items.last.name);
    final scroll = find
        .descendant(
          of: find.byType(ReachView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(last, 260, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pump();
    expect(model.selected, isEmpty);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(tester.getCenter(accept), at);
    expect(find.text('Decline').hitTestable(), findsOneWidget);
    await tester.tap(last);
    await tester.pump();
    expect(model.selected.single, model.items.last);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    expect(last.hitTestable(), findsOneWidget);
    expect(model.selected.single, model.items.last);
    tester.view.physicalSize = const Size(680, 360);
    await tester.pumpAndSettle();
    expect(model.selected.single, model.items.last);
    expect(accept.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'camera denial returns home, unlocks Scan and cannot double-push',
    (tester) async {
      final previous = MobileScannerPlatform.instance;
      final fake = DeniedCamera();
      MobileScannerPlatform.instance = fake;
      addTearDown(() => MobileScannerPlatform.instance = previous);
      await phone(tester, size: const Size(320, 568), scale: 1.5);
      final model = current(tester);
      final scan = find.text('Scan QR');
      for (var i = 1; i <= 2; i++) {
        final point = tester.getCenter(scan.hitTestable());
        await tester.tapAt(point);
        await tester.tapAt(point);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(fake.starts, i);
        expect(find.byType(ScannerPage, skipOffstage: false), findsOneWidget);
        expect(
          find.textContaining(
            i == 1 ? 'Camera access denied' : 'Camera unavailable',
          ),
          findsOneWidget,
        );
        final heading = find.text('Scan QR code');
        final top = tester.getTopLeft(heading).dy;
        final footer = tester.getCenter(find.text('Back'));
        await tester.dragFrom(const Offset(12, 100), const Offset(0, 90));
        await tester.pump();
        expect(tester.getTopLeft(heading).dy, greaterThan(top));
        expect(tester.getCenter(find.text('Back')), footer);
        expect(find.text('Back').hitTestable(), findsOneWidget);
        if (i == 1) {
          await tester.tap(find.text('Back'));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(model.stage, Stage.home);
        expect(find.byType(ScannerPage, skipOffstage: false), findsNothing);
        expect(scan.hitTestable(), findsOneWidget);
      }
    },
  );
}

double ratio(Color a, Color b) {
  final l = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (l.last + .05) / (l.first + .05);
}

final panel = find.byWidgetPredicate(
  (w) => w is ListenableBuilder && w.listenable is TransferModel,
);

TransferModel current(WidgetTester tester) =>
    tester.widget<ListenableBuilder>(panel).listenable as TransferModel;

// The widget cases below render specific states. Transport and actual approval
// transitions run separately in session_model_test and desktop_test.
Future<void> redraw(WidgetTester tester) async {
  tester.element(panel).markNeedsBuild();
  await tester.pump();
}

Future<void> phone(
  WidgetTester tester, {
  required Size size,
  required double scale,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const MainApp());
}

class DeniedCamera extends MobileScannerPlatform {
  int starts = 0;
  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    starts++;
    throw MobileScannerException(
      errorCode: starts == 1
          ? MobileScannerErrorCode.permissionDenied
          : MobileScannerErrorCode.unsupported,
    );
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}
