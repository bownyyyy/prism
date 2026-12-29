import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

ObjectTarget noteTarget(NoteRow row) => (id: row.id, type: 'record', expected: row.v);

Future<void> _include(BuildContext context, Library library, SourceRef note) async {
  final catalog = await attempt(context, () => library.request(const LoadCatalog()));
  if (catalog == null || !context.mounted) return;
  final choices = [...catalog.collections, ...catalog.topics].where((item) => item.writable);
  if (choices.isEmpty) {
    notice(context, '暂无可用集合或主题');
    return;
  }
  await showPrismActionSheet(
    context,
    title: '加入集合或主题',
    actions: [
      for (final item in choices)
        PrismActionItem(
          label: item.title,
          icon: item.type == 'topic' ? PrismIcons.notes : PrismIcons.folder,
          trailing: item.type == 'topic' ? '主题' : '集合',
          onTap: () => attempt(context, () async {
            await library.request(AddCollectionMember(SourceRef(item.id, v: item.version), note));
            if (context.mounted) notice(context, '已加入${item.title}');
          }),
        ),
    ],
  );
}

Future<void> _export(BuildContext context, WidgetRef ref, RecordObject note) async {
  final title = note.title.trim();
  final name = title.isEmpty ? '笔记' : String.fromCharCodes(title.runes.take(80));
  final safeTitle = name.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_');
  final markdown = [
    if (title.isNotEmpty) '# $title',
    if (note.data['quote'] case final String quote) '> ${quote.replaceAll('\n', '\n> ')}',
    if (note.data['source'] case final String source) '> $source',
    note.text,
  ].join('\n\n');
  final saved = await attempt(
    context,
    () => ref.read(filesProvider).save('$safeTitle.md', utf8.encode(markdown)),
  );
  if (context.mounted && saved == true) notice(context, '已导出 Markdown');
}

/// Commands use the displayed version even if a background refresh finishes
/// while the sheet is open. Only copying needs to load a full note.
Future<void> showNoteActions(
  BuildContext context,
  WidgetRef ref, {
  required String id,
  required int version,
  required bool pinned,
  required bool widget,
  required bool local,
  bool archived = false,
  RecordObject? reading,
  VoidCallback? history,
  Offset? anchor,
}) async {
  final library = ref.read(libraryProvider);
  final host = Navigator.of(context).context;
  final open = GoRouterState.of(context).uri.path == notePath(id);
  final canAsk =
      reading == null &&
      !local &&
      await attempt(context, () => library.request(AssistantAccess(id))) == true;
  if (!context.mounted) return;
  void update(UpdateRecordMeta edit) => attempt(context, () => library.request(edit));
  void leave() {
    if (open && context.mounted) context.go('/notes');
  }

  await showPrismActionSheet(
    context,
    anchor: anchor,
    actions: [
      if (reading == null) ...[
        PrismActionItem(
          label: '编辑',
          icon: PrismIcons.edit,
          onTap: () => navigate(context, ref, '${notePath(id)}?edit=1'),
        ),
        if (canAsk)
          PrismActionItem(
            label: '问 AI',
            icon: PrismIcons.sparkles,
            onTap: () => navigate(context, ref, '${notePath(id)}?ask=1'),
          ),
      ],
      PrismActionItem(
        label: pinned ? '取消置顶' : '置顶',
        icon: PrismIcons.pin,
        onTap: () => update(UpdateRecordMeta(id, version, pinned: !pinned)),
      ),
      if (!local)
        PrismActionItem(
          label: widget ? '取消桌面显示' : '桌面小组件显示',
          icon: PrismIcons.today,
          onTap: () => update(UpdateRecordMeta(id, version, widget: !widget)),
        ),
      PrismActionItem(
        label: '加入集合或主题',
        icon: PrismIcons.folder,
        onTap: () => _include(context, library, SourceRef(id, v: version)),
      ),
      PrismActionItem(
        label: '复制全文',
        icon: PrismIcons.copy,
        onTap: () async {
          final PrismObject? note =
              reading ?? await attempt<PrismObject?>(context, () => library.request(GetObject(id)));
          if (context.mounted && note != null) {
            await copyText(context, note.text.isEmpty ? note.title : note.text);
          }
        },
      ),
      if (reading != null)
        PrismActionItem(
          label: '导出 Markdown',
          icon: PrismIcons.share,
          onTap: () => _export(context, ref, reading),
        ),
      if (history != null) PrismActionItem(label: '修订历史', icon: PrismIcons.history, onTap: history),
      PrismActionItem(
        label: archived ? '恢复到笔记库' : '归档',
        icon: PrismIcons.archive,
        onTap: () async {
          final updated = await attempt(
            context,
            () => library.request(UpdateRecordMeta(id, version, archived: !archived)),
          );
          if (updated == null || !host.mounted) return;
          undoNotice(host, archived ? '已恢复笔记' : '已归档笔记', () async {
            await library.request(UpdateRecordMeta(id, updated.v, archived: archived));
          });
          if (!archived) leave();
        },
      ),
      PrismActionItem(
        label: '删除',
        destructive: true,
        icon: PrismIcons.trash,
        onTap: () async {
          if (await deleteObjects(context, library, [
            (id: id, type: 'record', expected: version),
          ], '已删除笔记')) {
            leave();
          }
        },
      ),
    ],
  );
}
