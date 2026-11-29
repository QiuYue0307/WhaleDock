import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/chat/chat_parse.dart';

void main() {
  test('partsText 只取文本块，忽略图片', () {
    final content = [
      {'type': 'text', 'text': '你好'},
      {'type': 'image', 'data': 'xxx'},
      {'type': 'text', 'text': '世界'},
    ];
    expect(partsText(content), '你好世界');
  });

  test('partsText 对非列表返回空串', () {
    expect(partsText(null), '');
    expect(partsText('abc'), '');
  });

  test('partsTextOfType 取 reasoning 块', () {
    final content = [
      {'type': 'reasoning', 'text': '先想一下'},
      {'type': 'text', 'text': '结论'},
    ];
    expect(partsTextOfType(content, 'reasoning'), '先想一下');
    expect(partsTextOfType(content, 'text'), '结论');
  });

  test('parseModelCatalog 解析供应商分组与思考档位', () {
    final raw = {
      'default': {'provider': 'deepseek-official', 'model': 'deepseek-flash'},
      'groups': [
        {
          'id': 'deepseek-official',
          'name': 'DeepSeek',
          'models': [
            {
              'id': 'deepseek-flash',
              'name': 'DeepSeek-V4.1-Flash',
              'reasoning': {
                'defaultEffort': 'high',
                'efforts': [
                  {'id': 'off', 'name': 'Off'},
                  {'id': 'high', 'name': 'High'},
                ],
              },
            },
            {'id': 'deepseek-v4-pro', 'name': 'DeepSeek-V4-Pro'},
          ],
        },
      ],
    };
    final out = parseModelCatalog(raw);
    expect(out.length, 2);
    expect(out.first.provider, 'deepseek-official');
    expect(out.first.providerName, 'DeepSeek');
    expect(out.first.efforts.length, 2);
    expect(out.first.defaultEffort, 'high');
    expect(out.last.efforts, isEmpty);
  });
}
