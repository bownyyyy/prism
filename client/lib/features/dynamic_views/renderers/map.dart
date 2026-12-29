import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/platform/external_map.dart';

typedef Coordinate = ({double lat, double lng});
final mapHandoffProvider = Provider<Future<bool> Function(double, double)>((ref) => openSystemMap);

Coordinate? coordinates(ViewRow row) {
  double? from(Object? v) => v is num
      ? v.toDouble()
      : v is String
      ? double.tryParse(v)
      : null;
  final lat = from(row.values['latitude'] ?? row.values['lat']);
  final lng = from(row.values['longitude'] ?? row.values['lng'] ?? row.values['lon']);
  if (lat == null ||
      lng == null ||
      !lat.isFinite ||
      !lng.isFinite ||
      lat.abs() > 90 ||
      lng.abs() > 180) {
    return null;
  }
  return (lat: lat, lng: lng);
}

String _format(Coordinate p) => '${p.lat.toStringAsFixed(5)}, ${p.lng.toStringAsFixed(5)}';

class PlaceView extends ConsumerStatefulWidget {
  const PlaceView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  ConsumerState<PlaceView> createState() => _PlaceViewState();
}

class _PlaceViewState extends ConsumerState<PlaceView> {
  String? selected;
  Future<void> _handoff(ViewRow row, Coordinate p) async {
    final allowed = await confirmChoice(
      context,
      '在地图中查看？',
      '将坐标 ${_format(p)} 交给系统地图应用。地图应用可能联网，不会收到笔记或标题。',
      '打开地图',
    );
    if (!mounted || !allowed) return;
    final live = widget.frame.rows
        .where((o) => o.id == row.id && o.version == row.version)
        .firstOrNull;
    if (live == null || coordinates(live) != p) return;
    final opened = await ref.read(mapHandoffProvider)(p.lat, p.lng);
    if (!opened && mounted) notice(context, '没有找到可用的地图应用。可以复制坐标。');
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final field =
        frame.field(frame.data.view.group) ??
        frame.field('place') ??
        frame.field('location') ??
        frame.field('city');
    final places = <String, List<ViewRow>>{};
    final points = <String, Coordinate>{};
    for (final row in frame.rows) {
      final place = field == null ? '' : row.display(field);
      final p = coordinates(row);
      if (p == null && place.isEmpty) continue;
      (places[place.isEmpty ? '未命名地点' : place] ??= []).add(row);
      if (p != null) points[row.id] = p;
    }
    final t = context.prism;
    final active = points.containsKey(selected) ? selected : points.keys.firstOrNull;
    final point = points[active];
    final current = frame.rows.where((o) => o.id == active).firstOrNull;
    if (places.isEmpty) return const NoticeView('还没有标出地点', detail: '添加地点名称，或填写经纬度后就能在这里查看。');
    final split = !context.narrow && context.scale < 1.3 && point != null;
    final content = <Widget>[
      ViewTools(title: '${places.length} 个地点', [
        label('离线坐标 · ${points.length} 个点位', size: PrismSize.caption, color: t.ink2),
      ]),
      if (point != null && current != null) ...[
        Container(
          height: split
              ? (MediaQuery.sizeOf(context).height - 300).clamp(290.0, 650.0)
              : context.handset
              ? 225
              : 268,
          decoration: context.surface(radius: 12, fill: t.subtle),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (c, b) {
              final pixels = _project(points, b.biggest);
              return Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    key: const ValueKey('coordinate-canvas'),
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (e) {
                      final nearest = pixels.entries.reduce(
                        (a, b) =>
                            (a.value - e.localPosition).distanceSquared <
                                (b.value - e.localPosition).distanceSquared
                            ? a
                            : b,
                      );
                      setState(() => selected = nearest.key);
                    },
                    child: CustomPaint(painter: _Coordinates(t, pixels, active)),
                  ),
                  Positioned(
                    top: 10,
                    left: 12,
                    child: IgnorePointer(
                      child: label('北', color: t.ink2, size: PrismSize.badge),
                    ),
                  ),
                  Positioned(
                    bottom: 10,
                    right: 12,
                    child: IgnorePointer(
                      child: label('东', color: t.ink2, size: PrismSize.badge),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          runSpacing: 6,
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                label(current.title, strong: true, size: PrismSize.secondary, lines: 2),
                label(_format(point), color: t.ink2, size: PrismSize.label, lines: null),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                PrismButton(
                  label: '复制坐标',
                  style: PrismButtonStyle.ghost,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _format(point)));
                    if (context.mounted) notice(context, '坐标已复制');
                  },
                ),
                PrismButton(
                  key: const ValueKey('open-map'),
                  label: '在地图中查看',
                  style: PrismButtonStyle.secondary,
                  onPressed: () => _handoff(current, point),
                ),
              ],
            ),
          ],
        ),
      ] else
        const InlineNotice('这些记录还没有经纬度，先按地点查看。'),
      for (final group in places.entries)
        Container(
          decoration: context.surface(fill: t.pane, radius: 11),
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                child: label(
                  '${group.key} · ${group.value.length}',
                  color: t.ink2,
                  strong: true,
                  size: PrismSize.caption,
                  lines: null,
                ),
              ),
              for (final row in group.value)
                RecordTile(
                  frame,
                  row,
                  key: ValueKey('place-${row.id}'),
                  active: row.id == active,
                  subtitle: points[row.id] == null ? '未填写坐标' : _format(points[row.id]!),
                  onTap: points[row.id] == null || row.id == active
                      ? null
                      : () => setState(() => selected = row.id),
                ),
            ],
          ),
        ),
    ];
    if (split) {
      return Padding(
        padding: viewInsets(context),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Expanded(
              flex: 6,
              child: ListView(
                primary: false,
                children: [
                  content[0],
                  const SizedBox(height: 14),
                  content[1],
                  const SizedBox(height: 14),
                  content[2],
                ],
              ),
            ),
            Expanded(
              flex: 4,
              child: ListView.separated(
                primary: false,
                itemCount: content.length - 3,
                itemBuilder: (_, i) => content[i + 3],
                separatorBuilder: (_, _) => const SizedBox(height: 12),
              ),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      primary: false,
      itemCount: content.length,
      padding: viewInsets(context),
      itemBuilder: (_, i) => content[i],
      separatorBuilder: (_, _) => const SizedBox(height: 14),
    );
  }

  Map<String, Offset> _project(Map<String, Coordinate> points, Size size) {
    final x = points.values.map((p) => p.lng), y = points.values.map((p) => p.lat);
    final left = x.reduce(math.min),
        right = x.reduce(math.max),
        top = y.reduce(math.max),
        bottom = y.reduce(math.min);
    final centerX = (right + left) / 2, centerY = (top + bottom) / 2;
    final cos = math.cos(centerY * math.pi / 180).clamp(.05, 1);
    final scale = math.min(
      (size.width - 84) / math.max((right - left) * cos, .0001),
      (size.height - 77) / math.max(top - bottom, .0001),
    );
    return {
      for (final item in points.entries)
        item.key: Offset(
          size.width / 2 + (item.value.lng - centerX) * scale * cos,
          size.height / 2 - (item.value.lat - centerY) * scale,
        ),
    };
  }
}

class _Coordinates extends CustomPainter {
  const _Coordinates(this.t, this.points, this.active);
  final PrismTokens t;
  final Map<String, Offset> points;
  final String? active;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = t.line
      ..strokeWidth = 1;
    for (var x = size.width / 2 % 36; x < size.width; x += 36) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = size.height / 2 % 36; y < size.height; y += 36) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    for (final p in points.values) {
      canvas.drawCircle(p, 6, Paint()..color = t.pane);
      canvas.drawCircle(p, 4, Paint()..color = t.ink2);
    }
    final selected = points[active];
    if (selected != null) {
      canvas.drawCircle(selected, 14, Paint()..color = t.accentSoft);
      canvas.drawCircle(selected, 8, Paint()..color = t.pane);
      canvas.drawCircle(selected, 5.5, Paint()..color = t.accent);
    }
  }

  @override
  bool shouldRepaint(_Coordinates old) =>
      old.points != points || old.active != active || old.t != t;
}
