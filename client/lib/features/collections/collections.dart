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
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/features/shared/text_prompt.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

List<PrismActionItem> _manage(
  BuildContext context,
  WidgetRef ref,
  CatalogItem book, {
  VoidCallback? deleted,
}) {
  if (!book.writable) return const [];
  final library = ref.read(libraryProvider);
  final type = collectionNoun(context, topic: book.type == 'topic');
  return [
    PrismActionItem(
      label: '重命名',
      icon: PrismIcons.edit,
      onTap: () async {
        final title = await showPrismModalSheet<String>(
          context,
          TextPrompt('重命名', initial: book.title),
        );
        if (context.mounted && title != null && title != book.title) {
          await attempt(
            context,
            () => library.request(RenameCollection(book.id, book.version, title: title)),
          );
        }
      },
    ),
    PrismActionItem(
      label: '删除',
      icon: PrismIcons.trash,
      destructive: true,
      onTap: () async {
        final host = Navigator.of(context).context;
        if (!await confirmChoice(context, '删除$type「${book.title}」？', '收录的笔记会保留。', '删除') ||
            !context.mounted) {
          return;
        }
        await attempt(context, () async {
          await library.request(DeleteCollection(book.id, book.version));
          if (host.mounted) {
            undoNotice(host, '已删除$type', () async {
              await library.request(RestoreDeletedObject(book.id, expected: book.version + 1));
            });
          }
          if (context.mounted) deleted?.call();
        });
      },
    ),
  ];
}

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
        if (mobile && topic) Text(title, style: PrismTypography.section),
        if (!mobile)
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
              mobile
                  ? '还没有记录本'
                  : topic
                  ? '暂无主题'
                  : '暂无集合',
              color: t.ink2,
              lines: null,
            ),
          ),
        for (final (index, o) in items.indexed)
          HoverTile(
            key: ValueKey('hub-${o.id}'),
            touch: true,
            onTap: () => navigate(context, ref, topic ? topicPath(o.id) : collectionPath(o.id)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              spacing: 12,
              children: [
                dot(collectionColor(t, o.color, index), size: 9),
                Expanded(child: label(o.title, lines: null, size: PrismSize.body, medium: true)),
                if (!context.narrow && wall(o.created) != null)
                  label(shortDate(wall(o.created)!), color: t.ink2, size: PrismSize.caption),
                if (o.writable)
                  PrismIconButton(
                    icon: PrismIcons.more,
                    label: '更多',
                    onPressed: () =>
                        showPrismActionSheet(context, actions: _manage(context, ref, o)),
                  ),
              ],
            ),
          ),
      ],
    );
    return WorkspacePane(
      header: PrismPageHeader(
        window: true,
        leading: mobile
            ? null
            : PrismIconButton(
                icon: PrismIcons.arrowLeft,
                label: '返回笔记库',
                onPressed: () => navigate(context, ref, '/notes'),
              ),
        title: mobile ? booksDestination.label : '集合与主题',
        actions: [
          if (mobile) ...[
            PrismIconButton(
              label: '新建记录本',
              icon: PrismIcons.plus,
              onPressed: () => newCollection(context, ref),
            ),
            PrismIconButton(
              label: '更多操作',
              icon: PrismIcons.more,
              onPressed: () => showPrismActionSheet(
                context,
                actions: [
                  PrismActionItem(
                    label: '新建主题',
                    icon: PrismIcons.plus,
                    onTap: () => newCollection(context, ref, topic: true),
                  ),
                  PrismActionItem(
                    label: '扩展管理',
                    icon: PrismIcons.settings,
                    onTap: () => navigate(context, ref, extensionPath()),
                  ),
                ],
              ),
            ),
          ] else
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
                      if (!mobile || data.collections.isNotEmpty || data.topics.isEmpty)
                        section('集合', false, data.collections),
                      if (!mobile || data.topics.isNotEmpty) ...[
                        if (!mobile || data.collections.isNotEmpty)
                          Divider(color: t.line, height: 1),
                        section('个人主题', true, data.topics),
                      ],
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
    final members = data.rows.where((row) => row.type == 'record').toList();
    await showPrismActionSheet(
      context,
      actions: [
        PrismActionItem(
          label: '排序与筛选',
          icon: PrismIcons.sort,
          onTap: () => setState(() => _search = true),
        ),
        if (!data.topic && data.item.writable && !data.view.fallback)
          PrismActionItem(
            label: '新建视图',
            icon: PrismIcons.plus,
            onTap: () => newView(context, ref, data),
          ),
        if (!data.topic && !data.view.fallback)
          PrismActionItem(
            label: '管理字段',
            icon: PrismIcons.list,
            onTap: () => manageFields(context, data),
          ),
        if (data.editable && !data.topic)
          PrismActionItem(
            label: '收录笔记',
            icon: PrismIcons.notes,
            onTap: () => includeNote(context, ref, data),
          ),
        if (data.editable && members.isNotEmpty)
          PrismActionItem(
            label: '管理收录笔记',
            icon: PrismIcons.folder,
            onTap: () async {
              final id = await showPrismModalSheet<String>(context, _Members(data.key));
              if (mounted && id != null) _go(notePath(id));
            },
          ),
        PrismActionItem(label: '查看记录', icon: PrismIcons.history, onTap: () => _history(data)),
        if (data.columns.firstOrNull case final plugin?)
          PrismActionItem(
            label: plugin.label,
            icon: PrismIcons.file,
            onTap: () => _go(extensionPath(plugin.plugin.id)),
          ),
        PrismActionItem(
          label: context.handset ? '全部记录本' : '全部集合与主题',
          icon: PrismIcons.folder,
          onTap: _all,
        ),
        PrismActionItem(
          label: '扩展管理',
          icon: PrismIcons.settings,
          onTap: () => _go(extensionPath()),
        ),
        ..._manage(context, ref, data.item, deleted: _all),
      ],
    );
  }

  Future<void> _history(CollectionData data) async {
    final items = await attempt(
      context,
      () => ref.read(libraryProvider).request(CollectionActivity(data.item.id)),
    );
    if (!mounted || items == null) return;
    final target = await showPrismModalSheet<String>(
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
                  '${wall(e.at) == null ? '' : ' · ${shortDate(wall(e.at)!)}'}',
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
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
    child: Row(
      spacing: 5,
      children: [
        Expanded(
          child: PrismSearchBar(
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

  Widget _header(BuildContext context, CollectionData data, bool compact, bool allowed) {
    final book = data.item;
    final mobile = context.narrow;
    final canAdd = data.editable && data.view.kind != ViewKind.form;
    void add() => ViewFrame(data, data.rows, compare: (_) {}).add(context, ref);
    return PrismPageHeader(
      window: true,
      compact: true,
      leading: PrismIconButton(
        label: '返回${collectionNoun(context)}',
        icon: PrismIcons.arrowLeft,
        onPressed: _all,
      ),
      title: book.title,
      actions: [
        if (allowed)
          AskButton(
            key: ValueKey(data.topic ? 'ask-topic' : 'ask-collection'),
            onPressed: () =>
                _go('${data.topic ? topicPath(book.id) : collectionPath(book.id)}?ask=1'),
          ),
        if (canAdd)
          if (mobile)
            PrismIconButton(
              key: const ValueKey('add-record'),
              icon: PrismIcons.plus,
              label: data.topic ? '收录笔记' : '添加记录',
              onPressed: add,
            )
          else
            PrismButton(
              key: const ValueKey('add-record'),
              label: data.topic ? '收录笔记' : '添加记录',
              leading: PrismIcons.plus,
              onPressed: add,
            ),
        PrismIconButton(
          key: const ValueKey('collection-actions'),
          label: '更多',
          icon: PrismIcons.more,
          onPressed: () => _actions(data),
        ),
      ],
      subBar: data.topic || compact ? null : _ViewTabs(data),
    );
  }

  @override
  Widget build(BuildContext context) {
    final key = (id: widget.id, view: widget.view);
    final state = ref.watch(collectionProvider(key));
    final data = state.valueOrNull;
    if (data == null || data.topic != widget.topic) {
      return WorkspacePane(
        header: PrismPageHeader(
          window: true,
          title: label(context.handset ? booksDestination.label : '集合与主题', medium: true),
          leading: PrismIconButton(
            icon: PrismIcons.arrowLeft,
            label: '返回${collectionNoun(context)}',
            onPressed: _all,
          ),
        ),
        child: NoticeView(
          state.isLoading ? '正在读取…' : '这页暂时无法查看',
          action: PrismButton(label: '扩展管理', onPressed: () => _go(extensionPath())),
        ),
      );
    }
    final allowed = ref.watch(noteAccessProvider(data.item.id)).valueOrNull == true;
    if (GoRouterState.of(context).uri.queryParameters['ask'] == '1') {
      return AskPane(id: data.item.id, topic: data.topic, collection: !data.topic);
    }
    return LayoutBuilder(
      builder: (context, b) {
        final compact = b.maxHeight < 350 || context.ime;
        return WorkspacePane(
          header: _header(context, data, compact, allowed),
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
                child:
                    !data.view.fallback &&
                        !data.filterUnavailable &&
                        (data.topic || data.view.kind == ViewKind.list && data.schema == null) &&
                        data.rows.every((row) => row.type == 'record') &&
                        data.sections.isEmpty
                    ? _MemberList(
                        data,
                        ViewRegistry.query(data, text: _text, sort: _sort, desc: _desc),
                      )
                    : DynamicViewRenderer(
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

class _Members extends ConsumerWidget {
  const _Members(this.binding);
  final ViewKey binding;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(collectionProvider(binding)).valueOrNull;
    if (data == null) return const SizedBox.shrink();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .55,
      child: Column(
        children: [
          const DialogHeading('管理收录笔记'),
          Expanded(
            child: _MemberList(
              data,
              data.rows.where((r) => r.type == 'record').toList(),
              sheet: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// Keep collection previews scoped to the projected fields of the active
/// view. A membership edit changes the parent, never the underlying record.
class _MemberList extends ConsumerWidget {
  const _MemberList(this.data, this.rows, {this.sheet = false});
  final CollectionData data;
  final List<ViewRow> rows;
  final bool sheet;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = data.item;
    final parent = ref.watch(objectProvider(book.id)).valueOrNull;
    final members = parent?.data.list<String>('members').toSet() ?? const <String>{};
    final visible = sheet ? rows.where((r) => members.contains(r.id)).toList() : rows;
    final library = ref.read(libraryProvider);
    if (visible.isEmpty) return const NoticeView('暂无笔记');
    return ListView.separated(
      primary: false,
      padding: EdgeInsets.all(sheet ? 0 : 16),
      itemCount: visible.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final row = visible[index];
        final editable = data.editable && members.contains(row.id);
        void open() {
          if (sheet) {
            Navigator.pop(context, row.id);
          } else {
            navigate(context, ref, notePath(row.id));
          }
        }

        Future<void> menu([Offset? anchor]) => showPrismActionSheet(
          context,
          anchor: anchor,
          actions: [
            PrismActionItem(label: '打开笔记', icon: PrismIcons.notes, onTap: open),
            if (editable)
              PrismActionItem(
                label: data.topic ? '移出主题' : '移出集合',
                icon: PrismIcons.minus,
                onTap: () => attempt(
                  context,
                  () => library.request(RemoveCollectionMember(book.id, book.version, row.id)),
                ),
              ),
          ],
        );
        return GestureDetector(
          onSecondaryTapDown: (event) => menu(event.globalPosition),
          onLongPress: menu,
          child: PrismCard(
            onTap: open,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      Text(
                        row.title,
                        style: PrismTypography.cardTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (row.text.isNotEmpty && row.text != row.title)
                        label(row.text, lines: 2, color: context.prism.ink2),
                      if (wall(row.created) case final day?)
                        label(shortDate(day), size: PrismSize.caption, color: context.prism.ink3),
                    ],
                  ),
                ),
                PrismIconButton(icon: PrismIcons.more, label: '更多笔记操作', onPressed: menu),
              ],
            ),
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
    final views = data.views.isEmpty ? [data.view] : data.views;
    return Row(
      children: [
        Expanded(
          child: Segments(
            scrollable: true,
            items: [for (final v in views) v.title],
            index: views.indexWhere((v) => v.id == data.view.id),
            onSelect: (index) => navigate(
              context,
              ref,
              collectionPath(data.item.id, view: views[index].id.isEmpty ? null : views[index].id),
            ),
          ),
        ),
        if (data.item.writable && !data.view.fallback)
          PrismIconButton(
            key: const ValueKey('new-view'),
            icon: PrismIcons.plus,
            label: '新建视图',
            onPressed: () => newView(context, ref, data),
          ),
      ],
    );
  }
}
