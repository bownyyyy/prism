import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/dynamic_ext.dart';
import 'package:prism_client/features/collections/controller.dart';
import 'package:prism_client/features/collections/controls.dart';
import 'package:prism_client/features/collections/editors.dart';
import 'package:prism_client/features/dynamic_views/view_registry.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart' show ViewFrame;
import 'package:prism_client/features/notes/ask.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class CollectionsHub extends ConsumerWidget {
  const CollectionsHub({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalog = ref.watch(catalogProvider);
    final data = catalog.valueOrNull;
    final t = context.prism;
    final mobile = context.handset;
    Widget section(String title, bool topic, List<CatalogItem> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: PrismTypography.section),
            PrismButton(
              label: topic ? '新建主题' : '新建集合',
              leading: PrismIcons.plus,
              style: PrismButtonStyle.secondary,
              onPressed: () => newCollection(context, ref, topic: topic),
            ),
          ],
        ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: label(
              topic ? '把想一起读的笔记放在一个主题里。' : '把经常记录的事放在一起，按自己的方式查看。',
              color: t.ink2,
              lines: null,
            ),
          ),
        for (final (index, o) in items.indexed)
          HoverTile(
            key: ValueKey('hub-${o.id}'),
            touch: true,
            onTap: () => navigate(context, ref, topic ? topicPath(o.id) : collectionPath(o.id)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            child: Row(
              spacing: 12,
              children: [
                dot(collectionColor(t, o.color, index), size: 9),
                Expanded(child: label(o.title, lines: null, size: PrismSize.body, medium: true)),
                if (!context.narrow && wall(o.created) != null)
                  label(shortDate(wall(o.created)!), color: t.ink2, size: PrismSize.caption),
                PrismIcon(PrismIcons.chevronRight, size: 14, color: t.ink3),
              ],
            ),
          ),
      ],
    );
    return WorkspacePane(
      header: PaneBar(
        window: true,
        height: 61,
        leading: PrismIconButton(
          icon: PrismIcons.arrowLeft,
          label: '返回笔记库',
          onPressed: () => navigate(context, ref, '/notes'),
        ),
        title: Text('集合与主题', style: PrismTypography.heading),
        children: [
          if (mobile && context.scale > 1.35)
            PrismIconButton(
              label: '扩展管理',
              icon: PrismIcons.settings,
              onPressed: () => navigate(context, ref, extensionPath()),
            )
          else
            PrismButton(
              label: '扩展管理',
              style: PrismButtonStyle.ghost,
              leading: PrismIcons.settings,
              onPressed: () => navigate(context, ref, extensionPath()),
            ),
        ],
      ),
      child: data == null
          ? NoticeView(catalog.hasError ? '暂时无法读取集合' : '正在读取集合…')
          : SingleChildScrollView(
              primary: false,
              padding: EdgeInsets.all(mobile ? 16 : 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 20,
                    children: [
                      section('集合', false, data.collections),
                      Divider(color: t.line, height: 1),
                      section('个人主题', true, data.topics),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// Citations can contain just a view id. Resolve its parent using the same
/// policy projection before replacing the temporary route with its deep link.
class ViewDestination extends ConsumerWidget {
  const ViewDestination(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(projectedObjectProvider(id));
    final o = state.valueOrNull;
    final available =
        o is ViewObject &&
        validId(o.data['collectionId']) &&
        (o.data['status'] ?? 'active') == 'active';
    if (available) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && GoRouterState.of(context).uri.pathSegments.last == id) {
          context.go(collectionPath(o.collectionId!, view: id));
        }
      });
    }
    return WorkspacePane(
      child: NoticeView(
        state.isLoading || available ? '正在打开视图…' : '这个视图暂不可用',
        action: PrismButton(
          label: '查看全部集合',
          onPressed: () => navigate(context, ref, '/collections'),
        ),
      ),
    );
  }
}

class CollectionScreen extends ConsumerStatefulWidget {
  const CollectionScreen({super.key, required this.id, this.view, this.topic = false});
  final String id;
  final String? view;
  final bool topic;
  @override
  ConsumerState<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends ConsumerState<CollectionScreen> {
  String _text = '';
  String? _sort;
  bool _desc = false, _search = false;
  @override
  void didUpdateWidget(CollectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.view != widget.view) {
      _text = '';
      _sort = null;
      _desc = false;
      _search = false;
    }
  }

  void _go(String path) => navigate(context, ref, path);
  void _all() => _go('/collections');

  Future<void> _actions(CollectionData data) async {
    final choice = await chooseValue(context, '${data.topic ? '主题' : '集合'}选项', {
      'find': '排序与筛选',
      if (!data.topic && data.item.writable && !data.view.fallback) 'view': '新建视图',
      if (!data.topic && !data.view.fallback) 'schema': '管理字段',
      if (data.editable && !data.topic) 'note': '收录笔记',
      'history': '查看记录',
      'all': '全部集合与主题',
      'extensions': '扩展管理',
    });
    if (!mounted) return;
    switch (choice) {
      case 'find':
        setState(() => _search = true);
      case 'view':
        await newView(context, ref, data);
      case 'schema':
        await manageFields(context, data);
      case 'note':
        await includeNote(context, ref, data);
      case 'all':
        _all();
      case 'extensions':
        _go(extensionPath());
      case 'history':
        await _history(data);
    }
  }

  Future<void> _history(CollectionData data) async {
    final items = await attempt(
      context,
      () => ref.read(libraryProvider).request(CollectionActivity(data.item.id)),
    );
    if (!mounted || items == null) return;
    final target = await sheetDialog<String>(
      context,
      Builder(
        builder: (c) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 11,
          children: [
            const DialogHeading('查看记录'),
            if (wall(data.item.created) case final DateTime day)
              label('${longDate(day)}建立', lines: null, color: c.prism.ink2),
            for (final e in items)
              HoverTile(
                onTap: e.workId == null ? null : () => Navigator.pop(c, taskPath(e.workId!)),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                fill: c.prism.subtle,
                child: label(
                  '${e.author == 'bot' ? 'AI 助手' : '本人'} · ${e.after == 1 ? '建立' : '修改'}'
                  '${e.after == null ? '' : ' · v${e.after}'}${wall(e.at) == null ? '' : ' · ${shortDate(wall(e.at)!)}'}',
                  lines: null,
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: PrismButton(
                label: '全部活动记录',
                style: PrismButtonStyle.secondary,
                onPressed: () => Navigator.pop(c, '/assistant?tab=ledger'),
              ),
            ),
          ],
        ),
      ),
    );
    if (mounted && target != null) _go(target);
  }

  Future<void> _order(CollectionData data) async {
    final next = await chooseValue(context, '排序方式', {
      '': '按原来的顺序',
      'created': '建立日期',
      'updated': '修改日期',
      'title': '名称',
      for (final f in data.fields)
        if (f.kind != FieldKind.media && f.kind != FieldKind.ref) f.id: f.label,
    }, selected: _sort ?? '');
    if (mounted && next != null) setState(() => _sort = next.isEmpty ? null : next);
  }

  Widget _filters(CollectionData data) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
    child: Row(
      spacing: 5,
      children: [
        Expanded(
          child: Field(
            key: ValueKey('filter-${data.view.id}'),
            hint: '筛选记录…',
            onChanged: (s) => setState(() => _text = s),
            autofocus: !context.handset,
          ),
        ),
        PrismButton(label: '排序', style: PrismButtonStyle.ghost, onPressed: () => _order(data)),
        if (_sort != null)
          PrismIconButton(
            icon: _desc ? PrismIcons.chevronDown : PrismIcons.arrowUp,
            label: _desc ? '降序' : '升序',
            onPressed: () => setState(() => _desc = !_desc),
          ),
        PrismIconButton(
          icon: PrismIcons.close,
          label: '清除筛选',
          onPressed: () => setState(() {
            _search = false;
            _text = '';
            _sort = null;
          }),
        ),
      ],
    ),
  );

  Widget _header(BuildContext context, CollectionData data, bool compact) {
    final t = context.prism;
    final book = data.item;
    final mobile = context.handset;
    final stacked = mobile || context.screenWidth < 1050 || context.scale > 1.18;
    final plugin = data.columns.firstOrNull;
    final month = wall(book.created)?.month;
    final (source, detail) = data.topic
        ? ('个人主题', '${data.rows.length} 篇收录')
        : plugin != null
        ? ('含${plugin.label}自动计算扩展', 'v${plugin.release}')
        : (
            '${book.author == 'bot' ? '由 AI 助手' : '由本人'}建立${month == null ? '' : '于 $month 月'}',
            '查看记录',
          );
    final pill = HoverTile(
      key: const ValueKey('provenance'),
      fill: t.subtle,
      stroke: t.line,
      radius: stacked && context.scale >= 1.3 ? 10 : 999,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      onTap: plugin == null ? () => _history(data) : () => _go(extensionPath(plugin.plugin.id)),
      child: data.topic || !stacked || context.scale < 1.3
          ? label(
              '$source · $detail',
              color: t.ink2,
              size: PrismSize.caption,
              lines: stacked ? null : 2,
            )
          : Wrap(
              spacing: 4,
              children: [
                label(source, color: t.ink2, size: PrismSize.caption, lines: null),
                label('· $detail', color: t.ink2, size: PrismSize.caption, lines: null),
              ],
            ),
    );
    final title = Row(
      spacing: 10,
      children: [
        dot(collectionColor(t, data.view.color ?? book.color), size: 10),
        Flexible(
          child: Text(
            book.title,
            style: PrismTypography.heading,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (!stacked) Flexible(child: pill),
      ],
    );
    final tabs = _ViewTabs(data);
    final add = PrismButton(
      key: const ValueKey('add-record'),
      label: data.topic ? '收录笔记' : '添加记录',
      leading: PrismIcons.plus,
      onPressed: () => ViewFrame(data, data.rows, compare: (_) {}).add(context, ref),
    );
    final more = PrismIconButton(
      key: const ValueKey('collection-actions'),
      label: '更多选项',
      icon: PrismIcons.more,
      onPressed: () => _actions(data),
    );
    final ask = PrismButton(
      key: const ValueKey('ask-topic'),
      label: '问 AI 助手',
      style: PrismButtonStyle.secondary,
      onPressed: () => _go('${topicPath(book.id)}?ask=1'),
    );
    if (stacked) {
      return Container(
        decoration: BoxDecoration(border: Border(bottom: context.edge)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PaneBar(
              window: true,
              divider: false,
              leading: PrismIconButton(label: '返回集合', icon: PrismIcons.arrowLeft, onPressed: _all),
              title: title,
              children: [more],
            ),
            if (!compact)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 1, 14, 9),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    pill,
                    Row(
                      spacing: 6,
                      children: [
                        Expanded(
                          child: data.topic
                              ? Align(alignment: Alignment.centerLeft, child: ask)
                              : tabs,
                        ),
                        if (data.editable && data.view.kind != ViewKind.form)
                          if (context.scale > 1.3 || context.screenWidth < 360)
                            PrismButton(
                              key: const ValueKey('add-record'),
                              label: data.topic ? '收录' : '添加',
                              tooltip: data.topic ? '收录笔记' : '添加记录',
                              onPressed: add.onPressed,
                            )
                          else
                            add,
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }
    return PaneBar(
      height: data.topic ? 58 : 62,
      window: true,
      padding: const EdgeInsets.only(left: 22, right: 14),
      title: title,
      children: [
        if (!data.topic) SizedBox(width: data.views.length > 4 ? 295 : 274, child: tabs) else ask,
        if (data.editable && data.view.kind != ViewKind.form)
          Padding(padding: const EdgeInsets.only(left: 6), child: add),
        more,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final key = (id: widget.id, view: widget.view);
    final state = ref.watch(collectionProvider(key));
    final data = state.valueOrNull;
    if (data == null || data.topic != widget.topic) {
      return WorkspacePane(
        header: PaneBar(
          window: true,
          title: label('集合与主题', medium: true),
          leading: PrismIconButton(icon: PrismIcons.arrowLeft, label: '返回集合', onPressed: _all),
        ),
        child: NoticeView(
          state.isLoading ? '正在读取…' : '这页暂时无法查看',
          detail: state.isLoading ? null : '可以在扩展管理中查看启用状态。',
          action: PrismButton(label: '扩展管理', onPressed: () => _go(extensionPath())),
        ),
      );
    }
    if (data.topic && GoRouterState.of(context).uri.queryParameters['ask'] == '1') {
      return AskPane(id: data.item.id, topic: true);
    }
    return LayoutBuilder(
      builder: (context, b) {
        final compact = b.maxHeight < 350 || context.ime;
        return WorkspacePane(
          header: _header(context, data, compact),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (data.requiresDefinitions && data.version.schema != null)
                InlineNotice(
                  '部分记录需要旧版字段才能安全显示。',
                  action: PrismButton(
                    label: '读取旧版字段',
                    style: PrismButtonStyle.secondary,
                    onPressed: () => attempt(
                      context,
                      () => ref
                          .read(libraryProvider)
                          .request(LoadPriorDefinitions(data.version.schema!)),
                    ),
                  ),
                ),
              if (_search) _filters(data),
              Expanded(
                child: DynamicViewRenderer(
                  data,
                  key: ValueKey((data.item.id, data.view.id)),
                  text: _text,
                  sort: _sort,
                  desc: _desc,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ViewTabs extends ConsumerWidget {
  const _ViewTabs(this.data);
  final CollectionData data;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final views = data.views.isEmpty ? [data.view] : data.views;
    void pick(String id) =>
        navigate(context, ref, collectionPath(data.item.id, view: id.isEmpty ? null : id));
    final active = views.indexWhere((v) => v.id == data.view.id).clamp(0, views.length - 1);
    return LayoutBuilder(
      builder: (context, b) {
        final mobile = context.handset;
        final plus = data.item.writable && !data.view.fallback ? (mobile ? 42.0 : 26.0) : 0.0;
        final width = b.maxWidth - 8 - plus;
        // Display only whole segments. The selected one always stays visible.
        double extent(ViewDefinition v) {
          final painter = TextPainter(
            text: TextSpan(
              text: v.title,
              style: PrismTypography.ui(PrismSize.label.sp, weight: FontWeight.w600),
            ),
            textScaler: MediaQuery.textScalerOf(context),
            textDirection: TextDirection.ltr,
          )..layout();
          final value = painter.width.ceilToDouble() + 20;
          painter.dispose();
          return value;
        }

        final sizes = views.map(extent).toList();
        final all = sizes.fold(0.0, (a, b) => a + b) <= width;
        var first = active, last = active;
        final menu = all
            ? 0.0
            : mobile
            ? 42.0
            : 28.0;
        var space = width - sizes[active] - menu;
        if (all) {
          first = 0;
          last = views.length - 1;
        } else {
          while (true) {
            if (first > 0 &&
                sizes[first - 1] <= space &&
                (last == views.length - 1 || active - first <= last - active)) {
              first--;
              space -= sizes[first];
            } else if (last < views.length - 1 && sizes[last + 1] <= space) {
              last++;
              space -= sizes[last];
            } else if (first > 0 && sizes[first - 1] <= space) {
              first--;
              space -= sizes[first];
            } else {
              break;
            }
          }
        }
        final visible = views.sublist(first, last + 1);
        return Align(
          alignment: mobile ? Alignment.centerLeft : Alignment.centerRight,
          child: Container(
            decoration: context.surface(fill: t.subtle, radius: 8),
            padding: const EdgeInsets.all(2.5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, v) in visible.indexed)
                  Flexible(
                    flex: sizes[first + i].round(),
                    child: HoverTile(
                      key: ValueKey('view-${v.id}'),
                      onTap: () => pick(v.id),
                      active: v.id == data.view.id,
                      fill: v.id == data.view.id ? t.pane : Colors.transparent,
                      stroke: v.id == data.view.id ? t.line : Colors.transparent,
                      radius: 6,
                      padding: EdgeInsets.symmetric(vertical: mobile ? 9 : 4, horizontal: 8),
                      child: label(
                        v.title,
                        lines: 2,
                        size: PrismSize.label,
                        strong: v.id == data.view.id,
                        height: 1.25,
                        color: v.id == data.view.id ? t.ink1 : t.ink2,
                      ),
                    ),
                  ),
                if (!all)
                  SizedBox(
                    width: menu,
                    child: PrismIconButton(
                      key: const ValueKey('all-views'),
                      icon: PrismIcons.chevronDown,
                      label: '全部视图',
                      size: 14,
                      onPressed: () async {
                        final id = await chooseValue(context, '全部视图', {
                          for (final v in views) v.id: v.title,
                        }, selected: data.view.id);
                        if (context.mounted && id != null) pick(id);
                      },
                    ),
                  ),
                if (plus > 0)
                  SizedBox(
                    width: plus,
                    child: PrismIconButton(
                      key: const ValueKey('new-view'),
                      icon: PrismIcons.plus,
                      size: 13,
                      label: '新建视图',
                      onPressed: () => newView(context, ref, data),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
