import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// A single vertical scroll owner, including for a long list of offered files.
/// The caller allocates the fixed actions and safe areas outside this viewport.
class ReachView extends StatefulWidget {
  const ReachView({super.key, required this.slivers});
  final List<Widget> slivers;

  @override
  State<ReachView> createState() => _ReachViewState();
}

class _ReachViewState extends State<ReachView> {
  late final _controller = _ReachController(() => setState(() {}));
  Object? _geometry;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = MediaQuery.sizeOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context);
    final padding = MediaQuery.viewPaddingOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final geometry = (view, box.biggest, keyboard, padding);
        if (_geometry != geometry) {
          _geometry = geometry;
          _controller.reach = 0;
          _controller.limit = view.height > view.width
              ? math.max(0, box.maxHeight - 360)
              : 0;
        }
        // With no competing recognizer, Scrollable can win even a sideways
        // swipe and use a few vertical pixels of drift to reveal space.
        return GestureDetector(
          excludeFromSemantics: true,
          onHorizontalDragStart: (_) {},
          child: CustomScrollView(
            controller: _controller,
            physics: const ClampingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            scrollBehavior: ScrollConfiguration.of(context)
                .copyWith(overscroll: false, scrollbars: false),
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: _controller.reach)),
              ...widget.slivers,
            ],
          ),
        );
      },
    );
  }
}

class _ReachController extends ScrollController {
  _ReachController(this.changed);
  final VoidCallback changed;
  double reach = 0, limit = 0;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ReachPosition(
    this,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _ReachPosition extends ScrollPositionWithSingleContext {
  _ReachPosition(
    this.owner, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });
  final _ReachController owner;

  // Only direct drags enter this method. Ballistics, wheel input and
  // ensureVisible must never create additional reach space.
  @override
  void applyUserOffset(double delta) {
    if (owner.limit == 0) return super.applyUserOffset(delta);
    if (delta > 0 && pixels > minScrollExtent) {
      final used = math.min(delta, pixels - minScrollExtent);
      super.applyUserOffset(used);
      delta -= used;
    }
    final next = (owner.reach + delta).clamp(0.0, owner.limit);
    final consumed = next - owner.reach;
    if (consumed != 0) {
      owner.reach = next;
      owner.changed();
    }
    if (delta < consumed) super.applyUserOffset(delta - consumed);
  }

  @override
  void goBallistic(double velocity) {
    super.goBallistic(
      owner.reach > 0 && pixels <= minScrollExtent ? 0 : velocity,
    );
  }

  @override
  void pointerScroll(double delta) {
    if (delta > 0 && owner.reach > 0) {
      final used = math.min(owner.reach, delta);
      owner.reach -= used;
      owner.changed();
      delta -= used;
    }
    super.pointerScroll(delta);
  }
}
