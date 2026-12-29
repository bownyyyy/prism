import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/features/notes/markdown_preview.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

/// Knowledge and authored documents share the reading paper. Saving a
/// document must update its real type, never create a second record.
class LinkedPaper extends ConsumerStatefulWidget {
  const LinkedPaper(this.item, {super.key, required this.editing, required this.back});
  final PrismObject item;
  final Widget? back;
  final bool editing;
  @override
  ConsumerState<LinkedPaper> createState() => _LinkedPaperState();
}

class _LinkedPaperState extends ConsumerState<LinkedPaper> {
  late final _base = widget.item;
  late final _title = TextEditingController(text: _base.title);
  late final _text = PrismMarkdownEditingController(text: _base.text);
  bool _preview = false;
  final _bodyFocus = FocusNode();
  bool _busy = false;
  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy ||
        _base.v != widget.item.v ||
        [
          _title,
          _text,
        ].any((c) => c.value.isComposingRangeValid && !c.value.composing.isCollapsed)) {
      return;
    }
    setState(() => _busy = true);
    final value = await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(
            Edit(
              _base.type,
              {'title': _title.text.trim(), 'text': _text.text},
              id: _base.id,
              expected: _base.v,
            ),
          ),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (value != null) context.go(notePath(value.id));
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.item, t = context.prism;
    final canEdit =
        !const {'message', 'entry', 'attachment'}.contains(o.type) &&
        !(o is ArtifactObject && o.isNoteProposal);
    final editing = widget.editing && canEdit;
    final stale = _base.v != o.v;
    return WorkspacePane(
      header: PaneBar(
        window: true,
        leading: widget.back,
        title: label('${objectLabel(o.type)} · v${o.v}', color: t.ink2),
        children: [
          if (editing) ...[
            MarkdownModeSwitch(
              index: _preview ? 1 : 0,
              onSelect: (i) => setState(() => _preview = i == 1),
            ),
            PrismButton(label: '保存修改', onPressed: _busy || stale ? null : _save),
          ] else ...[
            if (canEdit)
              PrismButton(
                label: '编辑',
                style: PrismButtonStyle.secondary,
                onPressed: () => context.go('${notePath(o.id)}?edit=1'),
              ),
            if (const {
              'wiki',
              'question',
              'answer',
              'topic',
              'experience',
              'method',
              'claim',
              'understanding',
            }.contains(o.type))
              PrismIconButton(
                icon: PrismIcons.graph,
                label: '查看关联',
                onPressed: () => context.go(graphPath(o.id)),
              ),
          ],
        ],
      ),
      child: EditorTarget(
        focus: _bodyFocus,
        enabled: editing && !_preview && !_busy,
        child: SingleChildScrollView(
          physics: editing && context.handset ? const AlwaysScrollableScrollPhysics() : null,
          key: const ValueKey('paper-scroll'),
          keyboardDismissBehavior: context.handset
              ? ScrollViewKeyboardDismissBehavior.onDrag
              : null,
          primary: false,
          padding: EdgeInsets.symmetric(horizontal: context.narrow ? 19 : 32, vertical: 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: PrismTypography.readingWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 15,
                children: [
                  if (wall(o.updated) case final DateTime updated)
                    label(longDate(updated), color: t.ink3),
                  if (editing) ...[
                    if (_preview)
                      MarkdownPreview(title: _title.text, body: _text.text)
                    else ...[
                      Field(
                        controller: _title,
                        hint: '标题',
                        style: PrismTypography.title,
                        action: TextInputAction.next,
                        onSubmitted: (_) => focusEditor(_bodyFocus),
                        active: !_busy,
                      ),
                      Field(
                        key: const ValueKey('edit-body'),
                        focus: _bodyFocus,
                        active: !_busy,
                        controller: _text,
                        hint: '正文',
                        minLines: 5,
                        lines: 30,
                        style: PrismTypography.reading,
                      ),
                    ],
                    if (stale) label('资料已更新，请复制手改内容后重新打开。', lines: null, color: t.sigNeed),
                    Align(
                      alignment: Alignment.centerRight,
                      child: PrismButton(
                        label: '取消',
                        style: PrismButtonStyle.ghost,
                        onPressed: () => context.go(notePath(o.id)),
                      ),
                    ),
                  ] else ...[
                    if (o.title.isNotEmpty || o.text.isEmpty)
                      Text(objectTitle(o), style: PrismTypography.title),
                    if (o.text.isNotEmpty && o.text != o.title)
                      PrismMarkdown(text: o.text, mode: PrismMarkdownMode.reading),
                    if (o is ArtifactObject && o.kind == 'plan') ...[
                      for (final slot in o.slots)
                        label(slot.title, lines: null, size: PrismSize.body),
                      PrismButton(label: '在今日查看安排', onPressed: () => context.go('/today')),
                    ],
                    if (o.data['exception'] case final String text when text.isNotEmpty)
                      label('反例 · $text', color: t.ink2, lines: null),
                    for (final r in o.evidence.toSet()) _Source(r),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Source extends ConsumerWidget {
  const _Source(this.source);
  final SourceRef source;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(projectedObjectProvider(source.id)).valueOrNull;
    if (item == null || !source.matches(item)) return label('来源已更新或不可用', color: context.prism.ink2);
    final path = itemPath(item);
    return HoverTile(
      onTap: path == null ? null : () => context.go(path),
      padding: const EdgeInsets.all(12),
      fill: context.prism.subtle,
      child: label(
        '来源 · ${objectTitle(item)} · v${item.v}',
        lines: null,
        color: context.prism.ink2,
      ),
    );
  }
}
