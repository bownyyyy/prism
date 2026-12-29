import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/diff_view.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class ConflictsPage extends ConsumerWidget {
  const ConflictsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(conflictsProvider);
    final rows = data.valueOrNull;
    if (rows == null) return NoticeView(data.hasError ? '冲突读取失败' : '正在核对…');
    if (rows.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 56),
        child: NoticeView('没有待处理的同步冲突', icon: PrismIcon(PrismIcons.check, size: 22)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 22,
      children: [
        for (final c in rows) _ConflictItem(key: ValueKey('${c.local.id}:${c.remote?.v}'), row: c),
      ],
    );
  }
}

class _ConflictItem extends ConsumerStatefulWidget {
  const _ConflictItem({super.key, required this.row});
  final Conflict row;
  @override
  ConsumerState<_ConflictItem> createState() => _ConflictItemState();
}

class _ConflictItemState extends ConsumerState<_ConflictItem> {
  bool _busy = false;
  String? _failure;
  Future<void> _resolve(Resolution choice) async {
    if (_busy) return;
    final c = widget.row;
    Json? fields;
    if (choice == Resolution.mergeEdit) {
      fields = await sheetDialog<Json>(context, _Merge(row: c), width: 560);
      if (!mounted || fields == null) return;
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await ref
          .read(libraryProvider)
          .request(
            ResolveConflict(c.local.id, choice, expectedRemote: c.remote?.v ?? 0, fields: fields),
          );
      if (mounted) await ref.read(conflictsProvider.notifier).refresh();
    } catch (e) {
      if (mounted) setState(() => _failure = failureText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  PrismDiffVersion _version(PrismObject? item) {
    if (item == null || item.deleted) return const PrismDiffVersion(text: '此版本已删除。', timestamp: '');
    final d = wall(item.updated);
    final content = [
      if (item.title.isNotEmpty &&
          (item.text.isEmpty || widget.row.local.title != widget.row.remote?.title))
        item.title,
      if (item.text.isNotEmpty) item.text,
      if (item.type == 'action' && item.data['start'] != null) '${item.data['start']}',
      if (item.type == 'record' && item.data['just'] == true) '仅记录不分析',
      if (item.deferred != null ||
          item.data['files'] != null ||
          item.data['photos'] != null ||
          item.data.containsKey('photo'))
        '含附件',
    ];
    return PrismDiffVersion(
      text: content.isEmpty ? item.type : content.join('\n\n'),
      timestamp: d == null ? 'v${item.v}' : 'v${item.v}  ·  ${PrismClock.hhmm(d)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final t = context.prism;
    final name = row.local.title.isNotEmpty ? '《${row.local.title}》' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          decoration: context.surface(fill: t.sigNeedBg, stroke: t.sigNeedBd, radius: 11),
          child: label(
            '离线修改冲突　$name本机与服务器上的内容不同。两个版本均已保留，请选择要保存的内容。',
            size: PrismSize.secondary,
            color: t.ink1,
            lines: null,
          ),
        ),
        DiffView(
          local: _version(row.local),
          server: _version(row.remote),
          onKeepLocal: _busy ? null : () => _resolve(Resolution.keepLocal),
          onUseServer: _busy ? null : () => _resolve(Resolution.acceptRemote),
          onMerge: _busy ? null : () => _resolve(Resolution.mergeEdit),
        ),
        if (_failure != null) label(_failure!, color: t.sigErr, lines: null),
      ],
    );
  }
}

class _Merge extends StatefulWidget {
  const _Merge({required this.row});
  final Conflict row;
  @override
  State<_Merge> createState() => _MergeState();
}

class _MergeState extends State<_Merge> {
  late final _title = TextEditingController(text: widget.row.local.title);
  late final _text = TextEditingController(text: widget.row.local.text);
  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final remote = row.remote;
    final thin = row.textOnly || row.local.deferred != null || remote?.deferred != null;
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text('合并编辑', style: PrismTypography.section),
        if (remote != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: context.surface(fill: t.subtle),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 7,
              children: [
                label('服务器版本 · 可复制所需段落', size: PrismSize.caption, color: t.ink2),
                if (remote.title.isNotEmpty)
                  SelectableText(remote.title, style: PrismTypography.cardTitle),
                SelectableText(remote.text, style: PrismTypography.chat),
              ],
            ),
          ),
        if (!thin) Field(controller: _title, hint: '标题'),
        Field(
          key: const ValueKey('merge-text'),
          controller: _text,
          hint: '合并后的内容',
          lines: 9,
          minLines: 4,
          style: PrismTypography.chat,
        ),
        label(
          thin ? '保留服务器附件，只更新正文。' : '其他字段和附件沿用本机版本。',
          lines: null,
          size: PrismSize.caption,
          color: t.ink2,
        ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            PrismButton(
              label: '取消',
              style: PrismButtonStyle.ghost,
              onPressed: () => Navigator.pop(context),
            ),
            PrismButton(
              label: '保存合并',
              onPressed: () => Navigator.pop(context, <String, Object?>{
                'text': _text.text,
                if (!thin && _title.text != row.local.title) 'title': _title.text,
              }),
            ),
          ],
        ),
      ],
    );
  }
}
