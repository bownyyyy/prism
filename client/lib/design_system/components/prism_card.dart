import 'package:flutter/material.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_layout.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';

class PrismCard extends StatelessWidget {
  const PrismCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    this.subtle = false,
    this.onTap,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool subtle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    const radius = 12.0;
    Widget surface(BuildContext context, PrismInteraction state) {
      final fill = subtle ? t.subtle : t.elevated;
      final color = switch (state) {
        PrismInteraction.hovered => Color.alphaBlend(t.hover, fill),
        PrismInteraction.pressed => Color.alphaBlend(t.hover, Color.alphaBlend(t.hover, fill)),
        _ => fill,
      };
      return CustomPaint(
        foregroundPainter: context.topLight(radius),
        child: AnimatedContainer(
          duration: PrismMotion.duration(context, PrismMotion.press),
          curve: PrismMotion.ease,
          constraints: onTap != null && context.handset
              ? const BoxConstraints(minHeight: 44)
              : null,
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: t.line, width: context.hairline),
            borderRadius: BorderRadius.circular(radius),
          ),
          padding: padding,
          child: child,
        ),
      );
    }

    if (onTap == null) return surface(context, PrismInteraction.rest);
    return PrismPressable(
      onPressed: onTap,
      radius: radius,
      pressScale: .99,
      touchTarget: false,
      builder: surface,
    );
  }
}
