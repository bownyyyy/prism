import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show MaterialLocalizations;
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_layout.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// The wheels support touch and desktop pointers without the Material icon font.
class PrismDateTimePicker extends StatefulWidget {
  const PrismDateTimePicker({super.key, required this.initial, this.time = false});
  final DateTime initial;
  final bool time;
  @override
  State<PrismDateTimePicker> createState() => _PrismDateTimePickerState();
}

class _PrismDateTimePickerState extends State<PrismDateTimePicker> {
  late DateTime selected = widget.initial;
  @override
  Widget build(BuildContext sheet) {
    final time = widget.time;
    final mode = time ? CupertinoDatePickerMode.time : CupertinoDatePickerMode.date;
    final t = sheet.prism;
    final strings = MaterialLocalizations.of(sheet);
    final compact = sheet.scale > 1.45 && sheet.screenWidth < 390;

    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Row(
          children: [
            PrismButton(
              label: strings.cancelButtonLabel,
              onPressed: () => Navigator.pop(sheet),
              style: PrismButtonStyle.ghost,
            ),
            Expanded(
              child: Text(
                time ? (compact ? '时间' : '选择时间') : (compact ? '日期' : '选择日期'),
                textAlign: TextAlign.center,
                style: PrismTypography.cardTitle.copyWith(color: t.ink1),
              ),
            ),
            PrismButton(
              label: strings.okButtonLabel,
              onPressed: () => Navigator.pop(sheet, selected),
            ),
          ],
        ),
        SizedBox(
          height: 216,
          child: CupertinoTheme(
            data: CupertinoThemeData(
              brightness: t.brightness,
              primaryColor: t.accent,
              textTheme: CupertinoTextThemeData(
                dateTimePickerTextStyle: PrismTypography.metric(
                  PrismSize.section.sp,
                  color: t.ink1,
                ),
              ),
            ),
            child: CupertinoDatePicker(
              mode: mode,
              initialDateTime: widget.initial,
              maximumYear: 9999,
              use24hFormat: true,
              showTimeSeparator: time,
              itemExtent: 40,
              backgroundColor: t.elevated,
              selectionOverlayBuilder: (context, {required selectedIndex, required columnCount}) =>
                  CupertinoPickerDefaultSelectionOverlay(
                    background: t.accentSoft,
                    capStartEdge: selectedIndex == 0,
                    capEndEdge: selectedIndex == columnCount - 1,
                  ),
              onDateTimeChanged: (value) => selected = value,
            ),
          ),
        ),
      ],
    );
  }
}
