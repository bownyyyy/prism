import 'package:prism_client/domain/skill_import.dart';
import 'package:test/test.dart';

void main() {
  test('SKILL.md imports only the name, trigger and literal body', () {
    final draft = parseSkillMarkdown(
      '\ufeff---\r\nname: weekly-review\r\ndescription: >-\r\n  周末\r\n  做复盘\r\n'
      'status: active\r\nallowed-tools: shell\r\nid: prism:skill:record-design\r\n---\r\n'
      '记录「已完成」\r\n---\r\n<script>example</script>',
    );
    expect(draft.title, 'weekly-review');
    expect(draft.whenToUse, '周末 做复盘');
    expect(draft.text, '记录「已完成」\n---\n<script>example</script>');
  });

  test('plain pasted Markdown stays editable', () {
    expect(parseSkillMarkdown('# 健身\n练了什么就记录什么'), (
      title: '健身',
      whenToUse: '',
      text: '# 健身\n练了什么就记录什么',
    ));
    expect(parseSkillMarkdown('写下原文。').text, '写下原文。');
  });

  test('empty, malformed and non-text skills are rejected', () {
    for (final bad in [
      '',
      '---\nname: x',
      '---\nname: [x]\n---\n正文',
      '---\ndescription: [\n---\n正文',
      '---\nname: x\n---\n ',
      '\x00binary',
      'x' * 1048577,
    ]) {
      expect(() => parseSkillMarkdown(bad), throwsFormatException);
    }
  });
}
