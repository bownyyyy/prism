import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/view_definition.dart' show validId;
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

const objectLabels = {
  'record': '笔记',
  'question': '问题',
  'answer': '回答',
  'wiki': 'Wiki',
  'experience': '经历',
  'claim': '观点',
  'method': '办法',
  'understanding': '理解',
  'topic': '主题',
  'relation': '联系',
  'memory': '协作记忆',
  'artifact': '成果',
  'action': '日程',
  'direction': '长期方向',
  'reminder': '提醒',
  'stage': '阶段',
  'conversation': '对话',
  'message': '消息',
  'work': '任务',
  'control': '任务操作',
  'policy': '访问权限',
  'soul': '相处方式',
  'automation': '持续自动化',
  'collection': '集合',
  'entry': '条目',
  'view': '视图',
  'plugin': '插件',
  'tool': '工具',
  'skill': '技能',
  'schema': '资料类型',
  'preparation': '准备事项',
  'attachment': '附件',
  'delegation': '委托',
};
String objectLabel(String? type) => objectLabels[type] ?? '资料';

String objectTitle(PrismObject o) {
  if (o.title.trim().isNotEmpty) return o.title.trim();
  final line = String.fromCharCodes(o.text.trimLeft().runes.take(120)).split('\n').first.trim();
  return line.isEmpty ? objectLabel(o.type) : line;
}

const paperTypes = {
  'question',
  'answer',
  'wiki',
  'experience',
  'claim',
  'method',
  'understanding',
  'topic',
  'memory',
  'artifact',
  'direction',
  'stage',
  'attachment',
  'entry',
};

String? linkedPath(String type, String id, {String? conversationId}) => switch (type) {
  'action' => Uri(path: '/today', queryParameters: {'item': id}).toString(),
  'collection' => collectionPath(id),
  'topic' => topicPath(id),
  'view' => '/views/${Uri.encodeComponent(id)}',
  'plugin' || 'tool' || 'skill' || 'schema' => extensionPath(id),
  'conversation' => chatPath(id),
  'message' when validId(conversationId) => chatPath(conversationId!, message: id),
  'work' => taskPath(id),
  'policy' => '/assistant?tab=perms',
  'soul' || 'automation' => '/assistant?tab=soul',
  'record' => notePath(id),
  _ => paperTypes.contains(type) ? notePath(id) : null,
};

String? itemPath(PrismObject o) {
  if (o.type == 'artifact' && o.data['kind'] == 'note_proposal') {
    return o.status != 'dismissed' && validId(o.data['conversationId'])
        ? chatPath(o.data['conversationId']! as String)
        : null;
  }
  if (o.type == 'view' && validId(o.data['collectionId'])) {
    return collectionPath(o.data['collectionId']! as String, view: o.id);
  }
  if (o.type == 'artifact' && o.data['kind'] == 'view') {
    return validId(o.data['viewId']) ? linkedPath('view', o.data['viewId']! as String) : null;
  }
  return linkedPath(
    o.type,
    o.id,
    conversationId: o.type == 'message' ? o.data.string('conversationId') : null,
  );
}

VoidCallback? citationAction(BuildContext context, String id, CitedObject? source) {
  final path = source == null
      ? null
      : linkedPath(source.type, id, conversationId: source.conversationId);
  return path == null ? null : () => context.go(path);
}

final _choices = StateNotifierProvider.autoDispose
    .family<
      ProjectionReader<List<ObjectChoice>>,
      AsyncValue<List<ObjectChoice>>,
      ({String query, String? scope, String? exclude, int limit})
    >(
      (ref, k) => ProjectionReader(
        ref.watch(libraryProvider),
        () => FindChoices(k.query, scope: k.scope, exclude: k.exclude, limit: k.limit),
        {
          'policy',
          'record',
          'collection',
          'relation',
          'memory',
          'wiki',
          'question',
          'sync',
          'outbox',
        },
      ),
    );

Future<ObjectChoice?> chooseObject(BuildContext context, {String? scope, String? exclude}) =>
    sheetDialog<ObjectChoice>(context, _ObjectPicker(scope, exclude), width: 490);

class _ObjectPicker extends ConsumerStatefulWidget {
  const _ObjectPicker(this.scope, this.exclude);
  final String? scope, exclude;
  @override
  ConsumerState<_ObjectPicker> createState() => _ObjectPickerState();
}

class _ObjectPickerState extends ConsumerState<_ObjectPicker> {
  String _query = '';
  int _limit = 35;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final results = ref.watch(
      _choices((query: _query, scope: widget.scope, exclude: widget.exclude, limit: _limit)),
    );
    final rows = results.valueOrNull ?? [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          children: [
            Expanded(child: Text('选择${objectLabel(widget.scope)}', style: PrismTypography.section)),
            PrismIconButton(
              icon: PrismIcons.close,
              label: '关闭',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        Field(
          key: const ValueKey('object-search'),
          hint: '在本机查找…',
          autofocus: true,
          leading: PrismIcon(PrismIcons.search, color: t.ink3),
          onChanged: (s) => setState(() {
            _query = s;
            _limit = 35;
          }),
        ),
        if (results.hasError)
          label(failureText(results.error!), lines: null)
        else if (rows.isEmpty)
          label(results.isLoading ? '正在查找…' : '没有可选的资料', color: t.ink2)
        else
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * .42).clamp(146.0, 360.0),
            child: ListView.builder(
              primary: false,
              itemCount: rows.length + (rows.length == _limit ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == rows.length) {
                  return PrismButton(
                    label: '查看更多',
                    style: PrismButtonStyle.ghost,
                    onPressed: () => setState(() => _limit += 35),
                  );
                }
                final o = rows[i];
                return HoverTile(
                  key: ValueKey('pick-${o.ref.id}'),
                  onTap: () => Navigator.pop(context, o),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  child: Row(
                    spacing: 10,
                    children: [
                      label(objectLabel(o.type), color: t.ink2, size: PrismSize.caption),
                      Expanded(child: label(o.title, size: PrismSize.secondary, lines: 2)),
                      label('v${o.ref.v}', color: t.ink3, size: PrismSize.caption),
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
