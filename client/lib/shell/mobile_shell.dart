import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/shell/horizontal_drag.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/session.dart';

class MobileShell extends StatelessWidget {
  const MobileShell({super.key, required this.uri, required this.child});
  final Uri uri;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hide = context.ime || !uri.showMobileDock;
    return SafeArea(
      // SafeArea adds only the gesture-bar clearance left after viewInsets.
      bottom: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: child),
          TweenAnimationBuilder<double>(
            duration: PrismMotion.duration(context, PrismMotion.dock),
            curve: PrismMotion.ease,
            tween: Tween(end: hide ? 0.0 : 1.0),
            builder: (context, visible, child) => Offstage(
              offstage: visible == 0,
              child: IgnorePointer(
                ignoring: hide,
                child: ClipRect(
                  clipBehavior: visible == 1 ? Clip.none : Clip.hardEdge,
                  child: Align(
                    heightFactor: visible,
                    alignment: Alignment.topCenter,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1 - visible)),
                      child: Opacity(opacity: visible, child: child),
                    ),
                  ),
                ),
              ),
            ),
            child: RepaintBoundary(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Row(
                  spacing: 9,
                  children: [
                    Expanded(child: _Dock(uri)),
                    const VoiceOrb(),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dock extends ConsumerStatefulWidget {
  const _Dock(this.uri);
  final Uri uri;
  @override
  ConsumerState<_Dock> createState() => _DockState();
}

class _DockState extends ConsumerState<_Dock> {
  double? _drag;

  void _select(int index) {
    final previous = _drag?.round() ?? widget.uri.tabIndex;
    if (index == previous && widget.uri.toString() == mobileDestinations[index].path) return;
    if (index != previous) {
      // Coalesced move events can cross multiple cell boundaries.
      final clicks = _drag == null ? 1 : (index - previous).abs();
      for (var i = 0; i < clicks; i++) {
        unawaited(HapticFeedback.selectionClick());
      }
    }
    navigate(context, ref, mobileDestinations[index].path);
  }

  void _scrub(double x, double width) {
    final position = (x / width * mobileDestinations.length - .5).clamp(
      0.0,
      mobileDestinations.length - 1.0,
    );
    if ((_drag?.round() ?? widget.uri.tabIndex) != position.round()) _select(position.round());
    setState(() => _drag = position);
  }

  void _end() {
    if (_drag != null) setState(() => _drag = null);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final index = _drag?.round() ?? widget.uri.tabIndex;
    final needsReply = ref.watch(needCountProvider.select((count) => count > 0));
    final position = _drag ?? index.clamp(0, mobileDestinations.length - 1).toDouble();
    final duration = PrismMotion.duration(context, PrismMotion.selection);
    return Container(
      key: const ValueKey('mobile-dock'),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), boxShadow: t.floatShadow),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: CustomPaint(
            foregroundPainter: context.topLight(26, elevated: true),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: context.surface(
                fill: t.elevated.withValues(alpha: .93),
                stroke: t.line2,
                radius: 999,
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final width = box.maxWidth;
                  final cell = width / mobileDestinations.length;
                  return PrismHorizontalDrag(
                    rightOnly: false,
                    onStart: (d) => _scrub(d.localPosition.dx, width),
                    onUpdate: (d) => _scrub(d.localPosition.dx, width),
                    onEnd: (_) => _end(),
                    onCancel: _end,
                    child: Stack(
                      children: [
                        AnimatedPositioned(
                          duration: _drag == null ? duration : Duration.zero,
                          curve: PrismMotion.ease,
                          left: (position + .5) * cell - 7,
                          bottom: 3,
                          child: AnimatedOpacity(
                            duration: duration,
                            opacity: index < 0 ? 0 : 1,
                            child: Container(
                              key: const ValueKey('dock-indicator'),
                              width: 14,
                              height: 2.5,
                              decoration: BoxDecoration(
                                color: t.accent,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            for (final (i, destination) in mobileDestinations.indexed)
                              Expanded(
                                child: _Tab(
                                  destination,
                                  i == index,
                                  () => _select(i),
                                  badge: needsReply && destination.path == '/assistant',
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab(this.destination, this.selected, this.onSelect, {required this.badge});
  final bool badge;
  final Destination destination;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return PrismPressable(
      key: ValueKey('mobile-${destination.path}'),
      touchTarget: false,
      selected: selected,
      label: badge ? '助手 · 待答' : null,
      radius: 999,
      onPressed: onSelect,
      builder: (context, state) => TweenAnimationBuilder<double>(
        duration: PrismMotion.duration(context, PrismMotion.selection),
        curve: PrismMotion.ease,
        tween: Tween(end: selected ? 1.0 : 0.0),
        builder: (context, progress, _) {
          final ink = Color.lerp(t.ink3, t.ink1, progress)!;
          return Container(
            constraints: BoxConstraints(minHeight: 52 - 2 * context.hairline),
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 2,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    PrismIcon(
                      destination.icon ?? PrismIcons.assistant,
                      key: ValueKey('tab-icon-${destination.path}'),
                      size: 16,
                      color: ink,
                    ),
                    if (badge)
                      Positioned(
                        key: const ValueKey('mobile-assistant-need'),
                        top: -1,
                        right: -5,
                        child: dot(t.sigNeed),
                      ),
                  ],
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    destination.short,
                    textAlign: TextAlign.center,
                    style: PrismTypography.navigation.copyWith(
                      color: ink,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class VoiceOrb extends StatelessWidget {
  const VoiceOrb({super.key});
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return PrismPressable(
      label: '语音输入',
      pressScale: .94,
      radius: 999,
      touchTarget: false,
      onPressed: () {
        unawaited(HapticFeedback.lightImpact());
        unawaited(openVoiceSheet(context));
      },
      builder: (context, state) => AnimatedContainer(
        key: const ValueKey('voice-orb'),
        duration: PrismMotion.duration(context, PrismMotion.press),
        curve: PrismMotion.ease,
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Color.lerp(t.primary, t.onPrimary, state == PrismInteraction.pressed ? .14 : 0),
          boxShadow: [
            BoxShadow(
              color: t.ink1.withValues(alpha: t.isDark ? .06 : .20),
              offset: const Offset(0, 8),
              blurRadius: 22,
            ),
          ],
        ),
        child: Center(child: PrismIcon(PrismIcons.microphone, size: 20, color: t.onPrimary)),
      ),
    );
  }
}
