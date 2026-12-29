import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/features/collections/controller.dart';
import 'package:prism_client/shell/horizontal_drag.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';

/// Handset detail transition. The route's own progress reveals the retained
/// parent during a drag. Android predictive back and touch share one driver.
class PrismSwipeBack extends ConsumerStatefulWidget {
  const PrismSwipeBack({
    super.key,
    required this.uri,
    required this.animation,
    required this.child,
  });
  final Uri uri;
  final Animation<double> animation;
  final Widget child;

  @override
  ConsumerState<PrismSwipeBack> createState() => _PrismSwipeBackState();
}

class _PrismSwipeBackState extends ConsumerState<PrismSwipeBack>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _drag = AnimationController(vsync: this)..addListener(_update);
  late ModalRoute<dynamic> _route;
  bool _tracking = false, _predictive = false, _drivingRoute = false;
  bool get _current =>
      _route.isCurrent && ModalRoute.of(Navigator.of(context).context)?.isCurrent != false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context)!;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _drag.dispose();
    super.dispose();
  }

  bool _begin({bool predictive = false}) {
    if (!_current || _tracking || !widget.animation.isCompleted || _route.popGestureInProgress) {
      return false;
    }
    _drivingRoute = _route.popGestureEnabled;
    if (predictive && !_drivingRoute) return false;
    _predictive = predictive;
    _tracking = true;
    if (_drivingRoute) _route.handleStartBackGesture(progress: 1);
    return true;
  }

  void _update() {
    if (_drivingRoute) _route.handleUpdateBackGestureProgress(progress: 1 - _drag.value);
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    if (event.isButtonEvent || !_begin(predictive: true)) return false;
    _drag.value = event.progress;
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) {
    if (_predictive) _drag.value = event.progress;
  }

  @override
  void handleCommitBackGesture() => unawaited(_finish(true));

  @override
  void handleCancelBackGesture() => unawaited(_finish(false));

  Future<void> _finish(bool commit, [double velocity = 0]) async {
    if (!_tracking || _drag.isAnimating) return;
    final system = _predictive;
    final spring = PrismMotion.sheetFor(context);
    final guarded = _route.popDisposition == RoutePopDisposition.doNotPop;
    if (commit && !system && !guarded) unawaited(HapticFeedback.lightImpact());
    try {
      if (commit && !guarded) {
        if (spring == null) {
          _drag.value = 1;
        } else {
          await _drag
              .animateTo(
                1,
                duration: PrismMotion.detail * (1 - _drag.value),
                curve: PrismMotion.ease,
              )
              .orCancel;
        }
      } else if (spring != null) {
        await _drag
            .animateWith(SpringSimulation(spring, _drag.value, 0, velocity, snapToEnd: true))
            .orCancel;
      }
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    if (!commit || guarded) _drag.value = 0;
    final driving = _drivingRoute;
    _tracking = _predictive = _drivingRoute = false;
    if (driving) {
      if (commit && _current && _route.popDisposition == RoutePopDisposition.pop) {
        _route.handleCommitBackGesture();
        return;
      }
      _route.handleCancelBackGesture();
    }
    _drag.value = 0;
    if (commit && _current) {
      // Unsaved drafts and direct links go through the same PopScope chain
      // as the system back button; never pop the only shell page.
      final handled = await Navigator.of(context).maybePop();
      if (!handled && mounted && _current) {
        await Navigator.of(context, rootNavigator: true).maybePop();
      }
    }
  }

  bool _canDrag() {
    final uri = widget.uri;
    if (!uri.path.startsWith('/collections/') && !uri.path.startsWith('/topics/')) {
      return !uri.path.startsWith('/views/');
    }
    final id = uri.pathSegments.last;
    final kind = ref.watch(
      collectionProvider((
        id: id,
        view: uri.queryParameters['view'],
      )).select((data) => data.valueOrNull?.view.kind),
    );
    return switch (kind) {
      null ||
      ViewKind.table ||
      ViewKind.board ||
      ViewKind.graph ||
      ViewKind.map ||
      ViewKind.compare => false,
      _ => true,
    };
  }

  @override
  Widget build(BuildContext context) {
    final uri = widget.uri;
    final guarded =
        uri.queryParameters['ask'] == '1' ||
        uri.queryParameters['edit'] == '1' ||
        uri.path == '/notes/write' &&
            ref.watch(
              captureProvider(
                DraftKeys.writing(uri.queryParameters['date']),
              ).select((draft) => draft.canSave),
            );
    final width = context.screenWidth;
    final t = context.prism;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return PopScope<void>(
      canPop: !guarded,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && guarded) {
          unawaited(Navigator.of(context, rootNavigator: true).maybePop());
        }
      },
      child: PrismHorizontalDrag(
        enabled: _canDrag(),
        leadingPriority: true,
        onStart: (_) => _begin(),
        onUpdate: (details) {
          if (!_tracking || _predictive || _drag.isAnimating) return;
          _drag.value += details.delta.dx / width;
        },
        onEnd: (details) {
          if (_predictive) return;
          final velocity = details.velocity.pixelsPerSecond.dx;
          unawaited(_finish(velocity > 480 || _drag.value > .32, velocity / width));
        },
        onCancel: () {
          if (!_predictive) unawaited(_finish(false));
        },
        child: AnimatedBuilder(
          animation: Listenable.merge([widget.animation, _drag]),
          builder: (context, child) {
            final progress = widget.animation.value;
            final offset = _tracking
                ? _drag.value
                : reduced
                ? 0.0
                : widget.animation.status == AnimationStatus.reverse
                ? PrismMotion.ease.transform(1 - progress)
                : 1 - PrismMotion.ease.transform(progress);
            return Stack(
              fit: StackFit.expand,
              children: [
                if (offset > 0) ColoredBox(color: t.ink1.withValues(alpha: .10 * (1 - offset))),
                FractionalTranslation(
                  key: const ValueKey('detail-position'),
                  translation: Offset(offset, 0),
                  child: DecoratedBox(
                    key: const ValueKey('detail-surface'),
                    decoration: BoxDecoration(
                      color: t.pane,
                      boxShadow: offset > 0 ? t.floatShadow : null,
                    ),
                    child: child,
                  ),
                ),
              ],
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}
