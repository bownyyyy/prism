import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// Segments are presentation data. A caller can supply any number of changes
/// without the component reinterpreting or editing the original text.
@immutable
class PrismDiffVersion {
  const PrismDiffVersion({required this.text, required this.timestamp, this.device, this.changes});
  final String text;
  final String timestamp;
  final String? device;

  /// Explicit, half-open UTF-16 spans. Without these, preview a single edit
  /// between the longest common prefix and suffix at grapheme boundaries.
  final List<TextRange>? changes;
}

class DiffView extends StatefulWidget {
  const DiffView({
    super.key,
    required this.local,
    required this.server,
    required this.onKeepLocal,
    required this.onUseServer,
    required this.onMerge,
  });

  final PrismDiffVersion local;
  final PrismDiffVersion server;
  final VoidCallback? onKeepLocal;
  final VoidCallback? onUseServer;
  final VoidCallback? onMerge;

  @override
  State<DiffView> createState() => _DiffViewState();
}

class _DiffViewState extends State<DiffView> {
  bool _local = true;
  late (List<TextRange>, List<TextRange>) _changes;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didUpdateWidget(DiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.local != widget.local || oldWidget.server != widget.server) {
      _measure();
    }
  }

  void _measure() {
    final a = widget.local;
    final b = widget.server;
    if (a.changes != null && b.changes != null) {
      _changes = (a.changes!, b.changes!);
      return;
    }
    int common(Iterator<String> x, Iterator<String> y) {
      var n = 0;
      while (x.moveNext() && y.moveNext() && x.current == y.current) {
        n += x.current.length;
      }
      return n;
    }

    final start = common(a.text.characters.iterator, b.text.characters.iterator);
    final tail = common(
      a.text.substring(start).characters.iteratorAtEndForDiff,
      b.text.substring(start).characters.iteratorAtEndForDiff,
    );
    List<TextRange> spans(PrismDiffVersion v) =>
        v.changes ??
        [if (start < v.text.length - tail) TextRange(start: start, end: v.text.length - tail)];
    _changes = (spans(a), spans(b));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < MediaQuery.textScalerOf(context).scale(PrismSize.body.sp) * 40;
      Widget version(bool local) => _VersionCard(
        version: local ? widget.local : widget.server,
        local: local,
        changes: local ? _changes.$1 : _changes.$2,
        onSelected: local ? widget.onKeepLocal : widget.onUseServer,
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact) ...[
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                PrismFilterChip(
                  label: '本机版本',
                  selected: _local,
                  onSelected: (_) => setState(() => _local = true),
                ),
                PrismFilterChip(
                  label: '服务器版本',
                  selected: !_local,
                  onSelected: (_) => setState(() => _local = false),
                ),
              ],
            ),
            const SizedBox(height: 9),
            version(_local),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: version(true)),
                const SizedBox(width: 16),
                Expanded(child: version(false)),
              ],
            ),
          const SizedBox(height: 9),
          Align(
            alignment: Alignment.centerRight,
            child: PrismButton(
              label: '合并编辑后保存',
              leading: PrismIcons.edit,
              style: PrismButtonStyle.ghost,
              onPressed: widget.onMerge,
            ),
          ),
        ],
      );
    },
  );
}

extension on Characters {
  Iterator<String> get iteratorAtEndForDiff => _reversed().iterator;
  Iterable<String> _reversed() sync* {
    final range = iteratorAtEnd;
    while (range.moveBack()) {
      yield range.current;
    }
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({
    required this.version,
    required this.local,
    required this.changes,
    required this.onSelected,
  });
  final PrismDiffVersion version;
  final bool local;
  final List<TextRange> changes;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final label = local ? '本机版本' : '服务器版本';
    return CustomPaint(
      foregroundPainter: context.topLight(PrismGeometry.pane, elevated: true),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 17),
        decoration: BoxDecoration(
          color: t.elevated,
          borderRadius: BorderRadius.circular(PrismGeometry.pane),
          border: Border.all(color: t.line, width: context.hairline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 7,
              runSpacing: 3,
              children: [
                Text(
                  version.device == null ? label : '$label（${version.device}）',
                  style: PrismTypography.ui(
                    PrismSize.body.sp,
                    color: t.ink1,
                    weight: FontWeight.w600,
                  ),
                ),
                Text(
                  version.timestamp,
                  style: PrismTypography.metric(
                    PrismSize.caption.sp,
                    color: t.ink3,
                    weight: FontWeight.w400,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 11),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: t.subtle,
                borderRadius: BorderRadius.circular(PrismGeometry.card),
              ),
              child: _Highlight(
                ranges: changes,
                color: t.sigNeedBg,
                child: RichText(
                  textScaler: MediaQuery.textScalerOf(context),
                  text: TextSpan(
                    text: version.text,
                    style: PrismTypography.ui(PrismSize.body.sp, color: t.ink1, height: 1.8),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 11),
            PrismButton(
              label: local ? '保留本机' : '采用服务器',
              stretch: true,
              style: local ? PrismButtonStyle.primary : PrismButtonStyle.secondary,
              onPressed: onSelected,
            ),
          ],
        ),
      ),
    );
  }
}

/// Ask the already-shaped paragraph for each line box. This keeps highlights
/// aligned with Chinese punctuation, ligatures, scaling and soft wrapping.
class _Highlight extends SingleChildRenderObjectWidget {
  const _Highlight({required this.ranges, required this.color, required super.child});
  final List<TextRange> ranges;
  final Color color;

  @override
  _HighlightRenderBox createRenderObject(BuildContext context) =>
      _HighlightRenderBox(ranges, color);

  @override
  void updateRenderObject(BuildContext context, _HighlightRenderBox renderObject) =>
      renderObject.update(ranges, color);
}

class _HighlightRenderBox extends RenderProxyBox {
  _HighlightRenderBox(this._ranges, this._color);
  List<TextRange> _ranges;
  Color _color;

  void update(List<TextRange> ranges, Color color) {
    if (_ranges == ranges && _color == color) return;
    _ranges = ranges;
    _color = color;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paragraph = child! as RenderParagraph;
    final paint = Paint()..color = _color;
    final length = paragraph.text.toPlainText().length;
    for (final range in _ranges) {
      if (!range.isValid || range.isCollapsed || !range.isNormalized || range.end > length) {
        continue;
      }
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: range.start, extentOffset: range.end),
      );
      for (final box in boxes) {
        final rect = box.toRect().shift(offset);
        if (rect.isEmpty) continue;
        context.canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(rect.left - 3, rect.top - 1, rect.right + 3, rect.bottom + 1),
            const Radius.circular(4),
          ),
          paint,
        );
      }
    }
    super.paint(context, offset);
  }
}
