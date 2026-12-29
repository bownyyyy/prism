import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';

/// Observes the list's own clamped overscroll. Does not add another drag
/// recognizer, move the scroll offset, or arm on a ballistic overshoot.
class PrismPullRefresh extends StatefulWidget {
  const PrismPullRefresh({super.key, required this.child, this.onRefresh});
  final Widget child;
  final Future<void> Function()? onRefresh;
  static const double threshold = 72;

  @override
  State<PrismPullRefresh> createState() => _PrismPullRefreshState();
}

class _PrismPullRefreshState extends State<PrismPullRefresh> with TickerProviderStateMixin {
  late final _pull = AnimationController(vsync: this, upperBound: 1.35);
  late final _spin = AnimationController(vsync: this, duration: PrismMotion.pulse);
  bool _armed = false, _refreshing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      if (_refreshing) _spin.stop();
      if (_pull.isAnimating) _pull.value = 0;
    }
  }

  @override
  void dispose() {
    _pull.dispose();
    _spin.dispose();
    super.dispose();
  }

  void _rest() {
    _armed = false;
    final spring = PrismMotion.sheetFor(context);
    if (spring == null) {
      _pull.value = 0;
    } else {
      unawaited(_pull.animateWith(SpringSimulation(spring, _pull.value, 0, 0, snapToEnd: true)));
    }
  }

  Future<void> _release() async {
    final refresh = widget.onRefresh;
    if (_pull.value < 1 || refresh == null) {
      _rest();
      return;
    }
    _refreshing = true;
    _pull.value = 1;
    if (!MediaQuery.disableAnimationsOf(context)) unawaited(_spin.repeat());
    try {
      await refresh();
    } finally {
      if (mounted) {
        _refreshing = false;
        _spin.stop();
        _rest();
      }
    }
  }

  bool _onScroll(ScrollNotification event) {
    if (event.depth != 0 || event.metrics.axisDirection != AxisDirection.down || _refreshing) {
      return false;
    }
    if (event is ScrollStartNotification && event.dragDetails != null) {
      _pull.value = 0;
      _armed = false;
    } else if (event is OverscrollNotification &&
        event.dragDetails != null &&
        event.metrics.extentBefore == 0) {
      // A short list can overscroll at either end. Let an upward reversal
      // unwind the pull even when the scroll position cannot change.
      if (_pull.value == 0 && event.overscroll >= 0) return false;
      _pull.value -= event.overscroll / PrismPullRefresh.threshold;
      if (!_armed && _pull.value >= 1) {
        _armed = true;
        unawaited(HapticFeedback.selectionClick());
      }
    } else if (event is ScrollUpdateNotification &&
        event.metrics.extentBefore > 0 &&
        _pull.value > 0) {
      _pull.value = 0;
    } else if (event is ScrollEndNotification && _pull.value > 0 && !_pull.isAnimating) {
      unawaited(_release());
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Stack(
      fit: StackFit.expand,
      children: [
        Listener(
          onPointerCancel: (_) {
            if (!_refreshing && _pull.value > 0) _rest();
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.child,
          ),
        ),
        IgnorePointer(
          child: ClipRect(
            child: AnimatedBuilder(
              animation: Listenable.merge([_pull, _spin]),
              builder: (context, child) {
                final amount = _pull.value;
                if (amount == 0) return const SizedBox.shrink();
                return Align(
                  alignment: Alignment.topCenter,
                  child: Transform.translate(
                    offset: Offset(0, 32 * amount - 22),
                    child: Opacity(
                      opacity: math.min(1, amount * 1.5),
                      child: Container(
                        key: const ValueKey('pull-indicator'),
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: t.elevated,
                          border: Border.all(color: t.line, width: context.hairline),
                          boxShadow: t.paneShadow,
                        ),
                        child: Center(
                          child: Transform.rotate(
                            angle: MediaQuery.disableAnimationsOf(context)
                                ? 0
                                : math.pi * (2 * _spin.value + amount - 1),
                            child: PrismIcon(
                              PrismIcons.refresh,
                              size: 14,
                              color: amount >= 1 ? t.ink1 : t.ink3,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
