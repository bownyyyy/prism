import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/features/notes/note_actions.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

String? originBadge(RecordOrigin origin) => switch (origin) {
  RecordOrigin.aiSaved => '对话沉淀',
  RecordOrigin.conversationDistilled => '对话沉淀',
  RecordOrigin.quote => '摘录',
  RecordOrigin.personal => null,
};

class NoteCard extends ConsumerWidget {
  const NoteCard(
    this.row, {
    super.key,
    this.showDate = false,
    this.active = false,
    this.checked,
    this.onSelect,
  });
  final NoteRow row;
  final bool showDate, active;
  final bool? checked;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final date = wall(row.date);
    Future<void> menu([Offset? point]) async {
      if (onSelect != null) {
        onSelect!();
        return;
      }
      await showNoteActions(
        context,
        ref,
        id: row.id,
        version: row.v,
        pinned: row.pinned,
        widget: row.widget,
        local: row.local,
        archived: row.archived,
        anchor: point,
      );
    }

    Widget badge(String text) => label(text, color: t.ink2, size: PrismSize.badge, medium: true);
    return GestureDetector(
      onLongPress: menu,
      onSecondaryTapDown: (details) => menu(details.globalPosition),
      child: PrismCard(
        onTap: onSelect ?? () => navigate(context, ref, notePath(row.id)),
        subtle: active || checked == true,
        padding: EdgeInsets.fromLTRB(checked == null ? 14 : 4, 11, 6, 11),
        child: Row(
          children: [
            if (checked != null)
              Checkbox(
                value: checked,
                onChanged: (_) => onSelect?.call(),
                activeColor: t.accent,
                checkColor: t.onPrimary,
                side: BorderSide(color: t.ink3),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 5,
                children: [
                  Text(
                    row.title,
                    maxLines: context.scale >= 1.3 ? 4 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: PrismTypography.cardTitle.copyWith(color: t.ink1),
                  ),
                  if (row.snippet.isNotEmpty && (row.snippet != row.title || row.passage != null))
                    _Snippet(row),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 7,
                    runSpacing: 3,
                    children: [
                      if (row.pinned)
                        PrismIcon(
                          PrismIcons.pin,
                          size: 13.5,
                          color: t.accentInk,
                          semanticLabel: '已置顶',
                        ),
                      if (date != null)
                        label(
                          showDate
                              ? '${date.month} 月 ${date.day} 日  ${PrismClock.hhmm(date)}'
                              : PrismClock.hhmm(date),
                          color: t.ink3,
                          size: PrismSize.caption,
                        ),
                      if (originBadge(row.origin) case final origin?) badge(origin),
                      if (row.local) badge('仅本机') else if (row.widget) badge('桌面'),
                    ],
                  ),
                ],
              ),
            ),
            if (row.photo)
              Padding(
                padding: const EdgeInsets.only(left: 7),
                child: PhotoThumb(row.id, row.v, cached: row.cached, width: 40, height: 40),
              ),
            if (checked == null)
              PrismIconButton(icon: PrismIcons.more, label: '更多笔记操作', onPressed: menu),
          ],
        ),
      ),
    );
  }
}

class _Snippet extends StatelessWidget {
  const _Snippet(this.entry);
  final NoteRow entry;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final range = entry.passage;
    final s = entry.snippet;
    final units = range == null
        ? null
        : Passage(range.start - entry.snippetAt, range.end - entry.snippetAt).units(s);
    final before = s.substring(0, units?.start ?? s.length).replaceAll(RegExp(r'\s+'), ' ');
    return Text.rich(
      TextSpan(
        style: PrismTypography.ui(PrismSize.secondary.sp, color: t.ink2, height: 1.5),
        children: [
          TextSpan(text: '${entry.snippetAt > 0 ? '…' : ''}$before'),
          if (units != null) ...[
            TextSpan(
              text: s.substring(units.start, units.end),
              style: TextStyle(backgroundColor: t.warm, color: t.ink1, fontWeight: FontWeight.w600),
            ),
            TextSpan(text: s.substring(units.end).replaceAll(RegExp(r'\s+'), ' ')),
          ],
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}
