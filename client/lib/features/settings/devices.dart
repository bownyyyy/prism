import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/settings/sections.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/native_sync.dart';
import 'package:prism_client/state/session.dart';

class DevicesPage extends ConsumerStatefulWidget {
  const DevicesPage({super.key});
  @override
  ConsumerState<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends ConsumerState<DevicesPage> {
  final _url = TextEditingController(),
      _code = TextEditingController(),
      _name = TextEditingController();
  bool _busy = false, _editing = false, _exporting = false;
  String? _loaded, _problem;
  List<Device>? _devices;
  Invite? _invite;
  Timer? _expiry;
  late final _sync = ref.read(syncEngineProvider);
  @override
  void dispose() {
    _expiry?.cancel();
    _url.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) setState(() => _problem = failureText(e));
    } finally {
      if (mounted) {
        await ref.read(statusProvider.notifier).refresh();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _loadDevices() async {
    final list = await _sync.devices();
    if (mounted) setState(() => _devices = list);
  }

  Future<void> _pair() async {
    final url = _url.text.trim(), code = _code.text.trim(), name = _name.text.trim();
    if (!url.startsWith('https://') || name.isEmpty || code.isEmpty) {
      setState(() => _problem = '请填写 HTTPS 地址、配对码和设备名。');
      return;
    }
    if (!await confirmChoice(context, '连接个人服务器？', '将同步普通笔记和待发消息。仅本机笔记与未发送的草稿不会上传。', '配对并同步') ||
        !mounted) {
      return;
    }
    await _run(() async {
      final id = await _sync.pair(url, code, name);
      if (!mounted) return;
      _loaded = id;
      _code.clear();
      _editing = false;
      await _loadDevices();
    });
  }

  Future<void> _inviteCode() => _run(() async {
    final invite = await _sync.invite();
    if (!mounted) return;
    _expiry?.cancel();
    setState(() => _invite = invite);
    _expiry = Timer(invite.expires.difference(ref.read(clockProvider).utcNow), () {
      if (mounted) setState(() => _invite = null);
    });
  });
  Future<void> _revoke(Device device) async {
    if (!await confirmChoice(context, '撤销设备？', '撤销后，${device.name} 将无法继续访问个人服务器。', '撤销授权') ||
        !mounted) {
      return;
    }
    await _run(() async {
      if (!await _sync.revoke(device.id)) throw StateError('Revoke failed');
      await _loadDevices();
    });
  }

  Future<void> _export() async {
    if (_exporting ||
        !await confirmChoice(
          context,
          '导出明文 JSON？',
          '将包含本机可见的个人资料和已下载的附件，包括仅本机笔记。未下载的附件只保留标记。请妥善保管文件。',
          '选择保存位置',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _exporting = true);
    try {
      final files = ref.read(filesProvider);
      final date = isoDate(ref.read(clockProvider).now);
      final bytes = await ref.read(libraryProvider).request(const ExportPersonalData());
      if (!mounted) return;
      final saved = await files.save('Prism-$date.json', bytes);
      if (saved && mounted) notice(context, '已导出本机副本。');
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(statusProvider).valueOrNull;
    final conflicts = ref.watch(conflictsProvider.select((s) => s.valueOrNull?.length ?? 0));
    final t = context.prism;
    final paired = status?.paired == true;
    final online = status?.online == true;
    final migration = wall(status?.migratedAt);
    if (paired && _loaded != status?.deviceId && !_busy) {
      _loaded = status?.deviceId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_run(_loadDevices));
      });
    }
    return SettingsColumns(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          SettingsBox(
            '个人服务器',
            action: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                dot(online ? t.sigOk : t.ink3),
                label(
                  online
                      ? '已连接'
                      : paired
                      ? '离线'
                      : '未配对',
                  color: online ? t.sigOk : t.ink2,
                  medium: true,
                ),
              ],
            ),
            children: [
              if (paired)
                label(
                  '${status?.serverUrl} · 待同步 ${status?.pending ?? 0} 项',
                  lines: null,
                  size: PrismSize.secondary,
                  color: t.ink2,
                ),
              if (!paired || _editing) ...[
                Field(
                  key: const ValueKey('server-url'),
                  controller: _url,
                  hint: '个人服务器 HTTPS 地址',
                  type: TextInputType.url,
                  active: !_busy,
                ),
                Field(
                  key: const ValueKey('pair-code'),
                  controller: _code,
                  hint: '一次性配对码',
                  active: !_busy,
                  hide: true,
                ),
                Field(
                  key: const ValueKey('device-name'),
                  controller: _name,
                  hint: '设备名称',
                  active: !_busy,
                ),
                label(
                  '配对会同步普通笔记和已发送的消息。草稿与仅本机内容留在这台设备。',
                  size: PrismSize.caption,
                  lines: null,
                  color: t.ink2,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    PrismButton(label: _busy ? '连接中…' : '配对并同步', onPressed: _busy ? null : _pair),
                    if (paired)
                      PrismButton(
                        label: '取消',
                        style: PrismButtonStyle.ghost,
                        onPressed: () => setState(() => _editing = false),
                      ),
                  ],
                ),
              ] else
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    PrismButton(
                      label: _busy ? '同步中…' : '立即同步',
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              await _sync.refresh();
                              await _loadDevices();
                            }),
                    ),
                    if (conflicts > 0)
                      PrismButton(
                        label: '查看 $conflicts 项冲突',
                        style: PrismButtonStyle.secondary,
                        onPressed: () => context.go(settingsPath(2)),
                      ),
                    PrismButton(
                      label: '重新配对',
                      style: PrismButtonStyle.ghost,
                      onPressed: _busy
                          ? null
                          : () {
                              _url.text = status?.serverUrl ?? '';
                              _code.clear();
                              setState(() => _editing = true);
                            },
                    ),
                  ],
                ),
              if (_problem != null) label(_problem!, color: t.sigErr, lines: null),
            ],
          ),
          if (paired)
            SettingsBox(
              '已配对设备',
              action: PrismButton(
                label: '生成配对码',
                leading: PrismIcons.plus,
                style: PrismButtonStyle.secondary,
                onPressed: _busy ? null : _inviteCode,
              ),
              children: [
                if (_devices == null) label(_busy ? '正在读取…' : '请连接服务器后刷新。', color: t.ink2),
                for (final device in _devices ?? const <Device>[])
                  SettingsRow(
                    '${device.name}${device.id == status?.deviceId ? '（当前）' : ''}',
                    action: device.revoked
                        ? label('已撤销', color: t.ink3)
                        : device.id == status?.deviceId
                        ? label(online ? '在线' : '离线', color: online ? t.sigOk : t.ink2)
                        : PrismButton(
                            label: '撤销',
                            style: PrismButtonStyle.secondary,
                            onPressed: _busy ? null : () => _revoke(device),
                          ),
                  ),
                if (_invite case final Invite invite)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: context.surface(fill: t.subtle, stroke: t.line2),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 3,
                          children: [
                            label(
                              '一次性配对码 · 10 分钟有效',
                              size: PrismSize.badge,
                              color: t.ink2,
                              lines: null,
                            ),
                            SelectableText(
                              invite.code,
                              style: PrismTypography.metric(
                                PrismSize.cardTitle.sp,
                                weight: FontWeight.w600,
                              ).copyWith(letterSpacing: 2.1),
                            ),
                            label(
                              '${PrismClock.hhmm(invite.expires.toLocal())} 到期',
                              size: PrismSize.caption,
                              color: t.ink3,
                            ),
                          ],
                        ),
                        PrismButton(
                          label: '复制',
                          onPressed: () => Clipboard.setData(ClipboardData(text: invite.code)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
      SettingsBox(
        '设备与数据管理',
        children: [
          SettingsRow(
            '导出本机副本',
            subtitle: '明文 JSON，不含设备凭据与未发草稿',
            action: PrismButton(
              label: _exporting ? '准备中…' : '导出',
              style: PrismButtonStyle.secondary,
              onPressed: _exporting ? null : _export,
            ),
          ),
          SettingsRow(
            '旧加密库迁移',
            subtitle: migration == null ? '未检测到旧版加密库' : '已从旧版加密库无损迁移 · ${longDate(migration)}',
            action: label(
              migration == null ? '未迁移' : '已迁移',
              color: migration == null ? t.ink2 : t.sigOk,
            ),
          ),
          if (migration != null)
            for (final appointment
                in ref.watch(standaloneAlarmsProvider).valueOrNull ?? const <ImportedAppointment>[])
              _ImportedAlarmRow(appointment),
          SettingsRow(
            '字体缩放',
            subtitle: '可在外观中调整字体大小',
            action: label('${(context.scale * 100).round()}%', color: t.ink2),
          ),
        ],
      ),
    );
  }
}

class _ImportedAlarmRow extends ConsumerWidget {
  const _ImportedAlarmRow(this.appointment);
  final ImportedAppointment appointment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = ref
        .watch(clockProvider)
        .localize(DateTime.fromMillisecondsSinceEpoch(appointment.at));
    return SettingsRow(
      '旧版的本机提醒',
      subtitle: '${longDate(at)} · ${PrismClock.hhmm(at)}',
      action: PrismButton(
        label: '取消提醒',
        style: PrismButtonStyle.secondary,
        onPressed: () => unawaited(
          attempt(context, () async {
            final controller = ref.read(reminderStateProvider.notifier);
            await ref.read(libraryProvider).request(CancelStandaloneAlarm(appointment));
            await controller.refresh();
          }),
        ),
      ),
    );
  }
}
