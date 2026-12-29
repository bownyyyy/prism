import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

class NoteViewSwitch extends ConsumerWidget {
  const NoteViewSwitch(this.mode, {super.key, this.expand = false});
  final NoteViewMode mode;
  final bool expand;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Segments(
    items: const ['列表', '日历', '时间线'],
    index: mode.index,
    expand: expand,
    fontSize: PrismSize.caption,
    onSelect: (i) {
      if (i != mode.index && ref.read(notesProvider).selecting) {
        ref.read(notesProvider).finishSelection();
      }
      ref.read(noteViewProvider.notifier).state = NoteViewMode.values[i];
      if (GoRouterState.of(context).uri.path != '/notes') navigate(context, ref, '/notes');
    },
  );
}

class NoteFilters extends StatelessWidget {
  const NoteFilters({super.key, required this.filter, required this.onChange});
  final NoteFilter filter;
  final ValueChanged<NoteFilter> onChange;
  static const _names = {
    NoteFilter.all: '全部',
    NoteFilter.pinned: '置顶',
    NoteFilter.personal: '手记',
    NoteFilter.distilled: '对话沉淀',
    NoteFilter.quote: '摘录',
    NoteFilter.photo: '照片',
    NoteFilter.topic: '主题',
    NoteFilter.local: '仅本机',
  };
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      for (final f in _names.keys)
        PrismFilterChip(
          key: ValueKey('filter-${f.name}'),
          label: _names[f]!,
          selected: f == filter,
          onSelected: (_) => onChange(f),
        ),
    ],
  );
}
