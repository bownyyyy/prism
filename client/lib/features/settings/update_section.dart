import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/update/update_controller.dart';
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/data/update/update_service.dart';
import 'package:prism_client/data/update/update_state.dart';
import 'package:prism_client/features/settings/sections.dart';
import 'package:prism_client/shell/ui.dart';

String _mb(num bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

class UpdateSection extends ConsumerWidget {
  const UpdateSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(updateProvider);
    final t = context.prism;
    final last = updates.prefs.lastCheckedAt?.toLocal();
    final caps = updates.capabilities;
    final release = updates.availableUpdate;
    final asset = updates.asset;
    final enabled = caps != null && !updates.busy;
    final rollback = caps?.rollbackBuild;

    return SettingsColumns(
      Column(
        spacing: 14,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsBox(
            '关于与更新',
            action: const PrismStatusPill(status: PrismStatus.neutral, label: BuildVersion.channel),
            children: [
              Text(
                'v${BuildVersion.version} · Build ${BuildVersion.build}',
                style: PrismTypography.metric(PrismSize.section.sp, color: t.ink1),
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  label(
                    last == null
                        ? '尚未检查更新'
                        : '上次检查 ${shortDate(last)} ${two(last.hour)}:${two(last.minute)}',
                    color: t.ink2,
                    lines: null,
                  ),
                  PrismButton(
                    label: updates.phase == UpdatePhase.checking ? '正在检查…' : '检查更新',
                    style: PrismButtonStyle.secondary,
                    onPressed: enabled ? () => unawaited(updates.check()) : null,
                  ),
                ],
              ),
              if (updates.message case final String message)
                Semantics(liveRegion: true, child: label(message, color: t.ink2, lines: null)),
              if (release != null && asset != null) ...[
                Divider(height: 1, color: t.line),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    label(
                      '发现新版本 v${release.version}',
                      strong: true,
                      size: PrismSize.body,
                      lines: null,
                    ),
                    PrismStatusPill(
                      status: PrismStatus.neutral,
                      label: '${asset is WindowsDeltaAsset ? '增量包' : '完整包'} ${_mb(asset.size)}',
                    ),
                  ],
                ),
                if (release.notes.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 185),
                    child: SingleChildScrollView(
                      key: ValueKey(release.build),
                      primary: false,
                      child: label(release.notes, lines: null, color: t.ink2, height: 1.6),
                    ),
                  ),
                if (updates.fallback && updates.message == null && !updates.verified)
                  label('上次增量更新未完成，本次将使用完整安装包。', color: t.ink2, lines: null),
                if (updates.progress case final DownloadProgress progress) ...[
                  _DownloadMeter(progress),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PrismButton(
                      label: '取消下载',
                      style: PrismButtonStyle.secondary,
                      onPressed: updates.cancel,
                    ),
                  ),
                ] else if (updates.verified)
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const PrismStatusPill(status: PrismStatus.verified, label: 'SHA-256 已验证'),
                      if (updates.phase == UpdatePhase.permission)
                        PrismButton(label: '打开安装权限设置', onPressed: updates.openPermission)
                      else
                        PrismButton(
                          label: updates.android ? '安装更新' : '立即更新并重启',
                          onPressed: enabled ? updates.install : null,
                        ),
                    ],
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      PrismButton(
                        label: updates.fallback ? '下载完整安装包' : '下载更新',
                        onPressed: enabled ? updates.download : null,
                      ),
                      PrismButton(
                        label: '忽略此版本',
                        style: PrismButtonStyle.ghost,
                        onPressed: enabled ? updates.dismiss : null,
                      ),
                    ],
                  ),
              ],
            ],
          ),
          if (caps?.lastRollbackEvent != null || rollback != null)
            SettingsBox(
              '版本回退',
              children: [
                if (caps?.lastRollbackEvent != null)
                  label('上次更新未能正常启动，已自动回退到上一版本。本机资料已保留。', color: t.ink2, lines: null),
                if (rollback != null)
                  SettingsRow(
                    'Build $rollback',
                    subtitle: '仅恢复应用文件，保留本机资料。',
                    action: PrismButton(
                      label: '回退到上一版本',
                      style: PrismButtonStyle.secondary,
                      onPressed: !enabled
                          ? null
                          : () async {
                              final confirmed = await confirmChoice(
                                context,
                                '确认回退到上一版本？',
                                '将保存草稿并重启 Prism，恢复到 Build $rollback。本机资料将保留。',
                                '确认回退',
                              );
                              if (confirmed && context.mounted) await updates.rollback();
                            },
                    ),
                  ),
              ],
            ),
        ],
      ),
      SettingsBox(
        '更新设置',
        children: [
          SettingsRow(
            '自动检查更新',
            subtitle: '联网时每 24 小时静默检查一次，不会自动下载。',
            action: PrismSwitch(
              label: '自动检查更新',
              value: updates.prefs.autoCheck,
              onChanged: enabled ? updates.setAutoCheck : null,
            ),
          ),
          _MirrorSettings(
            key: ValueKey(updates.prefs.mirrorUrl),
            updates: updates,
            enabled: enabled,
          ),
        ],
      ),
    );
  }
}

class _DownloadMeter extends StatelessWidget {
  const _DownloadMeter(this.progress);
  final DownloadProgress progress;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final percent = '${(progress.fraction * 100).floor()}%';
    // Direct byte counts avoid an indeterminate animation even with motion enabled.
    return Semantics(
      label: '下载进度',
      value: percent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: ColoredBox(
              color: t.subtle,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: progress.fraction,
                  child: Container(height: 4, color: t.sigOk),
                ),
              ),
            ),
          ),
          label(
            '$percent · ${_mb(progress.receivedBytes)} / ${_mb(progress.totalBytes)} · ${_mb(progress.bytesPerSecond)}/s',
            lines: null,
            color: t.ink2,
          ),
        ],
      ),
    );
  }
}

class _MirrorSettings extends StatefulWidget {
  const _MirrorSettings({super.key, required this.updates, required this.enabled});
  final UpdateController updates;
  final bool enabled;
  @override
  State<_MirrorSettings> createState() => _MirrorSettingsState();
}

class _MirrorSettingsState extends State<_MirrorSettings> {
  late final _text = TextEditingController(text: widget.updates.prefs.mirrorUrl);
  bool _invalid = false;

  Future<void> _save() async {
    try {
      await widget.updates.setMirror(_text.text);
      if (mounted) setState(() => _invalid = false);
    } on FormatException {
      if (mounted) setState(() => _invalid = true);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    spacing: 8,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      label('HTTPS 镜像前缀（可选）', strong: true, lines: null),
      label('默认从 GitHub 获取。镜像可提供更新清单和安装包，请仅填写信任的地址。', color: context.prism.ink2, lines: null),
      Field(
        controller: _text,
        type: TextInputType.url,
        active: widget.enabled,
        hint: 'https://',
        onSubmitted: (_) => unawaited(_save()),
      ),
      if (_invalid) label('请输入有效的 HTTPS 镜像地址。', color: context.prism.sigErr, lines: null),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          PrismButton(
            label: '保存镜像',
            style: PrismButtonStyle.secondary,
            onPressed: widget.enabled ? _save : null,
          ),
          PrismButton(
            label: '重置',
            style: PrismButtonStyle.ghost,
            onPressed: !widget.enabled
                ? null
                : () {
                    _text.clear();
                    unawaited(_save());
                  },
          ),
        ],
      ),
    ],
  );
}
