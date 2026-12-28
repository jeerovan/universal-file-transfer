import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/reach_view.dart';

const marker = Key('start');
const portrait = Size(390, 844);

Future<void> mount(WidgetTester tester, {double content = 1800}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = portrait;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ReachView(
                slivers: [
                  SliverToBoxAdapter(
                    child: SizedBox(key: marker, height: content),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 84),
          ],
        ),
      ),
    ),
  );
}

double start(WidgetTester tester) => tester.getTopLeft(find.byKey(marker)).dy;
ScrollPosition position(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position;
Future<void> pull(WidgetTester tester) async {
  await tester.dragFrom(const Offset(180, 130), const Offset(0, 550));
  await tester.pumpAndSettle();
}

void main() {
  for (final content in [120.0, 1800.0]) {
    testWidgets(
      'reach starts at zero, caps, stays and reverses for $content units',
      (tester) async {
        await mount(tester, content: content);
        expect(start(tester), 0);
        expect(position(tester).viewportDimension, 760);
        await pull(tester);
        expect(start(tester), 400);
        await tester.pump(const Duration(seconds: 1));
        expect(start(tester), 400);
        await tester.dragFrom(const Offset(160, 620), const Offset(0, -540));
        await tester.pumpAndSettle();
        if (content > 760) {
          expect(start(tester), lessThan(-90));
        } else {
          expect(start(tester), 0);
        }
      },
    );
  }
  testWidgets('a continuous drag spends distance once at each crossing', (
    tester,
  ) async {
    await mount(tester);
    final pos = position(tester);
    pos.jumpTo(120);
    await tester.pump();
    final finger = await tester.startGesture(const Offset(160, 150));
    await finger.moveBy(const Offset(0, 48));
    await tester.pump();
    final before = start(tester);
    expect(before, lessThan(0));
    await finger.moveBy(const Offset(0, 170));
    await tester.pump();
    expect(pos.pixels, 0);
    expect(start(tester), closeTo(before + 170, 0.01));
    await finger.moveBy(const Offset(0, -150));
    await tester.pump();
    expect(pos.pixels, closeTo(-(before + 20), 0.01));
    expect(start(tester), closeTo(before + 20, 0.01));
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('horizontal input, taps, jump and inertia cannot reveal space', (
    tester,
  ) async {
    await mount(tester);
    await tester.tapAt(const Offset(100, 155));
    await tester.dragFrom(const Offset(100, 155), const Offset(160, 5));
    await tester.pumpAndSettle();
    expect(start(tester), 0);
    final pos = position(tester);
    pos.jumpTo(320);
    await tester.pump();
    await tester.flingFrom(const Offset(125, 200), const Offset(0, 95), 2700);
    await tester.pumpAndSettle();
    expect(pos.pixels, 0);
    expect(start(tester), 0);
    pos.jumpTo(-40);
    await tester.pumpAndSettle();
    expect(start(tester), 0);
  });

  testWidgets(
    'safe insets, keyboard, resize and rotation clear portrait reach',
    (tester) async {
      await mount(tester);
      await pull(tester);
      expect(start(tester), 400);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(start(tester), 0);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await pull(tester);
      tester.view.viewPadding = const FakeViewPadding(top: 28);
      tester.view.padding = const FakeViewPadding(top: 28);
      await tester.pumpAndSettle();
      expect(start(tester), 28);
      await pull(tester);
      expect(start(tester), 400);
      tester.view.resetPadding();
      tester.view.resetViewPadding();
      tester.view.physicalSize = const Size(360, 444);
      await tester.pumpAndSettle();
      expect(start(tester), 0);
      await pull(tester);
      expect(start(tester), 0);
      tester.view.physicalSize = const Size(960, 740);
      await tester.pumpAndSettle();
      await pull(tester);
      expect(start(tester), 0);
      await tester.dragFrom(const Offset(100, 360), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(position(tester).pixels, greaterThan(100));
      position(tester).jumpTo(0);
      tester.view.physicalSize = portrait;
      await tester.pumpAndSettle();
      expect(start(tester), 0);
      await pull(tester);
      expect(start(tester), 400);
      tester.view.physicalSize = const Size(380, 850);
      await tester.pumpAndSettle();
      expect(start(tester), 0);
    },
  );
}
