import 'chat_controller.dart';

/// 从消息 content 块里取纯文本
String partsText(Object? content) {
  if (content is! List) return '';
  final buf = StringBuffer();
  for (final part in content) {
    if (part is Map && part['type']?.toString() == 'text') {
      buf.write(part['text']?.toString() ?? '');
    }
  }
  return buf.toString().trim();
}

/// 从消息 content 块里取指定类型（如 reasoning）的文本
String partsTextOfType(Object? content, String type) {
  if (content is! List) return '';
  final buf = StringBuffer();
  for (final part in content) {
    if (part is Map && part['type']?.toString() == type) {
      buf.write(part['text']?.toString() ?? '');
    }
  }
  return buf.toString().trim();
}

/// 解析 todo/write 事件里的待办列表
List<TodoItemLite> parseTodos(Object? raw) {
  if (raw is! List) return const [];
  final out = <TodoItemLite>[];
  for (final t in raw) {
    if (t is! Map) continue;
    final content = t['content']?.toString() ?? '';
    if (content.isEmpty) continue;
    out.add(
      TodoItemLite(
        content: content,
        status: t['status']?.toString() ?? 'pending',
      ),
    );
  }
  return out;
}

/// 解析 session/modelCatalog 的返回：供应商分组 → 扁平模型列表
List<ModelOption> parseModelCatalog(Map<String, dynamic> raw) {
  final groups = (raw['groups'] as List?) ?? const [];
  final out = <ModelOption>[];
  for (final g in groups) {
    if (g is! Map) continue;
    final provider = g['id']?.toString() ?? '';
    final providerName = g['name']?.toString() ?? provider;
    final models = (g['models'] as List?) ?? const [];
    for (final m in models) {
      if (m is! Map) continue;
      final efforts = <ModelEffort>[];
      var defaultEffort = '';
      final reasoning = m['reasoning'];
      if (reasoning is Map) {
        defaultEffort = reasoning['defaultEffort']?.toString() ?? '';
        for (final e in (reasoning['efforts'] as List?) ?? const []) {
          if (e is Map) {
            efforts.add(
              ModelEffort(
                id: e['id']?.toString() ?? '',
                name: e['name']?.toString() ?? '',
              ),
            );
          }
        }
      }
      out.add(
        ModelOption(
          provider: provider,
          providerName: providerName,
          model: m['id']?.toString() ?? '',
          name: m['name']?.toString() ?? m['id']?.toString() ?? '',
          description: m['description']?.toString() ?? '',
          efforts: efforts,
          defaultEffort: defaultEffort,
        ),
      );
    }
  }
  return out;
}
