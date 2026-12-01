import 'package:flutter_test/flutter_test.dart';
import 'package:whaledock/chat/command_copy.dart';
import 'package:whaledock/chat/protocol_parse.dart';
import 'package:whaledock/theme/tokens.dart';
import 'package:whaledock/widgets/composer_metrics.dart';

void main() {
  test('job output 帧拼接 stdout 文本', () {
    final frame = {
      'type': 'output',
      'chunks': [
        {'text': 'hello '},
        {'data': 'world'},
        {'text': ''},
      ],
      'next': 42,
    };
    expect(jobFrameText(frame), 'hello world');
  });

  test('非 output 帧与坏帧返回空', () {
    expect(jobFrameText({'type': 'status'}), '');
    expect(jobFrameText({'type': 'output', 'chunks': 'bad'}), '');
    expect(jobFrameText({}), '');
  });

  test('workspace 基线解析出 id 与路径', () {
    final frame = {
      'type': 'baseline',
      'value': {
        'items': [
          {'id': 'w1', 'path': '/root/workspace'},
          {'id': 'w2', 'cwd': '/sdcard/proj'},
          {'path': '/no-id'},
        ],
      },
    };
    final out = workspacePaths(frame);
    expect(out.length, 2);
    expect(out.first.id, 'w1');
    expect(out.first.path, '/root/workspace');
    expect(out.last.path, '/sdcard/proj');
  });

  test('命令结果映射：计划模式与未知命令', () {
    expect(
      commandResultCopy('plan', 'Plan mode on. Use /plan off to leave.'),
      '已进入计划模式，输入 /plan off 退出',
    );
    expect(commandResultCopy('plan', 'something else'), isNull);
    expect(commandResultCopy('nope', 'x'), isNull);
  });

  test('加号磁贴在 360dp 下不溢出', () {
    final w = plusTileWidth(360);
    expect(w, greaterThan(60));
    expect(w * 4 + WD.gap10 * 3 + WD.pagePadding * 2, closeTo(360, 0.01));
  });

  test('markdown 图片路径提取与清理', () {
    const text =
        '画好了！\n![](generated/2026/cat.png)\n再看看 ![x](generated/dog.webp)';
    final paths = markdownImagePaths(text);
    expect(paths, ['generated/2026/cat.png', 'generated/dog.webp']);
    final cleaned = stripMarkdownImages(text);
    expect(cleaned.contains('!['), isFalse);
    expect(cleaned.contains('画好了'), isTrue);
  });
}
