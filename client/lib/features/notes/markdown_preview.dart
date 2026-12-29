import 'package:flutter/material.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

class MarkdownModeSwitch extends StatelessWidget {
  const MarkdownModeSwitch({
    super.key,
    required this.index,
    required this.onSelect,
    this.split = false,
  });
  final int index;
  final bool split;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Segments(
    items: ['编辑', '预览', if (split) '双栏'],
    index: index,
    fontSize: PrismSize.caption,
    onSelect: (i) {
      if (i == 1) dismissEditor();
      onSelect(i);
    },
  );
}

class MarkdownPreview extends StatelessWidget {
  const MarkdownPreview({super.key, required this.title, required this.body, this.beforeBody});
  final String title, body;
  final Widget? beforeBody;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: PrismTypography.readingWidth),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          if (title.trim().isNotEmpty) Text(title, style: PrismTypography.title),
          ?beforeBody,
          if (body.isNotEmpty)
            PrismMarkdown(text: body, mode: PrismMarkdownMode.reading)
          else
            label('还没有正文', color: context.prism.ink3),
        ],
      ),
    ),
  );
}
