import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/assistant/chat.dart';
import 'package:prism_client/features/assistant/ledger.dart';
import 'package:prism_client/features/assistant/permissions.dart';
import 'package:prism_client/features/assistant/soul.dart';
import 'package:prism_client/features/assistant/tasks.dart';
import 'package:prism_client/shell/command_palette.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

const assistantTabs = {'chat': '对话', 'tasks': '任务', 'soul': '记忆', 'perms': '权限', 'ledger': '记录'};

class AssistantScreen extends ConsumerWidget {
  const AssistantScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = GoRouterState.of(context);
    final query = state.uri.queryParameters;
    final tab = query['work'] != null ? 'tasks' : query['tab'] ?? 'chat';
    final mobile = context.handset;
    final keys = assistantTabs.keys.toList();
    final count = ref.watch(needCountProvider);
    final tabs = [
      for (final key in keys) key == 'tasks' && count > 0 ? '任务 $count' : assistantTabs[key]!,
    ];
    void select(int i) =>
        navigate(context, ref, i == 0 ? '/assistant' : '/assistant?tab=${keys[i]}');
    final segments = Segments(
      items: tabs,
      index: keys.indexOf(tab).clamp(0, keys.length - 1),
      onSelect: select,
      scrollable: true,
      fontSize: mobile ? PrismSize.caption : PrismSize.label,
    );
    final searchTasks = tab == 'tasks' && query['work'] == null;
    final header = PrismPageHeader(
      window: !mobile,
      title: mobile ? '助手' : Align(alignment: Alignment.centerLeft, child: segments),
      subBar: mobile ? segments : null,
      actions: mobile
          ? [
              PrismIconButton(
                icon: PrismIcons.search,
                label: searchTasks ? '搜索任务' : '搜索',
                onPressed: () {
                  if (searchTasks) {
                    ref.read(mobileTaskSearch.notifier).state++;
                  } else {
                    unawaited(openPalette(context));
                  }
                },
              ),
              PrismIconButton(
                icon: PrismIcons.settings,
                label: '设置',
                onPressed: () => navigate(context, ref, '/settings'),
              ),
            ]
          : const [_RuntimeStatus()],
    );
    return WorkspacePane(
      header: header,
      child: switch (tab) {
        'soul' => const SoulScreen(),
        'perms' => const PermissionScreen(),
        'ledger' => LedgerScreen(workId: query['scope']),
        'tasks' => TasksScreen(workId: query['work'], focusReply: query['reply'] == '1'),
        _ => ChatWorkspace(
          // A second widget tap can reopen the keyboard on the very same URL.
          key: ValueKey(state.extra),
          conversationId: query['chat'],
          messageId: query['message'],
          autofocus: query['focus'] == '1',
        ),
      },
    );
  }
}

class _RuntimeStatus extends ConsumerWidget {
  const _RuntimeStatus();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(statusProvider).valueOrNull;
    final ready = state != null && state.online && state.bot;
    final t = context.prism;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        dot(ready ? t.sigOk : t.ink3),
        label(ready ? '在线' : '未连接', color: t.ink2, size: PrismSize.caption),
      ],
    );
  }
}
