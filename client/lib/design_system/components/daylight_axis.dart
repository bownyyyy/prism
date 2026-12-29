import 'package:flutter/widgets.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// Vertical starts at "now", with earlier events managed by the caller.
/// The horizontal variant covers a whole day, [progress] in [0, 1].
class DaylightAxis extends StatelessWidget {
  const DaylightAxis({super.key, required this.now, required this.labels, required this.children})
    : progress = null;

  const DaylightAxis.ribbon({super.key, required double this.progress, this.now = ''})
    : assert(progress >= 0 && progress <= 1),
      labels = const [],
      children = const [];

  final String now;
  final List<String> labels;
  final List<Widget> children;
  final double? progress;

  static const double spine = 5;
  static const double ribbonHeight = 4;
  static const double dot = 9;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final position = progress;
    if (position != null) {
      return Semantics(
        label: now.isEmpty ? null : '现在 $now',
        child: SizedBox(
          height: dot,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                height: ribbonHeight,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(PrismGeometry.pill),
                    gradient: LinearGradient(
                      colors: [t.dlNight, t.dlDawn, t.dlNoon, t.dlGold, t.dlDusk, t.dlNight],
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment(2 * position - 1, 0),
                child: Container(
                  width: dot,
                  height: dot,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: t.accent,
                    border: Border.all(color: t.pane, width: 2),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final scale = MediaQuery.textScalerOf(context);
    final labelWidth = (3.25 * scale.scale(PrismSize.badge.sp)).ceilToDouble();
    final rowHeight = (scale.scale(PrismSize.caption.sp) * 1.5).ceilToDouble();
    final start = labelWidth + 10;
    final end = start + spine + 10;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: rowHeight * labels.length + 10),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: labelWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final hour in labels)
                  SizedBox(
                    height: rowHeight,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        hour,
                        maxLines: 1,
                        style: PrismTypography.metric(
                          PrismSize.badge.sp,
                          weight: FontWeight.w400,
                          color: t.ink3,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            left: start,
            top: 2,
            bottom: 8,
            width: spine,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(PrismGeometry.pill),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    for (final color in [t.dlNoon, t.dlGold, t.dlDusk, t.dlNight])
                      color.withValues(alpha: .88),
                  ],
                  stops: const [0, .30, .62, 1],
                ),
              ),
            ),
          ),
          Positioned(
            left: start + (spine - dot) / 2,
            top: (rowHeight - dot) / 2,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: t.accent,
                boxShadow: [
                  BoxShadow(color: t.accentSoft, spreadRadius: 4.5),
                  BoxShadow(color: t.pane, spreadRadius: 3),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(left: end),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: rowHeight,
                  child: Row(
                    children: [
                      Text(
                        '现在 $now',
                        maxLines: 1,
                        style: PrismTypography.metric(
                          PrismSize.caption.sp,
                          weight: FontWeight.w600,
                          color: t.accentInk,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: SizedBox(
                          height: context.hairline,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  t.accent.withValues(alpha: .45),
                                  t.accent.withValues(alpha: 0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                for (var i = 0; i < children.length; i++) ...[
                  SizedBox(height: i == 0 ? 11 : 9),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
