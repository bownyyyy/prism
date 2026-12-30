import 'dart:async';

import 'package:flutter/material.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

@immutable
class PrismToolStep {
  const PrismToolStep({
    required this.name,
    required this.source,
    required this.permission,
    this.failure,
    this.pending,
    this.onOpen,
  });
  final String name;
  final String source;
  final String permission;
  final String? failure;
  final String? pending;
  final VoidCallback? onOpen;
}

class ToolRunSummary extends StatefulWidget {
  const ToolRunSummary({
    super.key,
    required this.summary,
    required this.steps,
    this.elapsed,
    this.running = false,
    this.initiallyExpanded = false,
    this.onExpansionChanged,
  });

  final String summary;
  final String? elapsed;
  final List<PrismToolStep> steps;
  final bool running;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;

  @override
  State<ToolRunSummary> createState() => _ToolRunSummaryState();
}

class _ToolRunSummaryState extends State<ToolRunSummary> with SingleTickerProviderStateMixin {
  late bool _expanded = widget.initiallyExpanded;
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    lowerBound: .46,
    upperBound: 1,
    value: 1,
    duration: PrismMotion.pulse,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updatePulse();
  }

  @override
  void didUpdateWidget(ToolRunSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updatePulse();
  }

  void _updatePulse() {
    if (widget.running &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled) {
      if (!_pulse.isAnimating) unawaited(_pulse.repeat(reverse: true));
    } else {
      _pulse.stop();
      _pulse.value = 1;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final duration = PrismMotion.duration(context, PrismMotion.hover);
    final details = _expanded
        ? Container(
            margin: const EdgeInsets.only(top: 6, left: 12),
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: t.line2, width: context.hairline),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final step in widget.steps)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          step.name,
                          style: PrismTypography.ui(
                            PrismSize.label.sp,
                            color: t.ink1,
                            weight: FontWeight.w500,
                          ),
                        ),
                        if (step.onOpen == null)
                          Text(
                            step.source,
                            style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink2),
                          )
                        else
                          PrismButton(
                            label: step.source,
                            onPressed: step.onOpen,
                            trailing: PrismIcons.chevronRight,
                            style: PrismButtonStyle.ghost,
                          ),
                        Text(
                          step.failure ?? step.pending ?? step.permission,
                          style: PrismTypography.ui(
                            PrismSize.caption.sp,
                            color: step.failure != null
                                ? t.sigErr
                                : step.pending != null
                                ? t.sigWait
                                : t.ink3,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          )
        : const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrismPressable(
            expanded: _expanded,
            onPressed: widget.steps.isEmpty
                ? null
                : () {
                    setState(() => _expanded = !_expanded);
                    widget.onExpansionChanged?.call(_expanded);
                  },
            builder: (context, state) => AnimatedContainer(
              duration: duration,
              curve: PrismMotion.hoverCurve,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(PrismGeometry.button),
                border: Border.all(color: t.line, width: context.hairline),
                color: state == PrismInteraction.hovered || state == PrismInteraction.pressed
                    ? Color.alphaBlend(t.hover, t.subtle)
                    : t.subtle,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FadeTransition(
                    opacity: _pulse,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.steps.any((s) => s.failure != null)
                            ? t.sigErr
                            : widget.running
                            ? t.sigWork
                            : widget.steps.any((s) => s.pending != null)
                            ? t.sigWait
                            : t.sigOk,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      widget.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink2),
                    ),
                  ),
                  if (widget.elapsed != null) ...[
                    const SizedBox(width: 7),
                    Text(
                      widget.elapsed!,
                      style: PrismTypography.metric(
                        PrismSize.caption.sp,
                        weight: FontWeight.w400,
                        color: t.ink3,
                      ),
                    ),
                  ],
                  if (widget.steps.isNotEmpty) ...[
                    const SizedBox(width: 3),
                    AnimatedRotation(
                      turns: _expanded ? .25 : 0,
                      duration: duration,
                      curve: PrismMotion.hoverCurve,
                      child: PrismIcon(
                        PrismIcons.chevronRight,
                        size: PrismIcon.small,
                        color: t.ink3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (duration == Duration.zero)
            details
          else
            AnimatedSize(
              duration: duration,
              curve: PrismMotion.hoverCurve,
              alignment: Alignment.topLeft,
              child: details,
            ),
        ],
      ),
    );
  }
}
