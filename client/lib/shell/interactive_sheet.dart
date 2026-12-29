import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:prism_client/design_system/components/prism_pickers.dart';
import 'package:prism_client/design_system/components/prism_sheets.dart';
import 'package:prism_client/design_system/prism_layout.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/shell/horizontal_drag.dart';

/// Own the drag progress for exactly as long as the modal barrier, including
/// its reverse animation after the result Future has completed.
class PrismSheetRoute<T> extends RawDialogRoute<T> {
  PrismSheetRoute({
    required BuildContext context,
    required String label,
    required Color scrim,
    required Widget child,
    required this.axis,
  }) : super(
         barrierLabel: label,
         barrierColor: scrim,
         transitionDuration: PrismMotion.duration(
           context,
           axis == Axis.vertical ? PrismMotion.voice : PrismMotion.sidebar,
         ),
         transitionBuilder: (context, animation, secondary, child) => child,
         pageBuilder: (context, animation, secondary) => child,
       );

  final Axis axis;
  final _drag = ValueNotifier<double>(0);

  @override
  Duration get reverseTransitionDuration =>
      transitionDuration == Duration.zero ? Duration.zero : PrismMotion.drawer;

  @override
  Widget buildModalBarrier() => ValueListenableBuilder<double>(
    valueListenable: _drag,
    child: super.buildModalBarrier(),
    builder: (context, progress, child) =>
        Opacity(key: const ValueKey('sheet-scrim'), opacity: 1 - progress, child: child),
  );

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }
}

Future<T?> sheetDialog<T>(BuildContext context, Widget child, {double width = 434}) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: context.prism.ink1.withValues(alpha: context.prism.isDark ? .10 : .14),
      transitionDuration: PrismMotion.duration(context, PrismMotion.dialog),
      transitionBuilder: (context, animation, _, child) =>
          PrismMotion.dialogTransition(context, animation, child),
      pageBuilder: (context, _, _) => SafeArea(
        child: Dialog(
          // The shell already follows each frame of the Android IME animation.
          // Dialog consumes its own viewInsets above the shell; don't lag behind.
          insetAnimationDuration: context.handset
              ? Duration.zero
              : PrismMotion.duration(context, const Duration(milliseconds: 100)),
          insetPadding: const EdgeInsets.all(16),
          elevation: 0,
          backgroundColor: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: CustomPaint(
              foregroundPainter: context.topLight(15, elevated: true),
              child: Container(
                decoration: context.surface(
                  radius: 15,
                  stroke: context.prism.line2,
                  shadow: context.prism.floatShadow,
                ),
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.all(20),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );

Future<T?> showPrismModalSheet<T>(BuildContext context, Widget child, {double desktopWidth = 460}) {
  if (!context.handset) return sheetDialog<T>(context, child, width: desktopWidth);
  return Navigator.of(context, rootNavigator: true).push(
    PrismSheetRoute<T>(
      context: context,
      axis: Axis.vertical,
      label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      scrim: context.prism.isDark
          ? context.prism.shell.withValues(alpha: .62)
          : context.prism.ink1.withValues(alpha: .18),
      child: _MobileSheet(child: child),
    ),
  );
}

class _MobileSheet extends StatelessWidget {
  const _MobileSheet({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: PrismSheetSurface(child: PrismSheetBody(child: child)),
        ),
      ),
    );
  }
}

/// [anchor] is a global pointer position. Without one, place a desktop menu
/// below the invoking control. Only a selection runs a callback, after pop.
Future<void> showPrismActionSheet(
  BuildContext context, {
  String? title,
  required List<PrismActionItem> actions,
  Offset? anchor,
}) async {
  if (actions.isEmpty) return;
  final selection = context.handset
      ? showPrismModalSheet<PrismActionItem>(
          context,
          PrismActionList(actions: actions, title: title),
        )
      : showPrismActionMenu(context, actions: actions, title: title, anchor: anchor);
  final picked = await selection;
  if (context.mounted) picked?.onTap();
}

Future<DateTime?> pickPrismDate(BuildContext context, DateTime initial) =>
    showPrismModalSheet<DateTime>(
      context,
      PrismDateTimePicker(initial: DateTime(initial.year, initial.month, initial.day)),
      desktopWidth: 380,
    );

Future<TimeOfDay?> pickPrismTime(BuildContext context, TimeOfDay initial) async {
  // A fixed calendar day keeps today's daylight-saving change from
  // normalizing an hour chosen for a different appointment date.
  final result = await showPrismModalSheet<DateTime>(
    context,
    PrismDateTimePicker(initial: DateTime(2000, 1, 1, initial.hour, initial.minute), time: true),
    desktopWidth: 380,
  );
  return result == null ? null : TimeOfDay.fromDateTime(result);
}

/// Mounted on the card itself, not its full-screen alignment or keyboard
/// padding. Thresholds and drag distances are measured in the card's pixels.
class PrismSheetSurface extends StatefulWidget {
  const PrismSheetSurface({super.key, required this.child, this.onDismiss});
  final Widget child;
  final VoidCallback? onDismiss;

  @override
  State<PrismSheetSurface> createState() => _PrismSheetSurfaceState();
}

class _PrismSheetSurfaceState extends State<PrismSheetSurface> with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this)..addListener(_fade);
  late PrismSheetRoute<dynamic> _route;
  double _extent = 1, _distance = 0;
  bool _tracking = false;
  bool get _vertical => _route.axis == Axis.vertical;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context)! as PrismSheetRoute<dynamic>;
  }

  void _fade() => _route._drag.value = (_offset.value / _extent).clamp(0.0, 1.0);

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _start(DragStartDetails details) {
    if (!_route.isCurrent || !_route.animation!.isCompleted) return;
    _tracking = true;
    _offset.stop();
    final size = context.size!;
    _extent = math.max(1, _vertical ? size.height : size.width);
    _distance = _offset.value;
  }

  void _move(DragUpdateDetails details) {
    if (!_tracking) return;
    _distance += details.primaryDelta!;
    _offset.value = _distance >= 0
        ? _distance
        : _vertical
        ? -12 * (1 - math.exp(_distance / 96))
        : 0;
  }

  void _release([DragEndDetails? details]) {
    if (!_tracking || !_route.isCurrent) return;
    _tracking = false;
    final velocity = details?.primaryVelocity ?? 0;
    if (details != null &&
        (velocity > (_vertical ? 500 : 480) || _offset.value > _extent * (_vertical ? .30 : .32))) {
      if (context.handset) unawaited(HapticFeedback.lightImpact());
      widget.onDismiss?.call();
      Navigator.of(context).pop();
      return;
    }
    final spring = PrismMotion.sheetFor(context);
    if (spring == null) {
      _offset.value = 0;
    } else {
      unawaited(
        _offset.animateWith(SpringSimulation(spring, _offset.value, 0, velocity, snapToEnd: true)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final animation = _route.animation!;
    final spring = PrismMotion.sheetFor(context);
    final entry = spring == null || !_vertical ? null : SpringSimulation(spring, 0, 1, 0);
    final inset =
        MediaQuery.viewInsetsOf(context).bottom + MediaQuery.viewPaddingOf(context).bottom;
    final surface = AnimatedBuilder(
      animation: Listenable.merge([animation, _offset]),
      builder: (context, child) {
        final value = animation.value;
        final exiting = animation.status == AnimationStatus.reverse;
        final travel = spring == null || animation.isCompleted
            ? 0.0
            : exiting
            ? PrismMotion.ease.transform(1 - value)
            : entry == null
            ? 1 - PrismMotion.sidebarCurve.transform(value)
            : 1 - entry.x(value * PrismMotion.voice.inMilliseconds / 1000);
        final delta = _offset.value * (1 - travel) + (_vertical ? 16 + inset : 0) * travel;
        return FractionalTranslation(
          translation: _vertical ? Offset(0, travel) : Offset(travel, 0),
          child: Transform.translate(
            offset: _vertical ? Offset(0, delta) : Offset(delta, 0),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
    if (!_vertical) {
      return PrismHorizontalDrag(
        enabled: context.narrow,
        leadingPriority: true,
        onStart: _start,
        onUpdate: _move,
        onEnd: _release,
        onCancel: _release,
        child: surface,
      );
    }
    return Listener(
      onPointerCancel: (_) => _release(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: _start,
        onVerticalDragUpdate: _move,
        onVerticalDragEnd: _release,
        onVerticalDragCancel: _release,
        child: surface,
      ),
    );
  }
}
