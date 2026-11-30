import 'command_copy.dart';

/// 协议帧的纯函数解析，便于用 fixture 测试
///
/// 只解析我们实际用到的字段；字段缺失时返回空结果，调用方按空状态处理。

/// job/follow 的一帧 → 追加的输出文本（不是输出帧时返回空串）
String jobFrameText(Map<String, dynamic> frame) {
  if (frame['type']?.toString() != 'output') return '';
  final chunks = frame['chunks'];
  if (chunks is! List) return '';
  final buf = StringBuffer();
  for (final c in chunks) {
    if (c is! Map) continue;
    final text = c['text']?.toString() ?? c['data']?.toString() ?? '';
    if (text.isNotEmpty) buf.write(text);
  }
  return buf.toString();
}

/// workspace/follow 的基线帧 → 工作区路径列表
List<({String id, String path})> workspacePaths(Map<String, dynamic> frame) {
  final value = frame['value'];
  final items = value is Map ? value['items'] : null;
  if (items is! List) return const [];
  final out = <({String id, String path})>[];
  for (final it in items) {
    if (it is! Map) continue;
    final id = it['id']?.toString() ?? '';
    if (id.isEmpty) continue;
    final path = it['path']?.toString() ?? it['cwd']?.toString() ?? '';
    out.add((id: id, path: path));
  }
  return out;
}

/// 命令结果的中文映射；认不出时返回 null
String? commandCopyFor(String? name, String? text) =>
    commandResultCopy(name, text);

/// 从助手正文里取 markdown 图片路径（生成图常用 ![](generated/xxx.png)）
List<String> markdownImagePaths(String text) {
  final out = <String>[];
  for (final m in RegExp(r'!\[[^\]]*\]\(([^)\s]+)\)').allMatches(text)) {
    final p = m.group(1)!.trim();
    if (p.isNotEmpty && !out.contains(p)) out.add(p);
  }
  return out;
}

/// 去掉 markdown 图片语法，正文里不再显示链接
String stripMarkdownImages(String text) =>
    text.replaceAll(RegExp(r'!\[[^\]]*\]\(([^)\s]+)\)'), '').trim();
