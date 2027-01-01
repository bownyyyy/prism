part of 'data_worker.dart';

final class ListBuiltinSkills extends DataRequest<List<SkillInfo>> {
  const ListBuiltinSkills();
  @override
  Future<List<SkillInfo>> _run(_Runtime r) async {
    final client = r.api;
    final items = await client.builtinSkills();
    if (client != r._api || r._closed) throw const StaleRevision();
    return items;
  }
}

const _editableSkillStates = {'active', 'disabled', 'draft'};

bool _personalSkill(_CollectionScope scope, PrismObject o, {bool write = false}) =>
    o is SkillObject &&
    !o.id.startsWith('prism:skill:') &&
    scope.allowed(o, write: write) &&
    scope.dao.policy.allows(o, write: write);

SkillInfo _skillInfo(
  _CollectionScope scope,
  PrismObject o, {
  required bool blocked,
  bool historical = false,
}) {
  final status = stringValue(o.data['status']) ?? 'active';
  final writable =
      (_editableSkillStates.contains(status) || status == 'archived') &&
      _personalSkill(scope, o, write: true);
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
    late final dependencies = {
      for (final extension in scope.objects(extensionKinds))
        if (scope.active(extension)) ..._depends(extension),
    };
    return [
      for (final o in scope.objects(['skill']))
        if (_personalSkill(scope, o)) _skillInfo(scope, o, blocked: dependencies.contains(o.id)),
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
    return _skillInfo(scope, prior, historical: true, blocked: _inUse(scope, now.id));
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
  const SaveSkill({
    required this.title,
    required this.whenToUse,
    required this.text,
    this.current,
    this.imported = false,
  });
  final String title, whenToUse, text;
  final bool imported;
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
    final data = <String, Object?>{...fields, if (old == null && imported) 'imported': true};
    final next =
        old?.withData(data) ??
        SkillObject({
          'id': PrismIds.operationId(),
          'type': 'skill',
          'v': 1,
          'created': DateTime.now().toUtc().toIso8601String(),
          'data': data,
        });
    if (!_personalSkill(scope, next, write: true) ||
        !_editableSkillStates.contains(next.status ?? 'active')) {
      throw StateError('技能不可修改');
    }
    _checkLifecycle(scope, next);
    return r.local.save([Edit('skill', data, id: next.id, expected: old?.v ?? 0)]).single.ref;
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
    final allowed = archived
        ? _editableSkillStates.contains(old.status ?? 'active')
        : old.status == 'archived';
    if (!allowed || !_personalSkill(scope, old, write: true)) {
      throw StateError('技能不可修改');
    }
    final patch = {'status': archived ? 'archived' : 'disabled'};
    _checkLifecycle(scope, old.withData(patch));
    return r.local.save([Edit('skill', patch, id: old.id, expected: old.v)]).single.ref;
  }
}
