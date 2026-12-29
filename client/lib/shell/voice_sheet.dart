import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/shell/interactive_sheet.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';
import 'package:prism_client/state/voice.dart';

// One capture surface per navigator. A second widget/tray activation may
// arrive while the first recognizer is still editing its draft.
final _showing = Expando<bool>('Prism voice sheet');

/// A separate recoverable voice draft keeps a half-written main message
/// untouched. Opening from an editor offers explicit insertion at the caret.
Future<void> openVoiceSheet(
  BuildContext context, {
  ValueChanged<String>? insert,
  bool autoDictate = true,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_showing[navigator] == true) return;
  dismissEditor();
  final t = context.prism;
  _showing[navigator] = true;
  try {
    final router = GoRouter.of(context);
    final scope = ProviderScope.containerOf(context, listen: false);
    final uri = router.routeInformationProvider.value.uri;
    final selected = uri.path == '/assistant' ? uri.queryParameters['chat'] : null;
    String? sent;
    final settings = await navigator.push(
      PrismSheetRoute<bool>(
        context: context,
        axis: Axis.vertical,
        label: '收起听写',
        scrim: t.subtle.withValues(alpha: .86),
        child: VoiceSheet(
          insert: insert,
          autoDictate: autoDictate,
          conversationId: selected,
          onSent: (id) => sent = id,
        ),
      ),
    );
    if (sent != null && navigator.mounted) {
      router.go(chatPath(sent!));
    } else if (settings == true && navigator.mounted) {
      final current = router.routeInformationProvider.value.uri;
      if (current.path != '/settings') {
        scope.read(returnPathProvider.notifier).state = current.toString();
      }
      router.go(settingsPath(3));
    }
  } finally {
    _showing[navigator] = null;
  }
}

class VoiceSheet extends ConsumerStatefulWidget {
  const VoiceSheet({
    super.key,
    this.insert,
    this.autoDictate = true,
    this.conversationId,
    this.onSent,
  });
  final String? conversationId;
  final ValueChanged<String>? onSent;
  final bool autoDictate;
  final ValueChanged<String>? insert;
  @override
  ConsumerState<VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends ConsumerState<VoiceSheet> with WidgetsBindingObserver {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _bars = _Levels();
  final _elapsed = ValueNotifier<int>(0);
  late final _key = widget.insert == null ? 'voice:main' : 'voice:editor';
  late final CaptureController _draft = ref.read(captureProvider(_key));
  StreamSubscription<VoiceUpdate>? _updates;
  VoiceSession? _session;
  Timer? _timer;
  bool _initialized = false;
  VoicePhase _phase = VoicePhase.idle;
  bool get _active => _phase != VoicePhase.idle;
  String? _issue;
  bool _configure = false;
  String _prefix = '', _suffix = '', _expected = '', _last = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_onFocus);
    _draft.addListener(_ready);
    _ready();
  }

  void _ready() {
    if (!_draft.ready || _initialized) return;
    _initialized = true;
    _draft.removeListener(_ready);
    _text.text = _draft.text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (widget.autoDictate) {
        _start();
      } else {
        focusEditor(_focus);
      }
    });
  }

  void _onFocus() {
    if (_focus.hasFocus && _active) _stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _stop();
    }
  }

  void _start() {
    if (_active || !_draft.ready || _draft.busy) return;
    final value = _text.value;
    if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
    _focus.unfocus();
    _expected = value.text;
    final at = value.selection.isValid ? value.selection.end : value.text.length;
    _prefix = _expected.substring(0, at);
    _suffix = _expected.substring(at);
    _last = '';
    _elapsed.value = 0;
    _bars.reset();
    setState(() {
      _phase = VoicePhase.connecting;
      _issue = null;
      _configure = false;
    });
    final session = _session = ref.read(voiceSessionProvider)();
    _updates = session.updates.listen(
      (event) {
        if (!mounted || _session != session) return;
        if (_focus.hasFocus || _text.text != _expected) {
          _stop();
          return;
        }
        if (_phase != event.phase) {
          if (event.phase == VoicePhase.listening) {
            _timer = Timer.periodic(
              const Duration(seconds: 1),
              (timer) => _elapsed.value = timer.tick,
            );
          } else {
            _timer?.cancel();
          }
          setState(() => _phase = event.phase);
        }
        final level = event.decibels;
        if (level != null && level.isFinite) {
          _bars.add(level);
        }
        if (_last != event.text) {
          _last = event.text;
          _expected = _prefix + _last + _suffix;
          _text.value = TextEditingValue(
            text: _expected,
            selection: TextSelection.collapsed(offset: _prefix.length + _last.length),
          );
          _draft.update({'text': _expected});
        }
        if (event.phase == VoicePhase.idle) {
          _issue = event.issue?.message;
          _configure = event.issue == VoiceIssue.notConfigured;
          _stop();
        }
      },
      onDone: () {
        if (_session == session) _stop();
      },
      onError: (Object _) {
        if (_session == session) {
          _issue = VoiceIssue.networkLost.message;
          _stop();
        }
      },
    );
  }

  void _finish() {
    if (_phase == VoicePhase.connecting) {
      _stop();
    } else if (_phase == VoicePhase.listening) {
      _timer?.cancel();
      _session?.finish();
    }
  }

  void _stop() {
    final session = _session;
    _session = null;
    _timer?.cancel();
    _timer = null;
    unawaited(_updates?.cancel());
    _updates = null;
    session?.cancel();
    if (mounted && session != null) setState(() => _phase = VoicePhase.idle);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draft.removeListener(_ready);
    _timer?.cancel();
    unawaited(_updates?.cancel());
    _session?.cancel();
    _session = null;
    _bars.dispose();
    _elapsed.dispose();
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit(bool send) async {
    if (_text.value.isComposingRangeValid && !_text.value.composing.isCollapsed) return;
    _stop();
    try {
      if (widget.insert != null) {
        widget.insert!(_text.text);
        _draft.update({'text': ''});
      } else {
        final selected = widget.conversationId;
        final chat = selected == null ? null : ref.read(objectProvider(selected)).valueOrNull;
        if (send && selected != null && (chat is! ConversationObject || chat.archived)) {
          setState(() => _issue = '当前对话不可用，请恢复或选择其他对话。');
          return;
        }
        final create = send && selected == null;
        final target =
            selected ?? (create ? PrismIds.operationId() : PrismConstants.mainConversationId);
        final saved = await _draft.submit(
          send: send,
          conversationId: target,
          createConversation: create,
          expressed: send ? null : ref.read(clockProvider).utcIso(),
          origin: send ? null : RecordOrigin.personal,
        );
        if (saved == null) return;
        if (send) widget.onSent?.call(target);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _issue = failureText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final draft = ref.watch(captureProvider(_key));
    final insert = widget.insert != null;
    if (!insert && widget.conversationId != null) ref.watch(objectProvider(widget.conversationId!));
    final contents = SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: label(
                  switch (_phase) {
                    VoicePhase.connecting => '正在连接讯飞…',
                    VoicePhase.listening => '正在听写 · 讯飞流式',
                    VoicePhase.draining => '正在收尾…',
                    VoicePhase.idle => '听写内容',
                  },
                  size: PrismSize.label,
                  medium: true,
                  color: t.ink2,
                  lines: 2,
                ),
              ),
              ValueListenableBuilder<int>(
                valueListenable: _elapsed,
                builder: (context, n, _) => label(
                  '${two(n ~/ 60)}:${two(n % 60)}',
                  size: PrismSize.caption,
                  strong: true,
                  color: t.accentInk,
                ),
              ),
              PrismIconButton(
                icon: PrismIcons.close,
                label: '收起听写',
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          PrismPressable(
            key: const ValueKey('voice-wave'),
            onPressed: !draft.ready || draft.busy || _phase == VoicePhase.draining
                ? null
                : _active
                ? _finish
                : _start,
            label: switch (_phase) {
              VoicePhase.connecting => '取消连接',
              VoicePhase.listening => '停止听写',
              VoicePhase.draining => '正在收尾',
              VoicePhase.idle => '继续听写',
            },
            builder: (context, state) => RepaintBoundary(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 9,
                children: [
                  if (!_active) PrismIcon(PrismIcons.microphone, size: 16, color: t.ink2),
                  CustomPaint(
                    size: const Size(79, 36),
                    painter: _WavePainter(
                      _phase == VoicePhase.listening && !MediaQuery.disableAnimationsOf(context)
                          ? _bars
                          : null,
                      _active ? t.accent : t.ink2,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_issue != null || draft.error != null) ...[
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(10)),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    label(_issue ?? failureText(draft.error!), color: t.ink2, lines: null),
                    if (_configure)
                      PrismButton(
                        label: '去设置配置',
                        style: PrismButtonStyle.secondary,
                        onPressed: () => Navigator.pop(context, true),
                      ),
                  ],
                ),
              ),
            ),
          ],
          EditorTarget(
            focus: _focus,
            enabled: draft.ready && !draft.busy,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: TextField(
                key: const ValueKey('transcript'),
                focusNode: _focus,
                controller: _text,
                minLines: 2,
                maxLines: 6,
                readOnly: !draft.ready || draft.busy,
                canRequestFocus: draft.ready && !draft.busy,
                keyboardType: TextInputType.multiline,
                style: PrismTypography.serif(
                  PrismSize.reading.sp,
                  weight: FontWeight.w500,
                  height: 1.7,
                  color: t.ink1,
                ),
                decoration: InputDecoration.collapsed(
                  hintText: _active ? '听写后可以在这里修改…' : '直接输入，或点击波形听写…',
                  hintStyle: PrismTypography.serif(
                    PrismSize.reading.sp,
                    weight: FontWeight.w500,
                    color: t.ink3,
                  ),
                ),
                onChanged: (s) {
                  _stop();
                  draft.update({'text': s});
                },
              ),
            ),
          ),
          if (!insert) ...[
            Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PrismFilterChip(
                  label: '仅存本机',
                  selected: draft.local,
                  onSelected: draft.busy ? null : (v) => draft.update({'local': v}),
                ),
                PrismFilterChip(
                  label: draft.attachment ?? '+ 添加照片',
                  selected: draft.hasMedia,
                  onSelected: draft.busy
                      ? null
                      : (v) async {
                          _stop();
                          if (!v) {
                            draft.update({}, clearMedia: true);
                            return;
                          }
                          await attempt(context, () => draft.attach(images: true));
                        },
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          Container(
            padding: const EdgeInsets.only(top: 9),
            decoration: BoxDecoration(border: Border(top: context.edge)),
            child: Row(
              spacing: 8,
              children: [
                if (!insert)
                  Expanded(
                    child: PrismButton(
                      key: const ValueKey('voice-save'),
                      label: '存为笔记',
                      stretch: true,
                      onPressed: !_active && draft.canSave ? () => _submit(false) : null,
                    ),
                  ),
                Expanded(
                  child: PrismButton(
                    key: const ValueKey('voice-send'),
                    stretch: true,
                    label: insert ? '插入正文' : '发给 AI',
                    style: insert ? PrismButtonStyle.primary : PrismButtonStyle.secondary,
                    onPressed: !_active && (insert ? draft.canSave : draft.canSend)
                        ? () => _submit(true)
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return PopScope<bool>(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _stop();
      },
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(10, 10, 10, 12 + MediaQuery.viewInsetsOf(context).bottom),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: PrismSheetSurface(
                  onDismiss: _stop,
                  child: CustomPaint(
                    key: const ValueKey('voice-surface'),
                    foregroundPainter: context.topLight(26, elevated: true),
                    child: Container(
                      decoration: context.surface(
                        fill: t.pane,
                        stroke: t.line2,
                        radius: 26,
                        shadow: t.floatShadow,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 9, bottom: 5),
                            child: DecoratedBox(
                              key: const ValueKey('voice-handle'),
                              decoration: BoxDecoration(
                                color: t.line2,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const SizedBox(width: 34, height: 4),
                            ),
                          ),
                          Flexible(child: contents),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A fixed ring and one repaint boundary keep level changes out of the
/// editor's build and layout paths. Idle shows a static microphone glyph.
final class _Levels extends ChangeNotifier {
  final samples = List<double>.filled(11, 0);
  int head = 0;

  void add(double db) {
    samples[head] = ((db + 60) / 54).clamp(0, 1);
    head = (head + 1) % samples.length;
    notifyListeners();
  }

  void reset() {
    samples.fillRange(0, samples.length, 0);
    head = 0;
    notifyListeners();
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.color) : super(repaint: levels);
  final _Levels? levels;
  final Color color;
  static const _idle = [.14, .23, .37, .24, .49, .68, .37, .52, .29, .20, .14];
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final signal = levels;
    for (var i = 0; i < 11; i++) {
      final level = signal == null ? _idle[i] : signal.samples[(i + signal.head) % 11];
      final h = math.max(4.0, size.height * level);
      final rect = Rect.fromLTWH(i * 7.5, (size.height - h) / 2, 3.5, h);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.levels != levels || old.color != color;
}
