import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/features/collections/controller.dart';
import 'package:prism_client/features/collections/controls.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

final _inspection = StateNotifierProvider.autoDispose
    .family<ProjectionReader<ExtensionDetails>, AsyncValue<ExtensionDetails>, (String, int)>(
      (ref, key) => ProjectionReader(
        ref.watch(libraryProvider),
        () => InspectExtension(SourceRef(key.$1, v: key.$2)),
        {...collectionTypes, 'outbox'},
      ),
    );

const extensionTypes = {
  'schema': '字段定义',
  'collection': '集合',
  'view': '视图',
  'plugin': '计算插件',
  'skill': '技能',
  'tool': '工具',
  'automation': '自动化',
};

String _status(String state) => switch (state) {
  'active' => '已启用',
  'disabled' => '已停用',
  'archived' => '已归档',
  'quarantined' => '已隔离',
  'draft' => '草稿',
  'sleeping' => '休眠中',
  _ => '暂不可用',
};

class ExtensionsScreen extends ConsumerStatefulWidget {
  const ExtensionsScreen({super.key, this.id});
  final String? id;
  @override
  ConsumerState<ExtensionsScreen> createState() => _ExtensionsScreenState();
}

class _ExtensionsScreenState extends ConsumerState<ExtensionsScreen> {
  String? type;
  String query = '';
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(extensionsProvider);
    final catalog = state.valueOrNull ?? [];
    final results = catalog
        .where(
          (o) =>
              (type == null || type == o.type) &&
              o.title.toLowerCase().contains(query.trim().toLowerCase()),
        )
        .toList();
    final focusType = catalog.where((item) => item.id == widget.id).firstOrNull?.type;
    final ordered = [
      for (final kind in {?focusType, ...extensionTypes.keys})
        ...results.where((o) => o.type == kind),
    ];
    final t = context.prism;
    return LayoutBuilder(
      builder: (context, b) {
        final split = b.maxWidth >= 820 && context.scale < 1.5;
        final selected = widget.id == null && split
            ? ordered.firstOrNull
            : catalog.where((o) => o.id == widget.id).firstOrNull;
        final detail = !split && widget.id != null;
        final list = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                spacing: 6,
                children: [
                  Expanded(
                    child: PrismSearchBar(
                      hint: '查找扩展…',
                      onChanged: (q) => setState(() => query = q),
                    ),
                  ),
                  PrismButton(
                    label: extensionTypes[type] ?? '全部',
                    style: PrismButtonStyle.secondary,
                    trailing: PrismIcons.chevronDown,
                    onPressed: () async {
                      final kind = await chooseValue(context, '按类型查看', {
                        '': '全部',
                        ...extensionTypes,
                      }, selected: type ?? '');
                      if (mounted && kind != null) {
                        setState(() => type = kind.isEmpty ? null : kind);
                        if (context.mounted) context.go(extensionPath());
                      }
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: ordered.isEmpty
                  ? NoticeView(state.isLoading ? '正在读取…' : '没有匹配的扩展')
                  : ListView.builder(
                      primary: false,
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      itemCount: ordered.length,
                      itemBuilder: (c, i) {
                        final item = ordered[i];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (i == 0 || ordered[i - 1].type != item.type)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(11, 13, 6, 5),
                                child: label(
                                  extensionTypes[item.type] ?? objectLabel(item.type),
                                  strong: true,
                                  size: PrismSize.caption,
                                  color: t.ink2,
                                ),
                              ),
                            HoverTile(
                              key: ValueKey('extension-${item.id}'),
                              active: selected?.id == item.id,
                              touch: true,
                              onTap: () => navigate(context, ref, extensionPath(item.id)),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                              child: Row(
                                spacing: 9,
                                children: [
                                  dot(item.status == 'active' ? t.ink2 : t.line2, size: 6),
                                  Expanded(
                                    child: label(
                                      item.title,
                                      lines: 2,
                                      size: PrismSize.secondary,
                                      medium: true,
                                    ),
                                  ),
                                  if (item.status != 'active')
                                    label(
                                      _status(item.status),
                                      size: PrismSize.badge,
                                      color: t.ink2,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        );
        final inspector = selected == null
            ? const NoticeView('选择一项扩展查看详情')
            : _ExtensionInspector(selected, key: ValueKey((selected.id, selected.version)));
        return WorkspacePane(
          header: PrismPageHeader(
            window: true,
            leading: PrismIconButton(
              icon: PrismIcons.arrowLeft,
              label: detail ? '返回扩展列表' : '返回集合',
              onPressed: () => navigate(context, ref, detail ? extensionPath() : '/collections'),
            ),
            title: '扩展管理',
            actions: [
              if (!detail) label('${ordered.length} 项', size: PrismSize.label, color: t.ink2),
              if (!detail) const SizedBox(width: 10),
            ],
          ),
          child: split
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 292, child: list),
                    VerticalDivider(width: 1, thickness: context.hairline, color: t.line),
                    Expanded(child: inspector),
                  ],
                )
              : detail
              ? inspector
              : list,
        );
      },
    );
  }
}

class _ExtensionInspector extends ConsumerStatefulWidget {
  const _ExtensionInspector(this.item, {super.key});
  final CatalogItem item;
  @override
  ConsumerState<_ExtensionInspector> createState() => _ExtensionInspectorState();
}

class _ExtensionInspectorState extends ConsumerState<_ExtensionInspector> {
  bool busy = false;
  String? error;
  List<ExtensionRevision>? history;
  SourceRef get current => SourceRef(widget.item.id, v: widget.item.version);
  Future<void> _history() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final versions = await ref.read(libraryProvider).request(ExtensionHistory(current));
      if (mounted) setState(() => history = versions);
    } catch (e) {
      if (mounted) setState(() => error = '暂时无法取得旧版，连接个人服务器后再试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _change({int? version, bool? enabled}) async {
    if (busy) return;
    final base = current;
    final name = widget.item.title;
    if (version != null &&
        !await confirmChoice(context, '回到此版本？', '「$name」将按旧版设置保存为新的修订。已经写下的记录保持原样。', '确认回退')) {
      return;
    }
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(commandProvider)
          .change(
            version == null
                ? ChangeExtension.toggle(base, enabled!)
                : ChangeExtension.rollback(base, version),
          );
    } catch (e) {
      if (mounted) setState(() => error = failureText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final t = context.prism;
    final state = ref.watch(_inspection((item.id, item.version)));
    final result = state.valueOrNull;
    if (result == null) return NoticeView(state.isLoading ? '正在读取…' : '扩展暂时不可用');
    final enabled = item.status == 'active';
    final code = const {'plugin', 'tool'}.contains(item.type);
    final skill = item.type == 'skill';
    final locked =
        busy ||
        !item.writable ||
        result.blocked ||
        item.status == 'quarantined' ||
        (skill && !result.restorable);
    final path = switch (item.type) {
      'collection' => collectionPath(item.id),
      'view' when item.parent != null => collectionPath(item.parent!, view: item.id),
      'automation' => '/assistant?tab=soul',
      _ => null,
    };
    return ListView(
      primary: false,
      padding: EdgeInsets.all(context.handset ? 16 : 25),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            Text(item.title, style: PrismTypography.heading),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 9,
              children: [
                label(_status(item.status), medium: true, color: t.ink2),
                PrismSwitch(
                  value: enabled,
                  label: '启用${item.title}',
                  key: const ValueKey('extension-toggle'),
                  onChanged: locked ? null : (v) => unawaited(_change(enabled: v)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 7),
        label(
          '${extensionTypes[item.type]} · ${item.author == 'bot' ? 'AI 助手' : '本人'}',
          color: t.ink2,
          lines: null,
        ),
        const SizedBox(height: 16),
        if (code) ...[
          InlineNotice(
            '纯函数沙箱，无联网与系统权限',
            action: result.verified
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      PrismIcon(PrismIcons.check, color: t.sigOk, size: 14),
                      label('已验证', strong: true, color: t.sigOk),
                    ],
                  )
                : null,
          ),
          const SizedBox(height: 10),
        ],
        if (result.blocked)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: label('其他扩展正在使用它。请先停用相关扩展。', color: t.ink2, lines: null),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: label(error!, color: t.sigNeed, lines: null),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (path != null && enabled)
              PrismButton(
                label: '打开${objectLabel(item.type)}',
                style: PrismButtonStyle.secondary,
                onPressed: () => context.go(path),
              ),
            if (skill)
              PrismButton(
                label: '管理我的技能',
                style: PrismButtonStyle.secondary,
                onPressed: () => navigate(context, ref, settingsPath(6)),
              ),
            if (!skill && item.version > 1)
              PrismButton(
                key: const ValueKey('extension-history'),
                label: history == null ? '查看旧版' : '收起旧版',
                leading: PrismIcons.history,
                style: PrismButtonStyle.secondary,
                onPressed: busy
                    ? null
                    : history == null
                    ? _history
                    : () => setState(() => history = null),
              ),
          ],
        ),
        if (history != null) ...[
          const SizedBox(height: 12),
          if (history!.isEmpty) label('暂无可恢复的旧版。', color: t.ink2, lines: null),
          for (final version in history!)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(border: Border(bottom: context.edge)),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 6,
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  label(
                    [
                      '第 ${version.v} 版',
                      _status(version.status),
                      if (wall(version.updated) != null) shortDate(wall(version.updated)!),
                    ].join(' · '),
                    color: t.ink2,
                    lines: null,
                  ),
                  if (item.writable)
                    PrismButton(
                      key: ValueKey('restore-${version.v}'),
                      label: '回到这一版',
                      style: PrismButtonStyle.ghost,
                      onPressed: busy || !result.restorable
                          ? null
                          : () => _change(version: version.v),
                    ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 22),
        label(code ? '声明与源码 · 只读' : '扩展声明 · 只读', strong: true, color: t.ink2),
        const SizedBox(height: 9),
        Container(
          padding: const EdgeInsets.all(15),
          decoration: context.surface(fill: t.subtle, radius: 11),
          child: SelectableText(
            result.source,
            style: PrismTypography.ui(PrismSize.secondary.sp, height: 1.7, color: t.ink1),
          ),
        ),
      ],
    );
  }
}
