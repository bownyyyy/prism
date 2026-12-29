import 'package:flutter/widgets.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// Use [expand] with a bounded height to give a scrollable child the remaining
/// space. Intrinsic height is useful for a pane in a larger scroll view.
class PrismPane extends StatelessWidget {
  const PrismPane({
    super.key,
    required this.child,
    this.title,
    this.leading,
    this.trailing,
    this.expand = false,
    this.padding = EdgeInsets.zero,
    this.maxContentWidth,
  });
  final String? title;
  final Widget? leading;
  final Widget? trailing;
  final Widget child;
  final bool expand;
  final EdgeInsetsGeometry padding;
  final double? maxContentWidth;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final border = BorderSide(width: context.hairline, color: t.line);
    final body = Padding(
      padding: padding,
      child: maxContentWidth == null
          ? child
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxContentWidth!),
                child: child,
              ),
            ),
    );
    const radius = PrismGeometry.pane;
    return CustomPaint(
      foregroundPainter: context.topLight(radius),
      child: Container(
        decoration: BoxDecoration(
          color: t.pane,
          borderRadius: BorderRadius.circular(radius),
          border: Border.fromBorderSide(border),
          boxShadow: t.paneShadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null || leading != null || trailing != null)
              Container(
                constraints: const BoxConstraints(minHeight: PrismGeometry.barHeight),
                padding: const EdgeInsets.fromLTRB(16, 0, 14, 0),
                decoration: BoxDecoration(border: Border(bottom: border)),
                child: LayoutBuilder(
                  builder: (context, size) => Row(
                    children: [
                      if (leading != null) ...[leading!, const SizedBox(width: 7)],
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            title ?? '',
                            style: PrismTypography.ui(
                              PrismSize.label.sp,
                              weight: FontWeight.w500,
                              color: t.ink2,
                            ),
                          ),
                        ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: size.maxWidth * .64),
                          child: trailing!,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (expand) Expanded(child: body) else Flexible(child: body),
          ],
        ),
      ),
    );
  }
}
