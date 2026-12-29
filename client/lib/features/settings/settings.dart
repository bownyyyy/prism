import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/update/update_controller.dart';
import 'package:prism_client/features/settings/appearance.dart';
import 'package:prism_client/features/settings/note_triage.dart';
import 'package:prism_client/features/settings/conflicts.dart';
import 'package:prism_client/features/settings/devices.dart';
import 'package:prism_client/features/settings/update_section.dart';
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
      'triage' => 4,
      'update' => 5,
      _ => 0,
    };
    final compact = context.narrow || context.scale > 1.45;
    final tabs = Segments(
      expand: context.handset,
      fontSize: context.handset ? PrismSize.caption : PrismSize.label,
      items: [
        compact ? '外观' : '外观与主题色',
        compact ? '设备' : '服务器与设备',
        if (context.handset) n == 0 ? '冲突' : '冲突 $n' else n == 0 ? '同步冲突' : '同步冲突 · $n',
        compact ? '语音' : '语音听写',
        compact ? '整理' : '笔记整理',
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
        title: context.handset
            ? tabs
            : Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  reverse: compact && page >= 3,
                  child: tabs,
                ),
              ),
        children: [
          if (ref.watch(updateProvider.select((controller) => controller.supported)))
            Stack(
              children: [
                PrismButton(
                  label: compact ? '更新' : '关于与更新',
                  style: page == 5 ? PrismButtonStyle.secondary : PrismButtonStyle.ghost,
                  selected: page == 5,
                  onPressed: () => context.go('/settings?tab=update'),
                ),
                if (ref.watch(availableUpdateProvider) != null)
                  Positioned(
                    right: 3,
                    top: 4,
                    child: Semantics(
                      label: '有可用更新',
                      child: Container(
                        height: 6,
                        width: 6,
                        decoration: BoxDecoration(
                          color: context.prism.sigOk,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
      child: page == 4
          ? const NoteTriage()
          : SingleChildScrollView(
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
                5 => const UpdateSection(),
                _ => const AppearancePage(),
              },
            ),
    );
  }
}
