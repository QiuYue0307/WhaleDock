import 'dart:convert';

import 'chat_parse.dart';

/// 事件 → 气泡的纯解析：不碰控制器状态，便于单测
///
/// 只负责从引擎帧里取出「要展示什么」，是否去重、放到哪由控制器决定。
class UserEcho {
  /// time-context / system 这类不该出现在对话里的来源
  final String skipKind;

  /// 引擎带回的 rpcId：与本地乐观气泡的 requestId 对账
  final String rpcId;

  final String text;
  final bool hasImage;

  const UserEcho({
    required this.skipKind,
    required this.rpcId,
    required this.text,
    required this.hasImage,
  });

  bool get skip => skipKind.isNotEmpty;
}

UserEcho parseUserEcho(Map<String, dynamic> data) {
  final source = data['source'];
  final kind = source is Map ? (source['kind']?.toString() ?? '') : '';
  final rpc = source is Map ? (source['rpcId']?.toString() ?? '') : '';
  final content = data['content'];
  var text = partsText(content);
  final hasImage =
      content is List &&
      content.any((p) => p is Map && p['type']?.toString() == 'image');

  // 自动化/定时任务：只展示真正的用户指令，隐藏 SCHEDULE REMINDER 信封。
  if (text.trimLeft().startsWith('[SCHEDULE REMINDER]')) {
    final m = RegExp(r'reminder_prompt_json:\s*("(?:\\.|[^"\\])*")')
        .firstMatch(text);
    if (m != null) {
      try {
        final v = jsonDecode(m.group(1)!);
        if (v is String) text = v;
      } catch (_) {}
    }
  }

  // 系统注入内容不是用户消息：system-reminder、goal_round、技能目录。
  final trimmed = text.trimLeft();
  final injected = trimmed.startsWith('<system-reminder>') ||
      trimmed.startsWith('<goal_round>') ||
      trimmed.contains('<available_skills>') ||
      trimmed.startsWith('[SCHEDULE REMINDER]') && text.isEmpty;

  return UserEcho(
    skipKind: kind == 'time-context' || kind == 'system'
        ? kind
        : (injected ? 'injected' : ''),
    rpcId: rpc,
    text: text,
    hasImage: hasImage,
  );
}

/// 助手消息：历史记录里的内容与流式片段都从同一处取
class AssistantEcho {
  final String text;
  final String reasoning;
  final int? inputTokens;
  final int? outputTokens;

  const AssistantEcho({
    required this.text,
    required this.reasoning,
    this.inputTokens,
    this.outputTokens,
  });

  bool get empty => text.isEmpty && reasoning.isEmpty;
}

AssistantEcho parseAssistantEcho(Map<String, dynamic> data) {
  int? inTok;
  int? outTok;
  final usage = data['usage'];
  if (usage is Map) {
    inTok = (usage['inputTokens'] as num?)?.toInt();
    outTok = (usage['outputTokens'] as num?)?.toInt();
  }
  var text = '';
  var reasoning = '';
  final message = data['message'];
  if (message is Map) {
    text = partsText(message['content']);
    reasoning = partsTextOfType(message['content'], 'reasoning');
  }
  if (text.isEmpty) {
    final stream = data['stream'];
    if (stream is List) {
      final buf = StringBuffer();
      for (final item in stream) {
        if (item is! Map) continue;
        if (item['type']?.toString() == 'text-chunks') {
          final texts = item['texts'];
          if (texts is List) {
            for (final t in texts) {
              buf.write(t);
            }
          }
          continue;
        }
        final chunk = item['chunk'];
        if (chunk is Map && chunk['type']?.toString() == 'text-delta') {
          buf.write(chunk['text']?.toString() ?? '');
        }
      }
      text = buf.toString();
    }
  }
  return AssistantEcho(
    text: text,
    reasoning: reasoning,
    inputTokens: inTok,
    outputTokens: outTok,
  );
}
