import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';

class MobileShell extends ConsumerWidget {
  const MobileShell({super.key, required this.uri, required this.child});
  final Uri uri;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final hide = context.ime || uri.path == '/notes/write';
    return SafeArea(
      bottom: !context.ime,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: child),
          if (!hide)
            RepaintBoundary(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
                child: Row(
                  spacing: 9,
                  children: [
                    Expanded(
                      child: Container(
                        key: const ValueKey('mobile-dock'),
                        height: 50,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: t.floatShadow,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                            child: CustomPaint(
                              foregroundPainter: context.topLight(25, elevated: true),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                decoration: context.surface(
                                  fill: t.elevated.withValues(alpha: .93),
                                  stroke: t.line2,
                                  radius: 999,
                                ),
                                child: Row(
                                  children: [
                                    for (final d in destinations)
                                      Expanded(
                                        child: _Tab(
                                          d,
                                          uri.selected(d.path) ||
                                              d.path == '/notes' && uri.collectionArea,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const VoiceOrb(),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Tab extends ConsumerWidget {
  const _Tab(this.destination, this.selected);
  final Destination destination;
  final bool selected;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    return PrismPressable(
      key: ValueKey('mobile-${destination.path}'),
      touchTarget: false,
      selected: selected,
      radius: 999,
      onPressed: () {
        unawaited(HapticFeedback.selectionClick());
        navigate(context, ref, destination.path);
      },
      builder: (context, state) => SizedBox.expand(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              alignment: const Alignment(0, -.12),
              child: label(
                destination.short,
                size: 11,
                color: selected ? t.ink1 : t.ink3,
                strong: selected,
                height: 1.15,
              ),
            ),
            if (selected)
              Positioned(
                bottom: context.scale > 1.5 ? 5 : 10,
                child: Container(
                  width: 14,
                  height: 2.5,
                  decoration: BoxDecoration(
                    color: t.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
          ],
        ),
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
      radius: 999,
      touchTarget: false,
      onPressed: () {
        unawaited(HapticFeedback.lightImpact());
        unawaited(openVoiceSheet(context));
      },
      builder: (context, state) => AnimatedContainer(
        key: const ValueKey('voice-orb'),
        duration: PrismMotion.duration(context, PrismMotion.hover),
        width: 50,
        height: 50,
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
