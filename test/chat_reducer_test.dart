import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/chat/chat_reducer.dart';

void main() {
  test('用户回显：带 rpcId 与图片', () {
    final e = parseUserEcho({
      'id': 'm1',
      'source': {'kind': 'user', 'rpcId': 'wd-1'},
      'content': [
        {'type': 'text', 'text': '看图'},
        {'type': 'image', 'data': 'xx'},
      ],
    });
    expect(e.skip, isFalse);
    expect(e.rpcId, 'wd-1');
    expect(e.text, '看图');
    expect(e.hasImage, isTrue);
  });

  test('用户回显：时间上下文跳过', () {
    final e = parseUserEcho({
      'source': {'kind': 'time-context'},
      'content': [
        {'type': 'text', 'text': 'now'},
      ],
    });
    expect(e.skip, isTrue);
  });

  test('助手历史：从 message 取正文与思考', () {
    final a = parseAssistantEcho({
      'usage': {'inputTokens': 12, 'outputTokens': 34},
      'message': {
        'content': [
          {'type': 'reasoning', 'text': '想想'},
          {'type': 'text', 'text': '答案'},
        ],
      },
    });
    expect(a.text, '答案');
    expect(a.reasoning, '想想');
    expect(a.inputTokens, 12);
    expect(a.outputTokens, 34);
    expect(a.empty, isFalse);
  });

  test('助手历史：正文为空时退回流片段', () {
    final a = parseAssistantEcho({
      'stream': [
        {
          'type': 'text-chunks',
          'texts': ['你', '好'],
        },
        {
          'chunk': {'type': 'text-delta', 'text': '！'},
        },
      ],
    });
    expect(a.text, '你好！');
    expect(a.empty, isFalse);
  });
}
