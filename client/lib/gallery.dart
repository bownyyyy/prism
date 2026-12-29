import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/design_system/components/daylight_axis.dart';
import 'package:prism_client/design_system/components/diff_view.dart';
import 'package:prism_client/design_system/components/echo_quote_card.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/design_system/components/prism_pane.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// Standalone, in-memory component specimens. No persistence, device bridges,
/// user records, network, or assistant calls belong to this preview.
class PrismGallery extends StatefulWidget {
  const PrismGallery({
    super.key,
    required this.accents,
    required this.onAccent,
    required this.onBrightness,
  });
  final PrismAccents accents;
  final ValueChanged<PrismAccents> onAccent;
  final ValueChanged<Brightness> onBrightness;
  static const Key contentKey = ValueKey('gallery-content');

  @override
  State<PrismGallery> createState() => _PrismGalleryState();
}

class _PrismGalleryState extends State<PrismGallery> {
  int _revision = 0;
  PrismAccents _custom = PrismAccents.custom('#0E7490');

  @override
  void initState() {
    super.initState();
    if (widget.accents.id == 'custom') _custom = widget.accents;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final scale = MediaQuery.textScalerOf(context).scale(PrismSize.label.sp) / PrismSize.label.sp;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          child: RepaintBoundary(
            key: PrismGallery.contentKey,
            child: ColoredBox(
              color: t.shell,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1460),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(7, 0, 7, 7),
                    child: LayoutBuilder(
                      builder: (context, size) {
                        final compact = size.maxWidth < 750 * scale;
                        final brand = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PrismWordmark(compact: compact),
                            const SizedBox(width: 12),
                            Container(width: context.hairline, height: 15, color: t.line2),
                            const SizedBox(width: 12),
                            Text(
                              '组件预览',
                              style: PrismTypography.ui(
                                PrismSize.label.sp,
                                weight: FontWeight.w500,
                                color: t.ink2,
                              ),
                            ),
                            if (size.maxWidth > 960 * scale) ...[
                              const SizedBox(width: 12),
                              Text(
                                '仅使用示例，内容不会保存或发送',
                                style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink3),
                              ),
                            ],
                          ],
                        );
                        final brightness = Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final mode in [Brightness.light, Brightness.dark])
                              PrismButton(
                                label: mode == Brightness.light ? '浅色' : '深色',
                                selected: t.brightness == mode,
                                style: t.brightness == mode
                                    ? PrismButtonStyle.capsule
                                    : PrismButtonStyle.ghost,
                                onPressed: () => widget.onBrightness(mode),
                              ),
                            PrismIconButton(
                              icon: PrismIcons.refresh,
                              label: '重置示例',
                              onPressed: () => setState(() => _revision++),
                            ),
                          ],
                        );
                        final swatches = Wrap(
                          spacing: compact ? 0 : 3,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final choice in [...PrismAccents.presets, _custom])
                              _Swatch(
                                choice: choice,
                                selected: widget.accents.id == choice.id,
                                onPressed: () => widget.onAccent(choice),
                              ),
                            _HexField(
                              initialValue: _custom.label,
                              onChange: (choice) {
                                setState(() => _custom = choice);
                                widget.onAccent(choice);
                              },
                            ),
                          ],
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 14,
                                runSpacing: 8,
                                children: [
                                  brand,
                                  if (compact) brightness,
                                  if (compact)
                                    swatches
                                  else
                                    Wrap(
                                      spacing: 16,
                                      runSpacing: 7,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [swatches, brightness],
                                    ),
                                ],
                              ),
                            ),
                            _Specimens(
                              key: ValueKey(_revision),
                              width: size.maxWidth,
                              scale: scale,
                            ),
                          ],
                        );
                      },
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

class _Swatch extends StatelessWidget {
  const _Swatch({required this.choice, required this.selected, required this.onPressed});

  final PrismAccents choice;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final color = choice.resolve(context.prism.brightness).accent;
    return Tooltip(
      message: choice.label,
      excludeFromSemantics: true,
      child: PrismPressable(
        label: choice.label,
        selected: selected,
        radius: PrismGeometry.pill,
        onPressed: onPressed,
        builder: (context, state) => SizedBox.square(
          dimension: 24,
          child: Center(
            child: Container(
              width: state == PrismInteraction.hovered ? 16 : 14,
              height: state == PrismInteraction.hovered ? 16 : 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                boxShadow: selected
                    ? [
                        BoxShadow(color: color, spreadRadius: 3),
                        BoxShadow(color: context.prism.shell, spreadRadius: 1.5),
                      ]
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HexField extends StatefulWidget {
  const _HexField({required this.initialValue, required this.onChange});
  final String initialValue;
  final ValueChanged<PrismAccents> onChange;

  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);
  bool _invalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _apply(String value) {
    try {
      final choice = PrismAccents.custom(value);
      setState(() => _invalid = false);
      widget.onChange(choice);
    } on FormatException {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: SizedBox(
        width: MediaQuery.textScalerOf(context).scale(PrismSize.caption.sp) * 7.4,
        child: Semantics(
          label: '自定义颜色',
          child: TextField(
            controller: _controller,
            maxLines: 1,
            onSubmitted: _apply,
            onChanged: (value) {
              if (value.replaceFirst('#', '').length == 6) _apply(value);
            },
            style: PrismTypography.metric(
              PrismSize.caption.sp,
              color: _invalid ? t.sigErr : t.ink2,
            ),
            decoration: InputDecoration(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              filled: true,
              fillColor: t.pane,
              isDense: true,
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(
                  color: _invalid ? t.sigErr : t.line,
                  width: context.hairline,
                ),
                borderRadius: BorderRadius.circular(7),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(
                  color: _invalid ? t.sigErr : t.accent,
                  width: context.hairline,
                ),
                borderRadius: BorderRadius.circular(7),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Specimens extends StatefulWidget {
  const _Specimens({super.key, required this.width, required this.scale});
  final double width;
  final double scale;

  @override
  State<_Specimens> createState() => _SpecimensState();
}

class _SpecimensState extends State<_Specimens> {
  final TextEditingController _draft = TextEditingController(text: '周二和周四晚上都可以。');
  final TextEditingController _merge = TextEditingController(text: _local.text);
  bool _localOnly = false;
  bool _hasAttachment = false;
  bool _running = false;
  bool _adopted = false;
  bool _later = false;
  bool _original = false;
  bool _dismissed = false;
  bool _merging = false;
  String _filter = '全部';
  String? _result;
  String? _resolution;
  final Set<int> _completed = {};
  static const List<PrismScheduleEntry> _appointments = [
    PrismScheduleEntry(
      time: '16:30 – 17:30 · 可调整',
      title: '校对样稿',
      detail: '核对深色模式对比度与字号',
      period: DaylightPeriod.gold,
    ),
    PrismScheduleEntry(
      time: '18:30 – 20:00 · 固定约定',
      title: '街角咖啡店 · 小组读书会',
      detail: '已设 18:00 系统提醒',
      period: DaylightPeriod.dusk,
    ),
    PrismScheduleEntry(time: '20:30 – 21:30', title: '给摄影集挑三张开篇照片', period: DaylightPeriod.night),
  ];
  static PrismDiffVersion _version(String device, String time, String change) {
    const shared = '先读第一章的两段原文，再请大家提问。\n';
    return PrismDiffVersion(
      text: shared + change,
      device: device,
      timestamp: time,
      changes: [TextRange(start: shared.length, end: shared.length + change.length)],
    );
  }

  static final PrismDiffVersion _local = _version('Windows', '14:22', '这次留出四分钟，把最后两页留到下次。');
  static final PrismDiffVersion _server = _version('Android', '14:19', '这次留出三分钟，听完问题再往下讲。');

  @override
  void dispose() {
    _draft.dispose();
    _merge.dispose();
    super.dispose();
  }

  Widget _row(double leadingWidth, Widget first, Widget second, [Widget? third]) => _SpecimenRow(
    children: [
      SizedBox(width: leadingWidth, child: first),
      Expanded(flex: 116, child: second),
      if (third != null) Expanded(flex: 100, child: third),
    ],
  );

  @override
  Widget build(BuildContext context) {
    // A slightly enlarged system font still fits the three specimens at
    // the Windows runner's default width. Larger accessibility sizes reflow.
    final wide = widget.width >= 1130 + (widget.scale - 1).clamp(0, 1) * 600;
    final medium = widget.width >= 760 * widget.scale;
    final timeline = _timeline(context);
    final controls = _controls(context);
    final assistant = _assistant(context);
    final note = _note(context);
    final comparison = _comparison(context);
    final leftWidth = (widget.width * .285).clamp(300.0, 346.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: PrismGeometry.gap,
      children: [
        if (wide) ...[
          _row(leftWidth, timeline, assistant, note),
          _row(leftWidth, controls, comparison),
        ] else if (medium) ...[
          _row(leftWidth, timeline, assistant),
          _row(leftWidth, controls, note),
          comparison,
        ] else ...[
          timeline,
          assistant,
          note,
          controls,
          comparison,
        ],
      ],
    );
  }

  Widget _timeline(BuildContext context) {
    final t = context.prism;
    return PrismPane(
      title: '日程安排',
      trailing: Text(
        '剩余 ${_appointments.length - _completed.length} 项',
        style: PrismTypography.metric(PrismSize.caption.sp, color: t.ink3, weight: FontWeight.w400),
      ),
      padding: const EdgeInsets.fromLTRB(17, 15, 17, 14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text('12 月 28 日', style: PrismTypography.date),
              Text('星期一 · 晴', style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink3)),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(9)),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 6,
              runSpacing: 3,
              children: [
                Text(
                  '早些时候 · 10:30 编辑分享提纲',
                  style: PrismTypography.ui(PrismSize.label.sp, color: t.ink2),
                ),
                Text(
                  '已完成',
                  style: PrismTypography.ui(
                    PrismSize.label.sp,
                    weight: FontWeight.w500,
                    color: t.sigOk,
                  ),
                ),
              ],
            ),
          ),
          DaylightAxis(
            now: '15:08',
            labels: const ['15:00', '16:30', '18:00', '19:30', '21:00'],
            children: [
              for (var i = 0; i < _appointments.length; i++)
                PrismScheduleCard(
                  entry: _appointments[i],
                  completed: _completed.contains(i),
                  onCompleted: (value) => setState(() {
                    if (value) {
                      _completed.add(i);
                    } else {
                      _completed.remove(i);
                    }
                  }),
                ),
            ],
          ),
          const DaylightAxis.ribbon(progress: .63, now: '15:08'),
        ],
      ),
    );
  }

  Widget _controls(BuildContext context) {
    final t = context.prism;
    return PrismPane(
      title: '筛选与状态',
      padding: const EdgeInsets.fromLTRB(17, 14, 17, 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 13,
        children: [
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final label in ['全部', '照片', '摘录', '仅本机'])
                PrismFilterChip(
                  label: label,
                  selected: label == _filter,
                  onSelected: (_) => setState(() => _filter = label),
                ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: const [
              PrismStatusPill(status: PrismStatus.need, label: '待回答'),
              PrismStatusPill(status: PrismStatus.working, label: '进行中'),
              PrismStatusPill(status: PrismStatus.verified, label: '已核对'),
              PrismStatusPill(status: PrismStatus.waiting, label: '等待条件'),
              PrismStatusPill(status: PrismStatus.error, label: '反例'),
            ],
          ),
          Container(height: context.hairline, color: t.line),
          Row(
            children: [
              Expanded(
                child: Text(
                  '预览工具执行中',
                  style: PrismTypography.ui(PrismSize.secondary.sp, weight: FontWeight.w500),
                ),
              ),
              PrismSwitch(
                label: '预览工具执行中',
                value: _running,
                onChanged: (value) => setState(() => _running = value),
              ),
            ],
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final icon in const [
                PrismIcons.sidebar,
                PrismIcons.search,
                PrismIcons.today,
                PrismIcons.notes,
                PrismIcons.graph,
                PrismIcons.history,
                PrismIcons.settings,
                PrismIcons.lock,
                PrismIcons.microphone,
                PrismIcons.attachment,
              ])
                PrismIcon(icon),
            ],
          ),
        ],
      ),
    );
  }

  Widget _assistant(BuildContext context) {
    final t = context.prism;
    final time = _later ? '20:30' : '20:00';
    return PrismPane(
      title: 'AI 助手',
      leading: const PrismLogo(width: 13),
      trailing: Text(
        _result ?? '示例对话',
        style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink3),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 15),
      maxContentWidth: PrismTypography.chatWidth,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 9,
            children: [
              ToolRunSummary(
                summary: _running ? '正在查阅读书会提纲和日程' : '已查阅 3 条相关笔记 · 已核对日程',
                elapsed: _running ? null : '1.4s',
                running: _running,
                steps: [
                  PrismToolStep(
                    name: '查找笔记',
                    source: '读书会的讨论顺序',
                    permission: '只读笔记',
                    onOpen: () => setState(() => _result = '已查看提纲示例'),
                  ),
                  const PrismToolStep(name: '查看安排', source: '1 月 4 日至 8 日', permission: '只读日程'),
                ],
              ),
              Text('周二和周四晚上都空着，已绕开周三的饭局。', style: PrismTypography.chat),
            ],
          ),
          ScheduleProposalCard(
            days: [
              const PrismScheduleDay('一', '4'),
              PrismScheduleDay(
                '二',
                '5',
                entry: PrismScheduleEntry(title: '挑开篇照片', time: time, period: DaylightPeriod.night),
              ),
              const PrismScheduleDay(
                '三',
                '6',
                entry: PrismScheduleEntry(
                  title: '约阿禾吃饭',
                  time: '18:30',
                  period: DaylightPeriod.dusk,
                  fixed: true,
                ),
              ),
              PrismScheduleDay(
                '四',
                '7',
                entry: PrismScheduleEntry(title: '排画册顺序', time: time, period: DaylightPeriod.night),
              ),
              const PrismScheduleDay('五', '8'),
            ],
            rangeLabel: '2027 年 1 月 4 日 – 8 日',
            adopted: _adopted,
            onEdit: () => setState(() => _later = !_later),
            onAdopt: () => setState(() => _adopted = true),
            onUndo: () => setState(() => _adopted = false),
          ),
          PrismOmnibox(
            controller: _draft,
            localOnly: _localOnly,
            attachment: _hasAttachment ? '读书会提纲.txt' : null,
            onAttach: () => setState(() => _hasAttachment = true),
            onRemoveAttachment: () => setState(() => _hasAttachment = false),
            onLocalOnlyChanged: (value) => setState(() => _localOnly = value),
            onVoice: () {
              final before = _draft.value;
              if (before.isComposingRangeValid && !before.composing.isCollapsed) return;
              final selection = before.selection;
              final start = selection.isValid ? selection.start : before.text.length;
              final end = selection.isValid ? selection.end : start;
              const dictated = '周四晚一点开始也可以。';
              _draft.value = TextEditingValue(
                text: before.text.replaceRange(start, end, dictated),
                selection: TextSelection.collapsed(offset: start + dictated.length),
              );
              setState(() => _result = '听写示例，可继续编辑');
            },
            onSave: (text, {required localOnly}) =>
                setState(() => _result = localOnly ? '仅本机保存预览' : '存笔记预览'),
            onSend: (text) => setState(() => _result = '发送预览，未联网'),
          ),
        ],
      ),
    );
  }

  Widget _note(BuildContext context) {
    final t = context.prism;
    return PrismPane(
      title: '笔记库',
      leading: const PrismIcon(PrismIcons.notes),
      trailing: Text('阅读示例', style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink3)),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      maxContentWidth: PrismTypography.readingWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 16,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _original ? '2026 年 9 月 14 日' : '2026 年 12 月 14 日 · 傍晚 · 河岸',
                style: PrismTypography.metric(
                  PrismSize.label.sp,
                  color: t.ink3,
                  weight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 6),
              Text(_original ? '怎样才算好好休息？' : '和阿禾沿着河走了两站路', style: PrismTypography.title),
              const SizedBox(height: 12),
              Text(
                _original ? '总觉得要一个人待着，才算真的歇下来。' : '本来说好坐车回去，走过了站，索性又走一站。回到家，心里很松快。',
                style: PrismTypography.body,
              ),
            ],
          ),
          if (_original || _dismissed)
            Align(
              alignment: Alignment.centerLeft,
              child: PrismButton(
                label: _original ? '返回笔记' : '恢复关联示例',
                style: PrismButtonStyle.secondary,
                onPressed: () => setState(() {
                  _original = false;
                  _dismissed = false;
                }),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(height: context.hairline, color: t.line),
                const SizedBox(height: 16),
                EchoQuoteCard(
                  sourceDate: '2026.09.14',
                  quote: '怎样才算好好休息？总觉得要一个人待着，才算真的歇下来。',
                  explanation: '九月你想独处，这次和朋友散步也很放松。',
                  onOpen: () => setState(() => _original = true),
                  onDismiss: () => setState(() => _dismissed = true),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _comparison(BuildContext context) {
    final t = context.prism;
    return PrismPane(
      title: '同步冲突',
      trailing: Text(
        '读书会的讨论顺序 · v2',
        style: PrismTypography.metric(PrismSize.caption.sp, color: t.ink3, weight: FontWeight.w400),
      ),
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 10),
      child: _resolution != null
          ? Center(
              child: Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(_resolution!, style: PrismTypography.ui(PrismSize.secondary.sp)),
                  PrismButton(
                    label: '重新比对',
                    style: PrismButtonStyle.secondary,
                    onPressed: () => setState(() => _resolution = null),
                  ),
                ],
              ),
            )
          : _merging
          ? Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                TextField(
                  controller: _merge,
                  minLines: 3,
                  maxLines: 6,
                  style: PrismTypography.chat,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: t.subtle,
                    contentPadding: const EdgeInsets.all(12),
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
                Wrap(
                  spacing: 7,
                  children: [
                    PrismButton(
                      label: '取消',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => setState(() => _merging = false),
                    ),
                    PrismButton(
                      label: '保存预览',
                      onPressed: () => setState(() {
                        _merging = false;
                        _resolution = '已预览合并结果';
                      }),
                    ),
                  ],
                ),
              ],
            )
          : DiffView(
              local: _local,
              server: _server,
              onKeepLocal: () => setState(() => _resolution = '预览选择 · 保留本机'),
              onUseServer: () => setState(() => _resolution = '预览选择 · 采用服务器'),
              onMerge: () => setState(() => _merging = true),
            ),
    );
  }
}

/// Measure the natural height of each pane, then offer its siblings the same
/// height. A *loose* vertical limit keeps descendants from becoming relayout
/// boundaries, so expanding tool details and multiline input remeasure the row.
class _SpecimenRow extends Flex {
  const _SpecimenRow({required super.children})
    : super(
        direction: Axis.horizontal,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: PrismGeometry.gap,
      );
  @override
  RenderFlex createRenderObject(BuildContext context) =>
      _SpecimenFlex(textDirection: Directionality.of(context));
}

class _SpecimenFlex extends RenderFlex {
  _SpecimenFlex({required super.textDirection})
    : super(crossAxisAlignment: CrossAxisAlignment.start, spacing: PrismGeometry.gap);

  @override
  void performLayout() {
    super.performLayout();
    for (var item = firstChild; item != null; item = childAfter(item)) {
      item.layout(
        BoxConstraints.tightFor(width: item.size.width).copyWith(maxHeight: size.height),
        parentUsesSize: true,
      );
    }
  }
}
