part of 'data_worker.dart';

typedef SkillInfo = ({
  String id,
  int version,
  String title,
  String whenToUse,
  String text,
  String status,
  bool writable,
  bool blocked,
  bool restorable,
});

final class ListBuiltinSkills extends DataRequest<List<SkillInfo>> {
  const ListBuiltinSkills();
  @override
  Future<List<SkillInfo>> _run(_Runtime r) async {
    final client = r.api;
    final items = await client.builtinSkills();
    if (client != r._api || r._closed) throw const StaleRevision();
    return [
      for (final item in items)
        (
          id: item['id']! as String,
          version: item['version']! as int,
          title: item['title']! as String,
          whenToUse: item['whenToUse']! as String,
          text: item['text']! as String,
          status: 'active',
          writable: false,
          blocked: false,
          restorable: false,
        ),
    ];
  }
}

const _editableSkillStates = {'active', 'disabled', 'draft'};

bool _personalSkill(_CollectionScope scope, PrismObject o, {bool write = false}) =>
    o is SkillObject &&
    !o.id.startsWith('prism:skill:') &&
    scope.allowed(o, write: write) &&
    scope.dao.policy.allows(o, write: write);

SkillInfo _skillInfo(_CollectionScope scope, PrismObject o, {bool historical = false}) {
  final status = stringValue(o.data['status']) ?? 'active';
  final writable =
      (_editableSkillStates.contains(status) || status == 'archived') &&
      _personalSkill(scope, o, write: true);
  final blocked = scope.active(o) && _inUse(scope, o.id);
  return (
    id: o.id,
    version: o.v,
    title: stringValue(o.data['title']) ?? '未命名',
    whenToUse: stringValue(o.data['whenToUse']) ?? '',
    text: stringValue(o.data['text']) ?? '',
    status: status,
    writable: writable && !historical,
    blocked: blocked,
    restorable: writable && _editableSkillStates.contains(status) && !blocked,
  );
}

final class ListSkills extends DataRequest<List<SkillInfo>> {
  const ListSkills();
  @override
  List<SkillInfo> _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    return [
      for (final o in scope.objects(['skill']))
        if (_personalSkill(scope, o)) _skillInfo(scope, o),
    ];
  }
}

final class SkillRevision extends DataRequest<SkillInfo> {
  const SkillRevision(this.current, this.version);
  final SourceRef current;
  final int version;
  @override
  Future<SkillInfo> _run(_Runtime r) async {
    final prior = (await _priorRevisions(r, current, version: version)).firstOrNull;
    final scope = _CollectionScope(r.dao);
    final now = scope.checked(current, installed: true);
    if (prior == null || !_personalSkill(scope, now) || !_personalSkill(scope, prior)) {
      throw const StaleRevision();
    }
    return _skillInfo(scope, prior, historical: true);
  }
}

void _checkSkillName(_CollectionScope scope, PrismObject next) {
  final name = next.title.trim().toLowerCase();
  if (scope
      .objects(['skill'])
      .any(
        (other) =>
            other.id != next.id && stringValue(other.data['title'])?.trim().toLowerCase() == name,
      )) {
    throw ArgumentError('已有同名技能');
  }
}

final class SaveSkill extends DataRequest<SourceRef> {
  const SaveSkill({required this.title, required this.whenToUse, required this.text, this.current});
  final String title, whenToUse, text;
  final SourceRef? current;

  @override
  SourceRef _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final old = current == null ? null : scope.checked(current!, write: true, installed: true);
    final fields = {
      'title': title.trim(),
      'whenToUse': whenToUse.trim(),
      'text': text.trim(),
      if (old == null) 'status': 'disabled',
    };
    if (fields.values.any((s) => s.isEmpty || s.contains('\u0000')) ||
        fields['title']!.length > 120 ||
        fields['whenToUse']!.length > 500 ||
        fields['text']!.length > 12000) {
      throw ArgumentError('请核对技能名称、使用场景和正文');
    }
    final next =
        old?.withData(fields) ??
        SkillObject({
          'id': PrismIds.operationId(),
          'type': 'skill',
          'v': 1,
          'created': DateTime.now().toUtc().toIso8601String(),
          'data': fields,
        });
    if (!_personalSkill(scope, next, write: true) ||
        !_editableSkillStates.contains(next.status ?? 'active')) {
      throw StateError('技能不可修改');
    }
    _checkSkillName(scope, next);
    _checkLifecycle(scope, next);
    return r.local.save([Edit('skill', fields, id: next.id, expected: old?.v ?? 0)]).single.ref;
  }
}

final class ArchiveSkill extends DataRequest<SourceRef> {
  const ArchiveSkill(this.current, {required this.archived});
  final SourceRef current;
  final bool archived;
  @override
  SourceRef _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final old = scope.checked(current, write: true, installed: true);
    if (!_personalSkill(scope, old, write: true) ||
        !(archived
            ? _editableSkillStates.contains(old.status ?? 'active')
            : old.status == 'archived')) {
      throw StateError('技能不可修改');
    }
    final patch = {'status': archived ? 'archived' : 'disabled'};
    _checkLifecycle(scope, old.withData(patch));
    return r.local.save([Edit('skill', patch, id: old.id, expected: old.v)]).single.ref;
  }
}
