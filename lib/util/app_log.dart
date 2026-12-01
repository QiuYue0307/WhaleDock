import 'dart:io';

import 'package:flutter/foundation.dart';

import 'log_archive.dart';

/// 应用侧运行日志：连接、启动阶段、失败原因都记在这里
///
/// 引擎日志在 .dsh/ohwhale-web.log，只有引擎起来后才会有；连接失败、服务没起
/// 这类问题在引擎日志里看不到，所以应用日志单独落一份，日志页归到「系统」。
class AppLog {
  static String _path = '';
  static bool _initing = false;

  static Future<void> init() async {
    if (_path.isNotEmpty || _initing) return;
    _initing = true;
    try {
      _path = await LogArchive.create('system', 'app');
      info('应用启动');
    } catch (_) {
      // 运行环境未就绪时日志写不了：不阻塞启动
    } finally {
      _initing = false;
    }
  }

  static void info(String msg) {
    final line = '[${DateTime.now().toIso8601String()}] $msg';
    debugPrint('AppLog: $msg');
    if (_path.isEmpty) return;
    // 失败不重试：日志不能反过来拖慢启动
    LogArchive.append(_path, '$line\n').catchError((_) {});
  }

  static Future<String> readTail({int maxChars = 60000}) async {
    if (_path.isEmpty) return '';
    try {
      final f = File(_path);
      if (!await f.exists()) return '';
      final text = await f.readAsString();
      return text.length <= maxChars ? text : text.substring(text.length - maxChars);
    } catch (_) {
      return '';
    }
  }
}
