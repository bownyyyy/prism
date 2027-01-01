import 'package:flutter/widgets.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// The source icons use a 24 unit SVG view box. Keep the stroke in those units
/// so the auxiliary rendition has precisely the same proportions.
enum PrismIcons {
  sidebar,
  search,
  today,
  notes,
  graph,
  assistant,
  settings,
  check,
  microphone,
  attachment,
  lock,
  arrowUp,
  arrowLeft,
  arrowRight,
  chevronRight,
  chevronDown,
  close,
  plus,
  minus,
  expand,
  history,
  calendar,
  edit,
  more,
  moon,
  refresh,
  undo,
  file,
  trash,
  pin,
  copy,
  share,
  archive,
  folder,
  sparkles,
  list,
  table,
  gallery,
  timeline,
  sort,
  selectAll,
  unchecked,
  radio,
  radioSelected,
  duplicate,
  restore,
}

class PrismIcon extends StatelessWidget {
  const PrismIcon(this.icon, {super.key, this.size = regular, this.color, this.semanticLabel});

  static const double regular = 16;
  static const double small = 13.5;
  static const double strokeWidth = 1.65;
  final PrismIcons icon;
  final double size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    image: semanticLabel != null,
    child: CustomPaint(
      size: Size.square(size),
      painter: _LinePainter(icon, color ?? context.prism.ink2),
    ),
  );
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.icon, this.color);
  final PrismIcons icon;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = PrismIcon.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final p = Path();
    void line(double x, double y, double x2, double y2) {
      p
        ..moveTo(x, y)
        ..lineTo(x2, y2);
    }

    void circle(double x, double y, double radius) =>
        canvas.drawCircle(Offset(x, y), radius, stroke);
    void box(double x, double y, double w, double h, double r) => canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
      stroke,
    );
    switch (icon) {
      case PrismIcons.sidebar:
        box(3.5, 4.5, 17, 15, 2.5);
        line(9.5, 4.5, 9.5, 19.5);
      case PrismIcons.search:
        circle(11, 11, 6.5);
        line(16, 16, 20, 20);
      case PrismIcons.today:
        circle(12, 12, 4);
        line(12, 3, 12, 5);
        line(12, 19, 12, 21);
        line(3, 12, 5, 12);
        line(19, 12, 21, 12);
        line(5.6, 5.6, 7, 7);
        line(17, 17, 18.4, 18.4);
        line(5.6, 18.4, 7, 17);
        line(17, 7, 18.4, 5.6);
      case PrismIcons.notes:
        p
          ..moveTo(12, 6.5)
          ..cubicTo(10, 5, 7, 4.5, 3.5, 4.8)
          ..lineTo(3.5, 18.2)
          ..cubicTo(7, 17.9, 10, 18.4, 12, 20)
          ..cubicTo(14, 18.4, 17, 17.9, 20.5, 18.2)
          ..lineTo(20.5, 4.8)
          ..cubicTo(17, 4.5, 14, 5, 12, 6.5)
          ..close();
        line(12, 6.5, 12, 20);
      case PrismIcons.graph:
        circle(12, 12, 3);
        circle(5.5, 6.5, 2);
        circle(18.5, 7.5, 2);
        circle(7, 18.5, 2);
        line(7.2, 7.8, 9.8, 10);
        line(16.8, 8.6, 14.5, 10.4);
        line(8.5, 17, 10.5, 14.5);
      case PrismIcons.assistant:
        p
          ..moveTo(4, 20.5)
          ..lineTo(5.2, 16)
          ..quadraticBezierTo(3, 14, 3, 11.5)
          ..cubicTo(3, 1, 21, 1, 21, 11.5)
          ..quadraticBezierTo(21, 20, 10, 19)
          ..close();
        line(8.5, 11.5, 15.5, 11.5);
      case PrismIcons.settings:
        line(4, 7, 13, 7);
        line(17, 7, 20, 7);
        line(4, 17, 7, 17);
        line(11, 17, 20, 17);
        circle(15, 7, 2);
        circle(9, 17, 2);
      case PrismIcons.check:
        p
          ..moveTo(5, 12.5)
          ..lineTo(9.5, 17)
          ..lineTo(19, 7.5);
      case PrismIcons.microphone:
        box(9, 3, 6, 11, 3);
        p
          ..moveTo(5.5, 11.5)
          ..arcToPoint(
            const Offset(18.5, 11.5),
            radius: const Radius.circular(6.5),
            clockwise: false,
          );
        line(12, 18, 12, 21);
      case PrismIcons.attachment:
        p
          ..moveTo(21, 11.5)
          ..lineTo(12.2, 20.3)
          ..arcToPoint(const Offset(5.1, 13.2), radius: const Radius.circular(5))
          ..lineTo(14.3, 4)
          ..arcToPoint(const Offset(19, 8.7), radius: const Radius.circular(3.3))
          ..lineTo(9.8, 17.9)
          ..arcToPoint(const Offset(7.4, 15.5), radius: const Radius.circular(1.7))
          ..lineTo(15.6, 7.3);
      case PrismIcons.lock:
        box(5, 11, 14, 9, 2);
        p
          ..moveTo(8, 11)
          ..lineTo(8, 8)
          ..arcToPoint(const Offset(16, 8), radius: const Radius.circular(4))
          ..lineTo(16, 11);
      case PrismIcons.arrowUp:
        line(12, 20, 12, 4);
        p
          ..moveTo(5, 11)
          ..lineTo(12, 4)
          ..lineTo(19, 11);
      case PrismIcons.arrowLeft:
        line(20, 12, 4, 12);
        p
          ..moveTo(11, 5)
          ..lineTo(4, 12)
          ..lineTo(11, 19);
      case PrismIcons.arrowRight:
        line(4, 12, 20, 12);
        p
          ..moveTo(13, 5)
          ..lineTo(20, 12)
          ..lineTo(13, 19);
      case PrismIcons.chevronRight:
        p
          ..moveTo(9, 6)
          ..lineTo(15, 12)
          ..lineTo(9, 18);
      case PrismIcons.chevronDown:
        p
          ..moveTo(6, 9)
          ..lineTo(12, 15)
          ..lineTo(18, 9);
      case PrismIcons.close:
        line(5, 5, 19, 19);
        line(19, 5, 5, 19);
      case PrismIcons.plus:
        line(4, 12, 20, 12);
        line(12, 4, 12, 20);
      case PrismIcons.minus:
        line(4, 12, 20, 12);
      case PrismIcons.expand:
        box(4, 4, 16, 16, 2);
      case PrismIcons.history:
        circle(12, 12, 8.5);
        p
          ..moveTo(12, 7)
          ..lineTo(12, 12)
          ..lineTo(15.5, 14);
      case PrismIcons.calendar:
        box(3.5, 5, 17, 15.5, 2.5);
        line(3.5, 10, 20.5, 10);
        line(8, 3, 8, 7);
        line(16, 3, 16, 7);
      case PrismIcons.edit:
        p
          ..moveTo(4, 20)
          ..lineTo(5, 15.5)
          ..lineTo(16.5, 4)
          ..arcToPoint(const Offset(20, 7.5), radius: const Radius.circular(2.5))
          ..lineTo(8.5, 19)
          ..close();
        line(14.5, 6, 18, 9.5);
      case PrismIcons.more:
        for (final x in [5.0, 12.0, 19.0]) {
          canvas.drawCircle(Offset(x, 12), 1.35, Paint()..color = color);
        }
      case PrismIcons.moon:
        p
          ..moveTo(10, 3.5)
          ..arcToPoint(const Offset(20.5, 14), radius: const Radius.circular(8.5), clockwise: false)
          ..arcToPoint(const Offset(10, 3.5), radius: const Radius.circular(9), largeArc: true)
          ..close();
      case PrismIcons.refresh:
        p
          ..moveTo(20, 5)
          ..lineTo(20, 10)
          ..lineTo(15, 10)
          ..moveTo(20, 10)
          ..arcToPoint(
            const Offset(20, 15),
            radius: const Radius.circular(8.5),
            clockwise: false,
            largeArc: true,
          );
      case PrismIcons.undo:
        p
          ..moveTo(9, 5)
          ..lineTo(4, 10)
          ..lineTo(9, 15)
          ..moveTo(4, 10)
          ..lineTo(14, 10)
          ..quadraticBezierTo(20, 10, 20, 16)
          ..lineTo(20, 19);
      case PrismIcons.file:
        p
          ..moveTo(5, 3)
          ..lineTo(14, 3)
          ..lineTo(19, 8)
          ..lineTo(19, 21)
          ..lineTo(5, 21)
          ..close()
          ..moveTo(14, 3)
          ..lineTo(14, 8)
          ..lineTo(19, 8);
        line(9, 13, 15, 13);
        line(9, 16.5, 13, 16.5);
      case PrismIcons.trash:
        line(3.5, 6.5, 20.5, 6.5);
        p
          ..moveTo(8.5, 6.5)
          ..lineTo(9.5, 3.5)
          ..lineTo(14.5, 3.5)
          ..lineTo(15.5, 6.5)
          ..moveTo(5.5, 6.5)
          ..lineTo(6.4, 18.7)
          ..quadraticBezierTo(6.5, 20.5, 8.5, 20.5)
          ..lineTo(15.5, 20.5)
          ..quadraticBezierTo(17.5, 20.5, 17.6, 18.7)
          ..lineTo(18.5, 6.5);
        line(10, 10.5, 10.3, 16.5);
        line(14, 10.5, 13.7, 16.5);
      case PrismIcons.pin:
        p
          ..moveTo(13.5, 3)
          ..lineTo(21, 10.5)
          ..lineTo(18.2, 11.2)
          ..lineTo(14, 15.4)
          ..quadraticBezierTo(14.5, 18, 12.6, 20)
          ..lineTo(4, 11.4)
          ..quadraticBezierTo(6, 9.5, 8.6, 10)
          ..lineTo(12.8, 5.8)
          ..close();
        line(8.3, 15.7, 3.5, 20.5);
      case PrismIcons.copy:
      case PrismIcons.duplicate:
        box(8, 8, 12.5, 13, 2.4);
        p
          ..moveTo(5, 16)
          ..quadraticBezierTo(3.5, 15.8, 3.5, 14)
          ..lineTo(3.5, 5.5)
          ..quadraticBezierTo(3.5, 3, 6, 3)
          ..lineTo(14, 3)
          ..quadraticBezierTo(16, 3, 16, 5);
        if (icon == PrismIcons.duplicate) {
          line(11.5, 14.5, 17, 14.5);
          line(14.25, 11.75, 14.25, 17.25);
        }
      case PrismIcons.share:
        p
          ..moveTo(7.5, 8)
          ..lineTo(12, 3.5)
          ..lineTo(16.5, 8)
          ..moveTo(12, 3.5)
          ..lineTo(12, 14.5)
          ..moveTo(5, 11.5)
          ..lineTo(5, 18)
          ..quadraticBezierTo(5, 20.5, 7.5, 20.5)
          ..lineTo(16.5, 20.5)
          ..quadraticBezierTo(19, 20.5, 19, 18)
          ..lineTo(19, 11.5);
      case PrismIcons.archive:
        box(3, 4, 18, 4.5, 1.5);
        p
          ..moveTo(4.5, 8.5)
          ..lineTo(4.5, 18)
          ..quadraticBezierTo(4.5, 20, 6.5, 20)
          ..lineTo(17.5, 20)
          ..quadraticBezierTo(19.5, 20, 19.5, 18)
          ..lineTo(19.5, 8.5);
        line(9.5, 12.5, 14.5, 12.5);
      case PrismIcons.folder:
        p
          ..moveTo(3, 7)
          ..quadraticBezierTo(3, 4.5, 5.5, 4.5)
          ..lineTo(9.5, 4.5)
          ..lineTo(12, 7)
          ..lineTo(18.5, 7)
          ..quadraticBezierTo(21, 7, 21, 9.5)
          ..lineTo(21, 17)
          ..quadraticBezierTo(21, 19.5, 18.5, 19.5)
          ..lineTo(5.5, 19.5)
          ..quadraticBezierTo(3, 19.5, 3, 17)
          ..close();
        line(3, 10, 21, 10);
      case PrismIcons.sparkles:
        p
          ..moveTo(10, 5)
          ..quadraticBezierTo(10.9, 12, 17, 13)
          ..quadraticBezierTo(10.9, 14, 10, 21)
          ..quadraticBezierTo(9.1, 14, 3, 13)
          ..quadraticBezierTo(9.1, 12, 10, 5)
          ..close();
        line(17.5, 3, 17.5, 9);
        line(14.5, 6, 20.5, 6);
        line(18.5, 16.5, 18.5, 20.5);
        line(16.5, 18.5, 20.5, 18.5);
      case PrismIcons.list:
        for (final y in [6.0, 12.0, 18.0]) {
          line(4, y, 5, y);
          line(9, y, 20, y);
        }
      case PrismIcons.table:
        box(3, 4, 18, 16, 2);
        line(3, 9, 21, 9);
        line(3, 14.5, 21, 14.5);
        line(10, 9, 10, 20);
      case PrismIcons.gallery:
        for (final x in [3.0, 14.0]) {
          box(x, 3, 7, 7, 1.5);
          box(x, 14, 7, 7, 1.5);
        }
      case PrismIcons.timeline:
        line(6, 7, 6, 10);
        line(6, 14, 6, 17);
        for (final y in [5.0, 12.0, 19.0]) {
          circle(6, y, 1.9);
          line(11, y, y == 12 ? 17 : 20, y);
        }
      case PrismIcons.sort:
        line(3.5, 5.5, 14, 5.5);
        line(3.5, 11, 11.5, 11);
        line(3.5, 16.5, 8.5, 16.5);
        line(17, 9, 17, 20);
        p
          ..moveTo(13, 16)
          ..lineTo(17, 20)
          ..lineTo(21, 16);
      case PrismIcons.selectAll:
        box(3.5, 3.5, 17, 17, 3);
        p
          ..moveTo(7.5, 12)
          ..lineTo(10.7, 15.2)
          ..lineTo(16.8, 9);
      case PrismIcons.unchecked:
        box(3.5, 3.5, 17, 17, 3);
      case PrismIcons.radio:
      case PrismIcons.radioSelected:
        circle(12, 12, 8.5);
        if (icon == PrismIcons.radioSelected) {
          canvas.drawCircle(const Offset(12, 12), 4.5, Paint()..color = color);
        }
      case PrismIcons.restore:
        p
          ..moveTo(3.5, 4.5)
          ..lineTo(3.5, 10)
          ..lineTo(9, 10)
          ..moveTo(3.5, 10)
          ..arcToPoint(const Offset(4, 15.5), radius: const Radius.circular(8.6), largeArc: true)
          ..moveTo(12, 7.5)
          ..lineTo(12, 12.5)
          ..lineTo(15.5, 14.5);
    }
    canvas.drawPath(p, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LinePainter oldDelegate) =>
      oldDelegate.icon != icon || oldDelegate.color != color;
}

class PrismLogo extends StatelessWidget {
  const PrismLogo({super.key, this.width = 16});
  final double width;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return CustomPaint(size: Size(width, width * 26 / 28), painter: _LogoPainter(t.ink1, t.dlGold));
  }
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.ink, this.gold);
  final Color ink;
  final Color gold;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 28, size.height / 26);
    Path face(double x) => Path()
      ..moveTo(14, 1)
      ..lineTo(27, 25)
      ..lineTo(x, 25)
      ..close();
    canvas.drawPath(face(1), Paint()..color = ink);
    canvas.drawPath(face(17), Paint()..color = gold);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) =>
      oldDelegate.ink != ink || oldDelegate.gold != gold;
}

class PrismWordmark extends StatelessWidget {
  const PrismWordmark({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      PrismLogo(width: compact ? 14 : 16),
      SizedBox(width: compact ? 6 : 8),
      Text(
        'Prism',
        style: (compact ? PrismTypography.mobileBrand : PrismTypography.brand).copyWith(
          color: context.prism.ink1,
        ),
      ),
    ],
  );
}
