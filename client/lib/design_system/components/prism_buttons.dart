import 'package:flutter/gestures.dart' show kPrimaryButton, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

enum PrismInteraction { rest, hovered, pressed, disabled }

typedef PrismControlBuilder = Widget Function(BuildContext, PrismInteraction);

/// Shared mouse, keyboard, touch and accessibility behavior. The neutral focus
/// ring sits outside the layout box so keyboard traversal never moves a label.
class PrismPressable extends StatefulWidget {
  const PrismPressable({
    super.key,
    required this.onPressed,
    required this.builder,
    this.radius = PrismGeometry.button,
    this.label,
    this.toggled,
    this.selected,
    this.expanded,
    this.focusNode,
    this.touchTarget = true,
    this.pressScale = 1,
  });

  final VoidCallback? onPressed;
  final PrismControlBuilder builder;
  final double radius;
  final String? label;
  final bool? toggled;
  final bool? selected;
  final bool? expanded;
  final FocusNode? focusNode;
  final bool touchTarget;
  final double pressScale;

  @override
  State<PrismPressable> createState() => _PrismPressableState();
}

class _PrismPressableState extends State<PrismPressable> {
  bool _hover = false;
  bool _press = false;
  bool _focus = false;
  Offset? _down;

  void _release() {
    _down = null;
    if (_press) setState(() => _press = false);
  }

  @override
  void didUpdateWidget(PrismPressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null) _hover = _press = _focus = false;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final state = !enabled
        ? PrismInteraction.disabled
        : _press
        ? PrismInteraction.pressed
        : _hover
        ? PrismInteraction.hovered
        : PrismInteraction.rest;
    final platform = Theme.of(context).platform;
    final touch =
        widget.touchTarget &&
        (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
    Widget child = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius),
        border: _focus && enabled
            ? Border.all(
                color: context.prism.ink2,
                width: 1.5,
                strokeAlign: BorderSide.strokeAlignOutside,
              )
            : null,
      ),
      child: widget.builder(context, state),
    );
    if (touch) {
      child = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      );
    }
    return Semantics(
      container: true,
      label: widget.label,
      enabled: enabled,
      button: widget.toggled == null,
      toggled: widget.toggled,
      selected: widget.selected,
      expanded: widget.expanded,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        enabled: enabled,
        focusNode: widget.focusNode,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (value) => setState(() => _focus = value),
        onShowHoverHighlight: (value) => setState(() => _hover = value),
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled && widget.pressScale == 1
              ? (_) => setState(() => _press = true)
              : null,
          onTapUp: enabled ? (_) => _release() : null,
          onTapCancel: enabled ? _release : null,
          onTap: widget.onPressed,
          child: widget.pressScale == 1
              ? child
              : Listener(
                  behavior: HitTestBehavior.opaque,
                  // onTapDown alone waits for the tap deadline. Reflect contact
                  // immediately without claiming a surrounding list's drag.
                  onPointerDown: enabled
                      ? (event) {
                          if (event.buttons != kPrimaryButton) return;
                          _down = event.position;
                          setState(() => _press = true);
                        }
                      : null,
                  onPointerMove: (event) {
                    if (_down != null && (event.position - _down!).distance > kTouchSlop) {
                      _release();
                    }
                  },
                  onPointerCancel: (_) => _release(),
                  onPointerUp: (_) => _release(),
                  child: AnimatedScale(
                    scale: _press ? widget.pressScale : 1,
                    duration: PrismMotion.duration(
                      context,
                      _press ? PrismMotion.press : PrismMotion.hover,
                    ),
                    curve: PrismMotion.ease,
                    child: child,
                  ),
                ),
        ),
      ),
    );
  }
}

enum PrismButtonStyle { primary, secondary, ghost, quiet, capsule, voice }

class PrismButton extends StatelessWidget {
  const PrismButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.style = PrismButtonStyle.primary,
    this.leading,
    this.trailing,
    this.pill = false,
    this.stretch = false,
    this.focusNode,
    this.tooltip,
    this.selected,
  });

  final String label;
  final VoidCallback? onPressed;
  final PrismButtonStyle style;
  final PrismIcons? leading;
  final PrismIcons? trailing;
  final bool pill;
  final bool stretch;
  final FocusNode? focusNode;
  final String? tooltip;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final compact = style == PrismButtonStyle.ghost || style == PrismButtonStyle.quiet;
    final round = pill || style == PrismButtonStyle.capsule || style == PrismButtonStyle.voice;
    final mobileAction =
        stretch &&
        (Theme.of(context).platform == TargetPlatform.android ||
            Theme.of(context).platform == TargetPlatform.iOS);
    final radius = mobileAction
        ? PrismGeometry.pane
        : round
        ? PrismGeometry.pill
        : compact
        ? PrismGeometry.small
        : PrismGeometry.button;
    final button = PrismPressable(
      onPressed: onPressed,
      pressScale: .985,
      focusNode: focusNode,
      radius: radius,
      selected: selected,
      builder: (context, state) {
        final hovered = state == PrismInteraction.hovered || state == PrismInteraction.pressed;
        final disabled = state == PrismInteraction.disabled;
        final (base, fg, stroke) = switch (style) {
          PrismButtonStyle.primary => (t.primary, t.onPrimary, null),
          PrismButtonStyle.secondary => (
            pill ? Colors.transparent : t.pane,
            pill ? t.ink2 : t.ink1,
            pill ? t.line : t.line2,
          ),
          PrismButtonStyle.ghost => (Colors.transparent, hovered ? t.ink1 : t.ink2, null),
          PrismButtonStyle.quiet => (Colors.transparent, hovered ? t.ink2 : t.ink3, null),
          PrismButtonStyle.capsule => (t.accentSoft, t.accentInk, null),
          PrismButtonStyle.voice => (t.subtle, t.ink1, t.line2),
        };
        final fill = style == PrismButtonStyle.primary
            ? Color.lerp(base, fg, hovered ? .12 : 0)!
            : Color.alphaBlend(hovered ? t.hover : Colors.transparent, base);
        return AnimatedOpacity(
          opacity: disabled ? .48 : 1,
          duration: PrismMotion.duration(context, PrismMotion.hover),
          curve: PrismMotion.hoverCurve,
          child: AnimatedContainer(
            duration: PrismMotion.duration(context, PrismMotion.hover),
            curve: PrismMotion.hoverCurve,
            constraints: BoxConstraints(
              minHeight: mobileAction
                  ? 40
                  : pill || style == PrismButtonStyle.voice
                  ? 31
                  : compact
                  ? 25
                  : 28,
            ),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(radius),
              border: stroke == null ? null : Border.all(color: stroke, width: context.hairline),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: compact
                  ? 8
                  : style == PrismButtonStyle.primary
                  ? 13
                  : 11,
              vertical: 3,
            ),
            child: Row(
              mainAxisSize: stretch ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leading != null) ...[
                  PrismIcon(leading!, size: PrismIcon.small, color: fg),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: PrismTypography.ui(
                      compact ? 11.5 : 12,
                      height: 1.25,
                      weight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 5),
                  PrismIcon(trailing!, size: PrismIcon.small, color: fg),
                ],
              ],
            ),
          ),
        );
      },
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

class PrismIconButton extends StatelessWidget {
  const PrismIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.focusNode,
    this.size = PrismIcon.regular,
  });
  final PrismIcons icon;
  final String label;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: PrismPressable(
        onPressed: onPressed,
        pressScale: .985,
        label: label,
        focusNode: focusNode,
        builder: (context, state) => AnimatedContainer(
          duration: PrismMotion.duration(context, PrismMotion.hover),
          curve: PrismMotion.hoverCurve,
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: switch (state) {
              PrismInteraction.hovered || PrismInteraction.pressed => t.hover,
              _ => Colors.transparent,
            },
            borderRadius: BorderRadius.circular(PrismGeometry.button),
          ),
          child: Center(
            child: PrismIcon(
              icon,
              size: size,
              color: switch (state) {
                PrismInteraction.rest => t.ink2,
                PrismInteraction.disabled => t.ink3,
                _ => t.ink1,
              },
            ),
          ),
        ),
      ),
    );
  }
}
