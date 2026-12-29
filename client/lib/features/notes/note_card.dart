import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

String? originBadge(RecordOrigin origin) => switch (origin) {
  RecordOrigin.aiSaved => 'AI 沉淀',
  RecordOrigin.conversationDistilled => '对话沉淀',
  RecordOrigin.quote => '摘录',
  RecordOrigin.personal => null,
};

class NoteCard extends ConsumerWidget {
  const NoteCard(this.row, {super.key, this.showDate = false});
  final NoteRow row;
  final bool showDate;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final date = wall(row.date);
    return HoverTile(
      fill: t.elevated,
      stroke: t.line,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      onTap: () => navigate(context, ref, notePath(row.id)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              if (date != null)
                label(
                  showDate ? '${date.day} 日  ${PrismClock.hhmm(date)}' : PrismClock.hhmm(date),
                  color: t.ink3,
                  size: PrismSize.caption,
                ),
              if (originBadge(row.origin) case final badge?)
                label(badge, color: t.accentInk, size: PrismSize.caption),
              if (row.photo) label('照片', color: t.ink2, size: PrismSize.caption),
              if (row.local) label('仅本机', color: t.ink2, size: PrismSize.caption),
            ],
          ),
          Text(
            row.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: PrismTypography.serif(
              PrismSize.cardTitle.sp,
              weight: FontWeight.w500,
              height: 1.4,
              color: t.ink1,
            ),
          ),
          if (row.snippet.isNotEmpty)
            PrismMarkdown(
              text: row.snippet,
              mode: PrismMarkdownMode.compact,
              previewLines: 2,
              selectable: false,
            ),
        ],
      ),
    );
  }
}
