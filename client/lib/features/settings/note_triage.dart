import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

final _scan =
    StateNotifierProvider.autoDispose<ProjectionReader<LegacyNoteScan>, AsyncValue<LegacyNoteScan>>(
      (ref) => ProjectionReader(ref.watch(libraryProvider), () => const ScanLegacyNotes(), {
        'record',
        'sync',
      }),
    );
final _archive =
    StateNotifierProvider.autoDispose<ProjectionReader<List<NoteRow>>, AsyncValue<List<NoteRow>>>(
      (ref) => ProjectionReader(ref.watch(libraryProvider), () => const ListArchivedNotes(), {
        'record',
        'sync',
      }),
    );

class NoteTriage extends ConsumerStatefulWidget {
  const NoteTriage({super.key});
  @override
  ConsumerState<NoteTriage> createState() => _NoteTriageState();
}

class _NoteTriageState extends ConsumerState<NoteTriage> {
  static const _choices = {
    NoteTriageChoice.markPersonal: '归为手记',
    NoteTriageChoice.markDistilled: '对话沉淀',
    NoteTriageChoice.softArchive: '归档',
    NoteTriageChoice.restoreArchived: '恢复',
  };
  final _selected = <(String, int)>{};
  int _page = 0;
  bool _busy = false;
  Future<void> _apply(NoteTriageChoice choice, List<(String, int)> entries) async {
    if (!mounted || _busy || entries.isEmpty) return;
    setState(() => _busy = true);
    try {
      final count = await ref
          .read(libraryProvider)
          .request(
            ApplyNoteTriage([for (final (id, v) in entries) NoteTriageAction(id, v, choice)]),
          );
      if (!mounted) return;
      setState(() => _selected.removeAll(entries));
      if (choice == NoteTriageChoice.softArchive) {
        notice(
          context,
          '已归档 $count 篇笔记',
          actionLabel: '撤销',
          onAction: () => _apply(NoteTriageChoice.restoreArchived, [
            for (final (id, v) in entries) (id, v + 1),
          ]),
        );
      } else {
        notice(
          context,
          choice == NoteTriageChoice.restoreArchived ? '已恢复 $count 篇笔记' : '已整理 $count 篇笔记',
        );
      }
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _actions(List<(String, int)> items, {bool batch = false}) => Wrap(
    spacing: 5,
    runSpacing: 5,
    children: [
      for (final entry in _choices.entries)
        if ((entry.key == NoteTriageChoice.restoreArchived) == (_page == 2))
          PrismButton(
            key: ValueKey('${batch ? 'batch' : items.first.$1}-${entry.key.name}'),
            label: entry.value,
            style: batch ? PrismButtonStyle.secondary : PrismButtonStyle.ghost,
            onPressed: _busy ? null : () => _apply(entry.key, items),
          ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final scan = ref.watch(_scan);
    final archive = ref.watch(_archive);
    if (scan.hasError || archive.hasError) {
      return NoticeView(
        '暂时无法读取旧笔记',
        action: PrismButton(
          label: '重新扫描',
          onPressed: () {
            ref.invalidate(_scan);
            ref.invalidate(_archive);
          },
        ),
      );
    }
    if (!scan.hasValue || !archive.hasValue) return const NoticeView('正在核对旧笔记…');
    final groups = [
      ('待核对', scan.requireValue.highConfidence),
      ('特征候选', scan.requireValue.heuristic),
      (
        '已归档',
        [
          for (final n in archive.requireValue)
            (id: n.id, v: n.v, title: n.title, reason: '已归档', preview: n.snippet),
        ],
      ),
    ];
    final rows = groups[_page].$2;
    final selected = [
      for (final row in rows)
        if (_selected.contains((row.id, row.v))) (row.id, row.v),
    ];
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (i, group) in groups.indexed)
              PrismFilterChip(
                key: ValueKey('triage-$i'),
                label: '${group.$1} ${group.$2.length}',
                selected: i == _page,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                        _page = i;
                        _selected.clear();
                      }),
              ),
          ],
        ),
        if (selected.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              label('已选 ${selected.length} 篇', medium: true),
              PrismButton(
                label: '取消选择',
                style: PrismButtonStyle.ghost,
                onPressed: _busy ? null : () => setState(_selected.clear),
              ),
            ],
          ),
          _actions(selected, batch: true),
        ],
      ],
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView.builder(
          primary: false,
          padding: EdgeInsets.all(context.narrow ? 16 : 24),
          itemCount: rows.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const SizedBox(height: 16),
                  if (rows.isEmpty) label(_page == 2 ? '还没有已归档笔记' : '没有待整理的笔记', color: t.ink3),
                ],
              );
            }
            final row = rows[i - 1];
            final key = (row.id, row.v);
            final checked = _selected.contains(key);
            return Padding(
              key: ValueKey('triage-${row.id}'),
              padding: const EdgeInsets.only(bottom: 16),
              child: PrismCard(
                padding: const EdgeInsets.all(16),
                subtle: checked,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        PrismStatusPill(label: row.reason, status: PrismStatus.neutral),
                        PrismFilterChip(
                          key: ValueKey('select-${row.id}'),
                          label: checked ? '已选' : '选择',
                          selected: checked,
                          onSelected: _busy
                              ? null
                              : (value) {
                                  if (value && selected.length >= 128) {
                                    notice(context, '一次最多可同步 128 篇，请先处理已选笔记。');
                                    return;
                                  }
                                  setState(() {
                                    if (value) {
                                      _selected.add(key);
                                    } else {
                                      _selected.remove(key);
                                    }
                                  });
                                },
                        ),
                      ],
                    ),
                    Text(
                      row.title,
                      style: PrismTypography.cardTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (row.preview.isNotEmpty)
                      PrismMarkdown(text: row.preview, mode: PrismMarkdownMode.compact),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PrismButton(
                        label: '查看原文',
                        style: PrismButtonStyle.ghost,
                        onPressed: () => showPrismModalSheet<void>(
                          context,
                          _Original(row.id),
                          desktopWidth: 650,
                        ),
                      ),
                    ),
                    _actions([key]),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Original extends ConsumerWidget {
  const _Original(this.id);
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(objectProvider(id));
    final note = item.valueOrNull;
    if (note is! RecordObject) return label(item.isLoading ? '正在读取…' : '原文已不可用');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: PrismIconButton(
            icon: PrismIcons.close,
            label: '关闭原文',
            onPressed: () => Navigator.pop(context),
          ),
        ),
        if (note.title.isNotEmpty) Text(note.title, style: PrismTypography.title),
        if (hasAttachments(note)) Attachments(note),
        if (note.data['quote'] case final String quote) Text(quote, style: PrismTypography.quote),
        PrismMarkdown(text: note.text, mode: PrismMarkdownMode.reading),
      ],
    );
  }
}
