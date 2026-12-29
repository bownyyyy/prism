import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/collections/controller.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class DialogHeading extends StatelessWidget {
  const DialogHeading(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(text, style: PrismTypography.section)),
      PrismIconButton(icon: PrismIcons.close, label: '关闭', onPressed: () => Navigator.pop(context)),
    ],
  );
}

class ChoiceButton extends StatelessWidget {
  const ChoiceButton(this.text, {super.key, required this.onTap, this.hint});
  final String text;
  final String? hint;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => HoverTile(
    hint: hint,
    touch: true,
    onTap: onTap,
    fill: context.prism.subtle,
    stroke: context.prism.line,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    child: Row(
      spacing: 8,
      children: [
        Expanded(child: label(text, lines: 2, size: PrismSize.secondary)),
        if (onTap != null) PrismIcon(PrismIcons.chevronDown, color: context.prism.ink2, size: 14),
      ],
    ),
  );
}

Future<T?> chooseValue<T extends Object>(
  BuildContext context,
  String title,
  Map<T, String> items, {
  T? selected,
}) => sheetDialog<T>(
  context,
  Builder(
    builder: (c) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        DialogHeading(title),
        for (final item in items.entries)
          HoverTile(
            key: ValueKey('option-${item.key}'),
            active: item.key == selected,
            touch: true,
            onTap: () => Navigator.pop(c, item.key),
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: label(
                    item.value,
                    size: PrismSize.secondary,
                    lines: null,
                    medium: item.key == selected,
                  ),
                ),
                if (item.key == selected)
                  PrismIcon(PrismIcons.check, color: c.prism.ink1, size: 14),
              ],
            ),
          ),
      ],
    ),
  ),
  width: 388,
);

Future<ObjectChoice?> pickReference(BuildContext context, {String? type, String? exclude}) =>
    sheetDialog<ObjectChoice>(context, _ReferencePicker(type, exclude), width: 488);

class _ReferencePicker extends ConsumerStatefulWidget {
  const _ReferencePicker(this.type, this.exclude);
  final String? type, exclude;
  @override
  ConsumerState<_ReferencePicker> createState() => _ReferencePickerState();
}

class _ReferencePickerState extends ConsumerState<_ReferencePicker> {
  String query = '';
  int limit = 36;
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(
      choiceProvider((query: query, type: widget.type, exclude: widget.exclude, limit: limit)),
    );
    final items = state.valueOrNull ?? [];
    final t = context.prism;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        DialogHeading('选择${objectLabel(widget.type)}'),
        Field(
          key: const ValueKey('reference-search'),
          hint: '按名称查找…',
          autofocus: !context.handset,
          onChanged: (s) => setState(() {
            query = s;
            limit = 36;
          }),
          leading: const PrismIcon(PrismIcons.search),
        ),
        if (items.isEmpty)
          label(
            state.isLoading
                ? '正在查找…'
                : state.hasError
                ? failureText(state.error!)
                : '没有可选的资料',
            color: t.ink2,
            lines: null,
          )
        else
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * .44).clamp(140, 370),
            child: ListView.builder(
              primary: false,
              itemCount: items.length + (items.length == limit ? 1 : 0),
              itemBuilder: (c, i) {
                if (i == items.length) {
                  return PrismButton(
                    label: '查看更多',
                    style: PrismButtonStyle.ghost,
                    onPressed: () => setState(() => limit += 36),
                  );
                }
                final o = items[i];
                return HoverTile(
                  key: ValueKey('reference-${o.ref.id}'),
                  touch: true,
                  onTap: () => Navigator.pop(context, o),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: label(o.title, lines: 2, size: PrismSize.secondary, medium: true),
                      ),
                      label(objectLabel(o.type), color: t.ink2, size: PrismSize.caption),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class InlineNotice extends StatelessWidget {
  const InlineNotice(this.text, {super.key, this.action});
  final String text;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
    decoration: context.surface(fill: context.prism.subtle),
    child: Wrap(
      spacing: 12,
      runSpacing: 7,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        label(text, color: context.prism.ink2, lines: null, height: 1.6),
        ?action,
      ],
    ),
  );
}

class LabeledField extends StatelessWidget {
  const LabeledField(this.title, this.child, {super.key});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      label(title, lines: null, color: context.prism.ink2, medium: true),
      child,
    ],
  );
}
