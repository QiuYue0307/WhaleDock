import 'dart:io';

import 'container/runtime_env.dart';
import 'store.dart';

/// 开屏期间一次性算好的启动状态：主界面直接用这些值渲染，避免异步竞态闪变。
///
/// 全部来自「记号 + 文件存在性」，不跑脚本、毫秒级
class BootState {
  static bool prepared = false;
  static bool built = false;
  static bool deployed = false;
  static bool revOk = false;
  static bool engineAlive = false;
  static String dshState = '';
  static String pid = '';
  static String version = '';
  static String port = '';

  static Future<void>? _future;

  static Future<void> ensure() {
    _future ??= _prepare();
    return _future!;
  }

  static Future<void> _prepare() async {
    try {
      final env = RuntimeEnv.instance;
      built = await Store.runtimeBuilt();
      deployed = (await env.marker('deploy_state')) == 'done';
      dshState = await env.marker('dsh_state');
      pid = (await env.marker('dsh.pid')).trim();
      version = await env.marker('dsh_version');
      port = (await env.marker('port')).trim();
      if (pid.isNotEmpty) {
        try {
          engineAlive = await Directory('/proc/$pid').exists();
        } catch (_) {}
      }
      final rev = await env.marker('runtime_rev');
      revOk = rev == RuntimeEnv.runtimeRev;
    } catch (_) {
      // 保持默认值，界面按「未搭建/未部署」处理
    }
    prepared = true;
  }
}
