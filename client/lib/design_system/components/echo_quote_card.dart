import 'package:flutter/widgets.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

class EchoQuoteCard extends StatelessWidget {
  const EchoQuoteCard({
    super.key,
    required this.quote,
    required this.sourceDate,
    required this.explanation,
    required this.onOpen,
    required this.onDismiss,
    this.heading = '相关旧记录',
  });

  final String heading;
  final String quote;
  final String sourceDate;
  final String explanation;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 17),
      decoration: BoxDecoration(
        color: t.warm,
        border: Border.all(color: t.quoteBorder, width: context.hairline),
        borderRadius: BorderRadius.circular(PrismGeometry.pane),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const PrismLogo(width: 13),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      heading,
                      style: PrismTypography.ui(
                        PrismSize.caption.sp,
                        weight: FontWeight.w600,
                        color: t.ink1,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                sourceDate,
                style: PrismTypography.metric(
                  PrismSize.caption.sp,
                  weight: FontWeight.w400,
                  color: t.ink2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(width: 2, color: t.sigQuote)),
            ),
            padding: const EdgeInsets.only(left: 13),
            child: Text(quote, style: PrismTypography.quote.copyWith(color: t.ink1)),
          ),
          const SizedBox(height: 9),
          Text(
            explanation,
            style: PrismTypography.ui(PrismSize.secondary.sp, height: 1.55, color: t.ink2),
          ),
          const SizedBox(height: 11),
          Wrap(
            spacing: 7,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PrismButton(label: '打开原笔记', style: PrismButtonStyle.secondary, onPressed: onOpen),
              PrismButton(label: '不再提示此类关联', style: PrismButtonStyle.quiet, onPressed: onDismiss),
            ],
          ),
        ],
      ),
    );
  }
}
