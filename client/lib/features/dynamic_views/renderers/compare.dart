import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/state/session.dart';

class CompareView extends ConsumerStatefulWidget {
  const CompareView(this.frame, {super.key, this.first, this.close});
  final ViewFrame frame;
  final String? first;
  final VoidCallback? close;
  @override
  ConsumerState<CompareView> createState() => _CompareViewState();
}

class _CompareViewState extends ConsumerState<CompareView> {
  String? _a, _b;
  ViewRow? _prior;
  int _page = 0;
  bool _busy = false;
  String? _error;
  ViewFrame get frame => widget.frame;
  @override
  void initState() {
    super.initState();
    _a = widget.first;
  }

  @override
  void didUpdateWidget(CompareView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.frame.data, frame.data)) _prior = null;
  }

  Future<void> _choose(BuildContext button, int index, ViewRow left) async {
    final next = await chooseValue(button, index == 0 ? '第一条记录' : '第二条记录', {
      for (final row in frame.rows)
        if (index == 0 || row.id != left.id) row.id: row.title,
    }, selected: index == 0 ? _a : _b);
    if (!mounted || next == null) return;
    setState(() {
      if (index == 0) {
        _a = next;
        if (next == _b) _b = null;
      } else {
        _b = next;
      }
      _prior = null;
      _error = null;
      _page = index;
    });
  }

  Future<void> _history(ViewRow left) async {
    final data = frame.data;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = await ref.read(libraryProvider).request(EntryHistory(data.version, left.ref));
      if (!mounted || !identical(frame.data, data)) return;
      if (items.isEmpty) {
        setState(() => _error = '暂时没有可对照的旧版。');
        return;
      }
      final v = items.length == 1
          ? items.first.version
          : await chooseValue(context, '选择旧版', {
              for (final item in items) item.version: 'v${item.version} · ${item.title}',
            });
      if (mounted && identical(frame.data, data) && v != null) {
        setState(() {
          _prior = items.firstWhere((o) => o.version == v);
          _page = 1;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '暂时无法读取旧版，连接个人服务器后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final rows = frame.rows;
    final left = rows.where((r) => r.id == _a).firstOrNull ?? rows.first;
    final other = rows.where((r) => r.id != left.id);
    final contrast = frame.data.contradictions[left.id] ?? const <String>{};
    final right =
        _prior ??
        other.where((r) => r.id == _b).firstOrNull ??
        other.where((r) => contrast.contains(r.id)).firstOrNull ??
        other.firstOrNull;
    final pair = [left, ?right];
    final keys = <String, String>{
      '@title': '标题',
      if (pair.any((r) => r.text.isNotEmpty)) '@text': '原文',
      for (final f in frame.fields)
        if (pair.any((r) => r.values[f.id] != null) && !pair.every((r) => r.title == r.display(f)))
          f.id: f.label,
      if (pair.any((r) => r.exception != null)) '@exception': '反例',
    };
    String value(ViewRow row, String id) => switch (id) {
      '@title' => row.title,
      '@text' => row.text,
      '@exception' => row.exception ?? '',
      _ => row.display(frame.field(id)!),
    };
    bool differs(String key) => right != null && value(left, key) != value(right, key);
    final count = keys.keys.where(differs).length;
    Widget heading(int i) {
      final row = pair[i];
      final source = frame.source(row);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          ChoiceButton(
            row.title,
            key: ValueKey('compare-$i'),
            onTap: i == 1 && other.isEmpty ? null : (button) => _choose(button, i, left),
          ),
          label(
            '${i == 1 && contrast.contains(row.id) ? '已确认的反例 · ' : ''}${provenance(row)}',
            size: PrismSize.caption,
            color: t.ink2,
            lines: null,
          ),
          if (source != null)
            Align(
              alignment: Alignment.centerLeft,
              child: HoverTile(
                onTap: () => context.go(source),
                child: label('原笔记 ›', size: PrismSize.label, medium: true),
              ),
            ),
        ],
      );
    }

    Widget cell(int i, String id) {
      final s = value(pair[i], id);
      final emphasis = differs(id);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: emphasis && id == '@text' ? t.warm : t.pane,
          border: Border(
            left: BorderSide(width: 2, color: emphasis ? t.sigQuote : Colors.transparent),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 5,
          children: [
            label(keys[id]!, medium: true, size: PrismSize.caption, color: t.ink2, lines: null),
            SelectableText(
              s.isEmpty ? '—' : s,
              style: id == '@title'
                  ? PrismTypography.section
                  : PrismTypography.ui(PrismSize.body.sp, height: 1.72),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (c, b) {
        final split = b.maxWidth >= 680 * context.scale && right != null;
        final selected = right == null ? 0 : _page;
        Widget line(Widget Function(int) item) => split
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    Expanded(child: item(0)),
                    Expanded(child: item(1)),
                  ],
                ),
              )
            : item(selected);
        return ListView(
          primary: false,
          padding: viewInsets(context),
          children: [
            ViewTools(title: right == null ? '选择两条记录' : '$count 处不同', [
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  if (left.version > 1 && left.type == 'entry')
                    PrismButton(
                      key: const ValueKey('compare-history'),
                      label: _busy ? '读取中…' : '对照旧版',
                      leading: PrismIcons.history,
                      style: PrismButtonStyle.secondary,
                      onPressed: _busy ? null : () => _history(left),
                    ),
                  if (_prior != null && other.isNotEmpty)
                    PrismButton(
                      label: '对照另一条',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => setState(() => _prior = null),
                    ),
                  if (widget.close != null)
                    PrismButton(
                      label: '返回',
                      style: PrismButtonStyle.ghost,
                      onPressed: widget.close,
                    ),
                ],
              ),
            ]),
            if (_error != null) InlineNotice(_error!),
            if (right == null) const InlineNotice('可以选择旧版，或再添加一条记录。'),
            const SizedBox(height: 16),
            if (!split && right != null) ...[
              Segments(
                items: _prior == null ? const ['第一条', '第二条'] : ['当前版', '旧版 v${right.version}'],
                index: selected,
                expand: true,
                onSelect: (i) => setState(() => _page = i),
              ),
              const SizedBox(height: 13),
            ],
            line(heading),
            const SizedBox(height: 16),
            for (final key in keys.keys) ...[
              line((i) => cell(i, key)),
              Divider(color: t.line, height: 1, thickness: c.hairline),
            ],
          ],
        );
      },
    );
  }
}
