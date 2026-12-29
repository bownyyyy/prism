import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/notes/note_actions.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

final _archive =
    StateNotifierProvider.autoDispose<ProjectionReader<List<NoteRow>>, AsyncValue<List<NoteRow>>>(
      (ref) => ProjectionReader(ref.watch(libraryProvider), () => const ListArchivedNotes(), {
        'record',
        'policy',
      }),
    );
final _deleted = StateNotifierProvider.autoDispose
    .family<ProjectionReader<List<DeletedNoteRow>>, AsyncValue<List<DeletedNoteRow>>, int>(
      (ref, page) => ProjectionReader(
        ref.watch(libraryProvider),
        () => ListDeletedNotes(offset: page * 50, limit: 50),
        {'record', 'policy'},
      ),
    );

class TrashSheet extends ConsumerStatefulWidget {
  const TrashSheet({super.key, this.archived = false});
  final bool archived;
  @override
  ConsumerState<TrashSheet> createState() => _TrashSheetState();
}

class _TrashSheetState extends ConsumerState<TrashSheet> {
  int _pages = 1;
  bool _busy = false;
  Future<void> _run(Future<void> Function(Library) action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await attempt(context, () => action(ref.read(libraryProvider)));
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _erase([DeletedNoteRow? row]) async {
    final all = row == null;
    if (!await confirmChoice(
          context,
          all ? '清空回收站？' : '彻底删除「${row.title}」？',
          all ? '回收站中的所有笔记将无法恢复。' : '这篇笔记将无法恢复。',
          all ? '清空' : '彻底删除',
        ) ||
        !mounted) {
      return;
    }
    await _run((library) async {
      if (row == null) {
        await library.request(const EmptyTrash());
      } else {
        await library.request(Erase(row.id, expected: row.v));
      }
    });
  }

  Widget _row(
    String title,
    String? stamp,
    String restore,
    VoidCallback? onRestore,
    String remove,
    VoidCallback onRemove,
  ) {
    final t = context.prism;
    final date = wall(stamp);
    return PrismCard(
      subtle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            title,
            style: PrismTypography.cardTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (date != null)
            label(
              '${shortDate(date)}  ${PrismClock.hhmm(date)}',
              color: t.ink3,
              size: PrismSize.caption,
            ),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PrismButton(
                label: restore,
                style: PrismButtonStyle.secondary,
                onPressed: _busy ? null : onRestore,
              ),
              HoverTile(
                touch: true,
                onTap: _busy ? null : onRemove,
                padding: const EdgeInsets.all(8),
                child: label(remove, color: t.sigErr),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final archived = widget.archived;
    final saved = archived ? ref.watch(_archive) : null;
    final pages = [
      if (!archived)
        for (var i = 0; i < _pages; i++) ref.watch(_deleted(i)),
    ];
    final deleted = pages.expand((p) => p.valueOrNull ?? const <DeletedNoteRow>[]).toList();
    final error = saved?.hasError == true || pages.any((p) => p.hasError);
    final empty = archived
        ? saved?.valueOrNull?.isEmpty == true
        : pages.first.valueOrNull?.isEmpty == true;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(archived ? '已归档笔记' : '最近删除', style: PrismTypography.section)),
            if (deleted.isNotEmpty)
              PrismButton(
                label: '清空回收站',
                style: PrismButtonStyle.ghost,
                onPressed: _busy ? null : _erase,
              ),
            PrismIconButton(
              icon: PrismIcons.close,
              label: '关闭',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        if (error)
          label('读取失败')
        else if (empty)
          label(archived ? '暂无归档笔记' : '回收站为空', color: context.prism.ink3),
        for (final row in saved?.valueOrNull ?? const <NoteRow>[])
          _row(
            row.title,
            row.date,
            '恢复到笔记库',
            () => _run((library) async {
              await library.request(UpdateRecordMeta(row.id, row.v, archived: false));
            }),
            '删除',
            () => _run((library) async {
              if (await deleteObjects(context, library, [noteTarget(row)], '已删除笔记') &&
                  context.mounted) {
                Navigator.pop(context);
              }
            }),
          ),
        for (final row in deleted)
          _row(
            row.title,
            row.deletedAt,
            '恢复',
            !row.canRestore
                ? null
                : () => _run((library) async {
                    await library.request(RestoreDeletedObject(row.id, expected: row.v));
                  }),
            '彻底删除',
            () => _erase(row),
          ),
        if (pages.lastOrNull?.valueOrNull?.length == 50)
          PrismButton(label: '查看更多', onPressed: () => setState(() => _pages++)),
      ],
    );
  }
}
