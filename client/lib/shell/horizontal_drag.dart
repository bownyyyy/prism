import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Never enter Android's back-gesture strips. A horizontal recognizer leaves
/// vertical scrolling and any more specific child recognizers in the arena.
class PrismHorizontalDrag extends StatelessWidget {
  const PrismHorizontalDrag({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
    required this.child,
    this.rightOnly = true,
    this.enabled = true,
    this.leadingPriority = false,
  });

  final GestureDragStartCallback onStart;
  final GestureDragUpdateCallback onUpdate;
  final GestureDragEndCallback onEnd;
  final VoidCallback onCancel;
  final bool rightOnly, enabled, leadingPriority;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.systemGestureInsetsOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final settings = MediaQuery.gestureSettingsOf(context);
    // In the reader/editor a narrow strip *inside* the safe area competes
    // before text drag selection. Taps, long presses and vertical drags still
    // reach the content; elsewhere text and nested controls have priority.
    final split = insets.left + (leadingPriority ? 72 : 0);
    Widget detector(double left, double right, [Widget? content]) => RawGestureDetector(
      behavior: content == null ? HitTestBehavior.translucent : HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        if (enabled)
          _HorizontalDrag: GestureRecognizerFactoryWithHandlers<_HorizontalDrag>(
            _HorizontalDrag.new,
            (recognizer) => recognizer
              ..gestureSettings = settings
              ..left = left
              ..right = right
              ..rightOnly = rightOnly
              ..dragStartBehavior = DragStartBehavior.down
              ..onlyAcceptDragOnThreshold = true
              ..onStart = onStart
              ..onUpdate = onUpdate
              ..onEnd = onEnd
              ..onCancel = onCancel,
          ),
      },
      child: content,
    );
    final main = detector(split, width - insets.right, child);
    if (!leadingPriority) return main;
    return Stack(
      fit: StackFit.expand,
      children: [
        main,
        Positioned(left: 0, top: 0, bottom: 0, width: split, child: detector(insets.left, split)),
      ],
    );
  }
}

class _HorizontalDrag extends HorizontalDragGestureRecognizer {
  _HorizontalDrag()
    : super(supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus});

  late double left, right;
  late bool rightOnly;
  late Offset _origin;
  int? _pointer;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _pointer == null &&
      event.position.dx >= left &&
      event.position.dx < right &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointer = event.pointer;
    _origin = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    // DragGestureRecognizer normally reports an accepted pointer's cancel
    // as a drag end. A system interruption must never commit a dismissal.
    if (event is PointerCancelEvent) onCancel?.call();
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind kind, double? slop) {
    final delta = lastPosition.global - _origin;
    if (rightOnly && delta.dx <= 0 || delta.dx.abs() < delta.dy.abs() * 1.3) return false;
    return super.hasSufficientGlobalDistanceToAccept(kind, slop);
  }
}
