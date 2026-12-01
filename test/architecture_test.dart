import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 架构边界检查：不引第三方包，用文件扫描跑在 flutter test 里
///
/// 规则：
/// - lib/features/<a> 不允许 import lib/features/<b>（a != b）
/// - lib/design 与 lib/shared 不允许 import lib/features
/// - lib/core 不允许 import lib/features
void main() {
  List<File> dartFiles(String dir) {
    final d = Directory(dir);
    if (!d.existsSync()) return [];
    return d
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
  }

  String featureOf(String path) {
    final m = RegExp(r'lib/features/([^/]+)/').firstMatch(path);
    return m?.group(1) ?? '';
  }

  List<String> importsOf(File f) {
    final src = f.readAsStringSync();
    return RegExp(r'''import\s+['"]([^'"]+)['"]''')
        .allMatches(src)
        .map((m) => m.group(1)!)
        .toList();
  }

  test('feature 之间不存在直接依赖', () {
    final bad = <String>[];
    for (final f in dartFiles('lib/features')) {
      final self = featureOf(f.path);
      for (final imp in importsOf(f)) {
        if (imp.contains('/features/')) {
          final other = featureOf(imp);
          if (other.isNotEmpty && other != self) {
            bad.add('${f.path} -> $imp（跨 feature）');
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('design/shared/core 不反向依赖 features', () {
    final bad = <String>[];
    for (final dir in ['lib/design', 'lib/shared', 'lib/core']) {
      for (final f in dartFiles(dir)) {
        for (final imp in importsOf(f)) {
          if (imp.contains('/features/')) bad.add('${f.path} -> $imp');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });
}
