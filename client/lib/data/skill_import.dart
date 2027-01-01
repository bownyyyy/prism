import 'package:yaml/yaml.dart';

typedef SkillDraft = ({String title, String whenToUse, String text});

SkillDraft parseSkillMarkdown(String source) {
  if (source.length > 1024 * 1024 || source.contains('\u0000')) {
    throw const FormatException('请选择 1 MB 以内的 Markdown 文本。');
  }
  var text = source.replaceFirst(RegExp('^\ufeff'), '').replaceAll('\r\n', '\n').trim();
  String title = '', whenToUse = '';
  final fence = RegExp(r'^---[ \t]*$', multiLine: true);
  final start = fence.matchAsPrefix(text);
  if (start != null) {
    final end = fence.allMatches(text, start.end).firstOrNull;
    if (end == null || end.start > 16384) {
      throw const FormatException('请检查文件开头的两行 --- 和中间的技能说明。');
    }
    final Object? meta;
    try {
      meta = loadYaml(text.substring(start.end, end.start));
    } on YamlException {
      throw const FormatException('技能说明格式有误，请检查名称和描述的缩进。');
    }
    if (meta is! YamlMap ||
        meta['name'] != null && meta['name'] is! String ||
        meta['description'] != null && meta['description'] is! String) {
      throw const FormatException('请用文字填写 name 和 description。');
    }
    title = (meta['name'] as String? ?? '').trim();
    whenToUse = (meta['description'] as String? ?? '').trim();
    text = text.substring(end.end).trim();
  }
  if (text.isEmpty) throw const FormatException('请补充技能正文。');
  if (title.isEmpty) title = RegExp(r'^#\s+([^\n]+)').firstMatch(text)?[1]?.trim() ?? '';
  return (title: title, whenToUse: whenToUse, text: text);
}
