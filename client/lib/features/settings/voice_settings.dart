import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/settings/sections.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';
import 'package:prism_client/state/voice.dart';

class VoiceSettings extends ConsumerStatefulWidget {
  const VoiceSettings({super.key});
  @override
  ConsumerState<VoiceSettings> createState() => _VoiceSettingsState();
}

class _VoiceSettingsState extends ConsumerState<VoiceSettings> {
  static const _names = ['APPID', 'APIKey', 'APISecret'];
  final _fields = List.generate(3, (_) => TextEditingController());
  VoiceConfigStatus? _status;
  bool _open = false, _busy = false;
  String? _message, _network;
  int _version = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _refresh() async {
    final version = ++_version;
    final library = ref.read(libraryProvider);
    VoiceConfigStatus? status;
    String? network;
    try {
      try {
        status = await library.request(const GetVoiceConfigStatus());
      } on WorkerFailure catch (e) {
        network = voiceFailure(e).message;
        status = await library.request(const GetVoiceConfigStatus(localOnly: true));
      }
    } catch (_) {
      network = '暂时无法读取语音配置。';
    }
    if (!mounted || version != _version) return;
    setState(() {
      _status = status;
      _network = network;
    });
  }

  void _reset() {
    for (final field in _fields) {
      field.clear();
    }
  }

  Future<void> _change({bool clear = false}) async {
    if (_busy) return;
    final request = clear
        ? const ClearLocalVoiceConfig()
        : SaveLocalVoiceConfig(_fields[0].text, _fields[1].text, _fields[2].text);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(libraryProvider).request(request);
      if (!mounted) return;
      _reset();
      setState(() {
        _message = clear ? '已清除本机配置。' : '已加密保存到本机。';
        _open = false;
      });
      await _refresh();
    } on WorkerFailure catch (e) {
      if (mounted) {
        setState(
          () => _message = e.code == FailureCode.invalid
              ? '请检查 APPID、APIKey 和 APISecret 是否完整、格式正确。'
              : '无法更新本机配置，请重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final current = _status;
    final source = _network != null
        ? '服务器状态待确认'
        : switch (current?.mode) {
            'server' => '个人服务器签票',
            'local' => '本机加密配置',
            'unconfigured' => '未配置',
            _ => '正在检查…',
          };
    final local = current?.localConfigured == true;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 712),
        child: SettingsBox(
          '语音听写（讯飞流式）',
          action: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              dot(
                _network == null && (local || current?.serverConfigured == true) ? t.sigOk : t.ink3,
              ),
              label(source, medium: true, color: t.ink2),
            ],
          ),
          children: [
            label(
              '录音直接发送至讯飞开放平台识别，文字先落入草稿确认；本机配置仅加密存于当前设备，不同步、不导出。',
              color: t.ink2,
              size: PrismSize.secondary,
              lines: null,
            ),
            if (_network != null)
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  label(_network!, lines: null, color: t.ink2),
                  PrismButton(
                    label: '重新检查',
                    style: PrismButtonStyle.ghost,
                    onPressed: _busy ? null : _refresh,
                  ),
                ],
              ),
            SettingsRow(
              '本机备用配置',
              subtitle: local
                  ? '已加密保存${current?.appIdHint == null ? '' : ' · ${current!.appIdHint!}'}'
                  : '优先使用个人服务器。未配对或服务器未配置时，可用本机凭据。',
              action: PrismButton(
                label: _open
                    ? '收起'
                    : local
                    ? '更换配置'
                    : '配置本机',
                style: PrismButtonStyle.secondary,
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        if (_open) _reset();
                        _open = !_open;
                        _message = null;
                      }),
              ),
            ),
            if (_open) ...[
              for (var i = 0; i < _names.length; i++)
                Field(
                  key: ValueKey('voice-${_names[i]}'),
                  controller: _fields[i],
                  hint: _names[i],
                  hide: true,
                  active: !_busy,
                  type: TextInputType.visiblePassword,
                  action: i == 2 ? TextInputAction.done : TextInputAction.next,
                ),
            ],
            if (_open || local)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (_open) PrismButton(label: '保存本机配置', onPressed: _busy ? null : _change),
                  if (local)
                    PrismButton(
                      label: '清除本机配置',
                      style: PrismButtonStyle.secondary,
                      onPressed: _busy ? null : () => _change(clear: true),
                    ),
                ],
              ),
            if (_message != null)
              Semantics(liveRegion: true, child: label(_message!, lines: null, color: t.ink2)),
          ],
        ),
      ),
    );
  }
}
