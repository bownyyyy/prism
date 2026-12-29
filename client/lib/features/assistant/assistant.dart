import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/ledger.dart';
import 'package:prism_client/features/assistant/permissions.dart';
import 'package:prism_client/features/assistant/soul.dart';
import 'package:prism_client/features/assistant/tasks.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

const assistantTabs = {'tasks': '任务', 'soul': '身份与记忆', 'perms': '权限与工具', 'ledger': '活动记录'};

class AssistantScreen extends ConsumerWidget {
  const AssistantScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = GoRouterState.of(context).uri.queryParameters;
    final tab = query['tab'] ?? 'tasks';
    final mobile = context.handset;
    final t = context.prism;
    final keys = assistantTabs.keys.toList();
    final tabs = assistantTabs.values.toList();
    final count = ref.watch(needCountProvider);
    void select(int i) =>
        navigate(context, ref, i == 0 ? '/assistant' : '/assistant?tab=${keys[i]}');
    final wide = context.screenWidth >= 900 && context.scale <= 1.3;
    final header = mobile
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              PaneBar(
                divider: false,
                title: Text(
                  'AI 助手',
                  style: PrismTypography.serif(PrismSize.heading.sp, height: 1.2),
                ),
                children: [
                  if (tab == 'tasks' && query['work'] == null)
                    PrismIconButton(
                      icon: PrismIcons.search,
                      label: '搜索任务',
                      onPressed: () => ref.read(mobileTaskSearch.notifier).state++,
                    ),
                  PrismButton(
                    label: '设置 ›',
                    style: PrismButtonStyle.ghost,
                    onPressed: () => navigate(context, ref, '/settings'),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (i, k) in keys.indexed)
                      HoverTile(
                        key: ValueKey('tab-$k'),
                        touch: true,
                        onTap: () => select(i),
                        active: k == tab,
                        fill: k == tab ? t.primary : t.subtle,
                        radius: 999,
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 9),
                        child: label(
                          i == 0 && count > 0 ? '任务 $count' : tabs[i],
                          medium: true,
                          size: PrismSize.caption,
                          color: k == tab ? t.onPrimary : t.ink2,
                          lines: null,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          )
        : PaneBar(
            window: true,
            height: 44,
            padding: const EdgeInsets.only(left: 18, right: 9),
            title: SingleChildScrollView(
              primary: false,
              scrollDirection: Axis.horizontal,
              child: Segments(items: tabs, index: keys.indexOf(tab).clamp(0, 3), onSelect: select),
            ),
            children: [if (wide) const _RuntimeStatus()],
          );
    return WorkspacePane(
      header: header,
      child: switch (tab) {
        'soul' => const SoulScreen(),
        'perms' => const PermissionScreen(),
        'ledger' => LedgerScreen(workId: query['scope']),
        _ => TasksScreen(workId: query['work'], focusReply: query['reply'] == '1'),
      },
    );
  }
}

class _RuntimeStatus extends ConsumerWidget {
  const _RuntimeStatus();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(statusProvider).valueOrNull;
    final model = ref.watch(lastModelProvider).valueOrNull?.usage?.model;
    final ready = state != null && state.online && state.bot;
    final t = context.prism;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        dot(ready ? t.sigOk : t.ink3),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: label(
            ready
                ? 'Codex 在线${model == null ? '' : ' · $model'}'
                : state?.paired == true
                ? 'Codex 未连接'
                : '本机保存 · 未配对',
            color: t.ink2,
            size: PrismSize.caption,
          ),
        ),
      ],
    );
  }
}
