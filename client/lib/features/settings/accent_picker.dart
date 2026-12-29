import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

String hexOf(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

class AccentPicker extends ConsumerStatefulWidget {
  const AccentPicker({super.key});
  @override
  ConsumerState<AccentPicker> createState() => _AccentPickerState();
}

class _AccentPickerState extends ConsumerState<AccentPicker> {
  late final _hex = TextEditingController(text: ref.read(preferencesProvider).customHex);
  bool _invalid = false;
  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _apply(String raw, {bool commit = false}) {
    if (!commit && raw.trim().replaceFirst('#', '').length != 6) {
      if (_invalid) setState(() => _invalid = false);
      return;
    }
    try {
      final custom = PrismAccents.custom(raw);
      if (commit) _hex.text = custom.label;
      setState(() => _invalid = false);
      unawaited(
        attempt(context, () => ref.read(preferencesProvider.notifier).change(accent: custom)),
      );
    } on FormatException {
      setState(() => _invalid = true);
    }
  }

  Future<void> _wheel() async {
    final active = ref.read(preferencesProvider).accent.light.accent;
    await sheetDialog<void>(
      context,
      _ColorWheel(
        initial: active,
        onChange: (c) {
          _hex.text = hexOf(c);
          _apply(_hex.text);
        },
      ),
      width: 320,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final active = ref.watch(preferencesProvider.select((p) => p.accent));
    final ratio = PrismAccents.contrast(t.accentInk, Color.alphaBlend(t.accentSoft, t.pane));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            SizedBox(
              width: context.scale > 1.4 ? 198 : 128,
              child: Field(
                key: const ValueKey('custom-hex'),
                controller: _hex,
                hint: '#RRGGBB',
                onChanged: _apply,
                onSubmitted: (value) => _apply(value, commit: true),
              ),
            ),
            PrismButton(label: '取色器', style: PrismButtonStyle.secondary, onPressed: _wheel),
            PrismButton(
              label: '应用',
              style: PrismButtonStyle.ghost,
              onPressed: () => _apply(_hex.text, commit: true),
            ),
          ],
        ),
        if (_invalid) label('请输入三位或六位十六进制颜色。', color: t.ink2, lines: null),
        Container(
          decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  dot(t.accent, size: 15),
                  label(active.id == 'custom' ? '自定义' : '${active.label}预览', medium: true),
                  label(hexOf(t.accent), color: t.ink2),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 9),
                    decoration: BoxDecoration(
                      color: t.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: label('选中状态', color: t.accentInk, strong: true, size: PrismSize.caption),
                  ),
                ],
              ),
              label(
                '预览文字对比度 ${ratio.toStringAsFixed(2)} : 1，明暗模式会分别调整。',
                size: PrismSize.caption,
                color: t.ink2,
                lines: null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ColorWheel extends StatefulWidget {
  const _ColorWheel({required this.initial, required this.onChange});
  final Color initial;
  final ValueChanged<Color> onChange;
  @override
  State<_ColorWheel> createState() => _ColorWheelState();
}

class _ColorWheelState extends State<_ColorWheel> {
  late HSVColor _value = HSVColor.fromColor(widget.initial);
  void _point(Offset p, double size) {
    final delta = p - Offset(size / 2, size / 2);
    setState(
      () => _value = HSVColor.fromAHSV(
        1,
        (delta.direction * 180 / math.pi + 360) % 360,
        (delta.distance / (size / 2)).clamp(0, 1),
        _value.value < .35 ? .7 : _value.value,
      ),
    );
    widget.onChange(_value.toColor());
  }

  void _brightness(double value) {
    setState(() => _value = _value.withValue(value.clamp(0, 1)));
    widget.onChange(_value.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text('自定义颜色', style: PrismTypography.section),
        LayoutBuilder(
          builder: (context, box) {
            final side = math.min(box.maxWidth, 195.0);
            return MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: GestureDetector(
                key: const ValueKey('color-wheel'),
                onTapDown: (event) => _point(event.localPosition, side),
                onPanUpdate: (event) => _point(event.localPosition, side),
                child: CustomPaint(size: Size.square(side), painter: _WheelPainter(_value, t)),
              ),
            );
          },
        ),
        LayoutBuilder(
          builder: (context, box) => GestureDetector(
            onTapDown: (e) => _brightness(e.localPosition.dx / box.maxWidth),
            onHorizontalDragUpdate: (e) => _brightness(e.localPosition.dx / box.maxWidth),
            child: Container(
              height: 22,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  colors: [_value.withValue(0).toColor(), _value.withValue(1).toColor()],
                ),
              ),
              child: Align(
                alignment: Alignment(_value.value * 2 - 1, 0),
                child: dot(t.primary, size: 13, halo: t.pane),
              ),
            ),
          ),
        ),
        label(hexOf(_value.toColor()), strong: true),
        PrismButton(label: '完成', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.color, this.t);
  final HSVColor color;
  final PrismTokens t;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final rect = Offset.zero & size;
    final neutral = color.withSaturation(0).toColor();
    final hue = SweepGradient(
      colors: [
        for (var i = 0; i <= 6; i++)
          HSVColor.fromAHSV(1, (i * 60 % 360).toDouble(), 1, color.value).toColor(),
      ],
    );
    final shade = RadialGradient(colors: [neutral, neutral.withValues(alpha: 0)]);
    canvas.drawCircle(center, radius, Paint()..shader = hue.createShader(rect));
    canvas.drawCircle(center, radius, Paint()..shader = shade.createShader(rect));
    final point =
        center + Offset.fromDirection(color.hue * math.pi / 180, radius * color.saturation);
    canvas.drawCircle(point, 7, Paint()..color = t.primary);
    canvas.drawCircle(point, 5, Paint()..color = t.onPrimary);
    canvas.drawCircle(point, 3, Paint()..color = color.toColor());
  }

  @override
  bool shouldRepaint(_WheelPainter old) => old.color != color || old.t != t;
}
