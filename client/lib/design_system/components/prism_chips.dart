import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

enum PrismStatus { need, working, verified, waiting, error, neutral }

class PrismStatusPill extends StatelessWidget {
  const PrismStatusPill({super.key, required this.status, required this.label, this.icon});
  final PrismStatus status;
  final String label;
  final PrismIcons? icon;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final (ink, fill, border) = switch (status) {
      PrismStatus.need => (t.sigNeed, t.sigNeedBg, t.sigNeedBd),
      PrismStatus.working => (t.sigWork, t.sigWorkBg, null),
      PrismStatus.verified => (t.sigOk, t.sigOkBg, null),
      PrismStatus.waiting => (t.sigWait, t.sigWaitBg, null),
      PrismStatus.error => (t.sigErr, t.sigErrBg, t.sigErrBd),
      PrismStatus.neutral => (t.ink2, t.subtle, t.line),
    };
    final stroke = border == null ? 0.0 : context.hairline;
    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(PrismGeometry.pill),
        border: border == null ? null : Border.all(color: border, width: stroke),
      ),
      padding: EdgeInsets.symmetric(horizontal: 7.5 - stroke, vertical: 2.5 - stroke),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[PrismIcon(icon!, color: ink, size: 12), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              label,
              style: PrismTypography.metric(
                PrismSize.badge.sp,
                weight: FontWeight.w600,
                color: ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PrismFilterChip extends StatelessWidget {
  const PrismFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.icon,
    this.focusNode,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final PrismIcons? icon;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final ink = selected ? t.accentInk : t.ink2;
    return PrismPressable(
      selected: selected,
      focusNode: focusNode,
      radius: PrismGeometry.pill,
      onPressed: onSelected == null
          ? null
          : () {
              final platform = Theme.of(context).platform;
              if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) {
                unawaited(HapticFeedback.selectionClick());
              }
              onSelected!(!selected);
            },
      builder: (context, state) => AnimatedContainer(
        duration: PrismMotion.duration(context, PrismMotion.hover),
        curve: PrismMotion.hoverCurve,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(PrismGeometry.pill),
          border: Border.all(color: selected ? t.accentSoft : t.line, width: context.hairline),
          color: Color.alphaBlend(
            state == PrismInteraction.pressed
                ? t.line
                : state == PrismInteraction.hovered
                ? t.hover
                : Colors.transparent,
            selected ? t.accentSoft : Colors.transparent,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              PrismIcon(icon!, size: PrismIcon.small, color: ink),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                style: PrismTypography.ui(
                  PrismSize.label.sp,
                  weight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: state == PrismInteraction.disabled ? t.ink3 : ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PrismSwitch extends StatelessWidget {
  const PrismSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.focusNode,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final duration = PrismMotion.duration(context, PrismMotion.hover);
    return PrismPressable(
      radius: PrismGeometry.pill,
      label: label,
      toggled: value,
      focusNode: focusNode,
      onPressed: onChanged == null ? null : () => onChanged!(!value),
      builder: (context, state) => AnimatedOpacity(
        duration: duration,
        opacity: state == PrismInteraction.disabled ? .45 : 1,
        child: AnimatedContainer(
          duration: duration,
          curve: PrismMotion.hoverCurve,
          width: 32,
          height: 18,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(PrismGeometry.pill),
            color: value ? t.primary : t.line2,
            boxShadow: state == PrismInteraction.hovered || state == PrismInteraction.pressed
                ? [BoxShadow(color: t.hover, spreadRadius: 3)]
                : const [],
          ),
          child: AnimatedAlign(
            duration: duration,
            curve: PrismMotion.hoverCurve,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: duration,
              curve: PrismMotion.hoverCurve,
              height: 14,
              width: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? t.onPrimary : t.pane,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
