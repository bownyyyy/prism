import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/notes/note_card.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/proposal.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/features/today/work_controls.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class TodayJournalPane extends ConsumerWidget {
  const TodayJournalPane({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uri = GoRouterState.of(context).uri;
    final day = ref.watch(todayProvider);
    final now = ref.read(clockProvider).now;
    final notes = day.valueOrNull?.todayNotes ?? const [];
    final pending = ref.watch(needCountProvider) > 0;
    final trial = ref.watch(trialProvider);
    final t = context.prism;
    final narrow = context.narrow;
    final tight = context.handset && context.ime;
    final bar = PaneBar(
      window: true,
      title: narrow
          ? const Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(fit: BoxFit.scaleDown, child: PrismWordmark(compact: true)),
            )
          : label('${now.month} 月 ${now.day} 日 · 周${weekday(now)}', color: t.ink2, medium: true),
      children: [
        if (narrow && pending) const NeedBanner(pill: true),
        PrismButton(
          label: '写日记',
          leading: PrismIcons.plus,
          style: PrismButtonStyle.ghost,
          onPressed: () => navigate(context, ref, '/notes/write'),
        ),
        PrismButton(
          label: 'AI 助手',
          style: PrismButtonStyle.ghost,
          onPressed: () => navigate(context, ref, '/assistant?tab=chat'),
        ),
        if (narrow)
          PrismIconButton(
            icon: PrismIcons.settings,
            label: '设置',
            onPressed: () => navigate(context, ref, '/settings'),
          )
        else
          PrismIconButton(
            icon: PrismIcons.expand,
            label: uri.focused ? '显示日程' : '专注笔记',
            onPressed: () => context.go(uri.focused ? '/today' : '/today?focus=1'),
          ),
      ],
    );
    return WorkspacePane(
      header: tight ? null : bar,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: LayoutBuilder(
            builder: (context, box) {
              final inset = narrow ? 14.0 : 24.0;
              final top = <Widget>[
                if (!tight && narrow) const SchedulePane(summary: true),
                if (!narrow && pending) const NeedBanner(),
                if (trial != null) Proposal(key: const ValueKey('trial'), slots: trial),
                Row(
                  children: [
                    Expanded(child: Text('今日手记', style: PrismTypography.section)),
                    if (notes.isNotEmpty)
                      label('${notes.length} 篇', size: PrismSize.caption, color: t.ink3),
                  ],
                ),
                if (day.hasError)
                  PrismButton(label: '重新读取', onPressed: ref.read(todayProvider.notifier).refresh)
                else if (day.hasValue && notes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    child: label('今天还没有手记，随时记下想留住的瞬间。', lines: null, color: t.ink3),
                  ),
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SyncList(
                      child: ListView.builder(
                        primary: false,
                        physics: const AlwaysScrollableScrollPhysics(),
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.only(top: narrow ? 8 : 20, bottom: 12),
                        itemCount: top.length + notes.length,
                        itemBuilder: (context, i) {
                          if (i == 0 && !tight && narrow) return top.first;
                          final row = i < top.length ? null : notes[i - top.length];
                          return Padding(
                            padding: EdgeInsets.fromLTRB(inset, 0, inset, 11),
                            child: row == null
                                ? top[i]
                                : NoteCard(row, key: ValueKey('today-note-${row.id}')),
                          );
                        },
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * (tight ? .86 : .55)),
                    child: SingleChildScrollView(
                      primary: false,
                      padding: EdgeInsets.fromLTRB(inset, 4, inset, context.handset ? 6 : 15),
                      child: const MainComposer(),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
