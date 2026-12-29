import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/features/settings/appearance.dart';
import 'package:prism_client/features/settings/conflicts.dart';
import 'package:prism_client/features/settings/devices.dart';
import 'package:prism_client/features/settings/voice_settings.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(conflictsProvider.select((s) => s.valueOrNull?.length ?? 0));
    final page = switch (GoRouterState.of(context).uri.queryParameters['tab']) {
      'devices' => 1,
      'conflicts' => 2,
      'voice' => 3,
      _ => 0,
    };
    final compact = context.narrow || context.scale > 1.45;
    final tabs = Segments(
      items: [
        compact ? '外观' : '外观与主题色',
        compact ? '设备' : '服务器与设备',
        n == 0 ? '同步冲突' : '同步冲突 · $n',
        compact ? '语音' : '语音听写',
      ],
      index: page,
      onSelect: (i) => context.go(settingsPath(i)),
    );
    return WorkspacePane(
      header: PaneBar(
        height: context.handset ? 53 : 44,
        window: true,
        padding: EdgeInsets.fromLTRB(compact ? 6 : 18, 3, compact ? 6 : 14, 3),
        leading: context.handset
            ? PrismIconButton(
                icon: PrismIcons.arrowLeft,
                label: '返回',
                onPressed: () => context.go(ref.read(returnPathProvider)),
              )
            : null,
        title: Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            primary: false,
            scrollDirection: Axis.horizontal,
            reverse: compact && page == 3,
            child: tabs,
          ),
        ),
      ),
      child: SingleChildScrollView(
        key: PageStorageKey('settings-$page'),
        primary: false,
        padding: EdgeInsets.symmetric(
          vertical: context.handset ? 14 : 20,
          horizontal: context.narrow ? 14 : 24,
        ),
        child: switch (page) {
          1 => const DevicesPage(),
          2 => const ConflictsPage(),
          3 => const VoiceSettings(),
          _ => const AppearancePage(),
        },
      ),
    );
  }
}
