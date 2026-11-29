import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../store.dart';
import 'runtime_env.dart';

/// 在前缀里执行命令的唯一入口
///
/// 迁移后这里不再拼 proot 参数：命令就是 `$PREFIX/bin/bash -lc <cmd>`，
/// 进程树在宿主的命名空间里可见，取消任务时按命令行特征清理即可
class ContainerRunner {
  static ContainerRunner? _instance;
  static ContainerRunner get instance => _instance ??= ContainerRunner._();
  ContainerRunner._();

  static const _channel = MethodChannel('whaledock/native');

  Process? _current;

  bool get busy => _current != null;

  Future<({bool ok, String output, int code})> run(
    String cmd, {
    Duration timeout = const Duration(minutes: 10),
    void Function(String chunk)? onChunk,
  }) async {
    final env = RuntimeEnv.instance;
    if (!await env.ready()) {
      return (ok: false, output: '运行环境尚未就绪，请等待首页展开完成', code: -1);
    }
    // 导出目录：外部可访问，脚本往里写东西用户才能取走
    var exportDir = '';
    try {
      final ext = await _channel.invokeMethod<String>('externalFilesDir') ?? '';
      if (ext.isNotEmpty) {
        exportDir = '$ext/exports';
        final d = Directory(exportDir);
        if (!await d.exists()) await d.create(recursive: true);
      }
    } catch (_) {}

    final prefix = await env.prefixPath();
    final home = await env.homePath();
    final variables = <String, String>{
      ...await env.execEnv(),
      if (exportDir.isNotEmpty) 'WHALE_EXPORT': exportDir,
    };
    // 用户设置了代理就让脚本里的 curl/git 也走代理（大小写都设，各工具认的不同）
    try {
      final proxy = await Store.proxy();
      if (proxy.isNotEmpty) {
        variables['HTTP_PROXY'] = proxy;
        variables['HTTPS_PROXY'] = proxy;
        variables['http_proxy'] = proxy;
        variables['https_proxy'] = proxy;
        variables['ALL_PROXY'] = proxy;
      }
    } catch (_) {}
    final tmp = Directory('$home/tmp');
    if (!await tmp.exists()) await tmp.create(recursive: true);

    final out = StringBuffer();
    try {
      final proc = await Process.start(
        '$prefix/bin/bash',
        // -c 而非 -lc：登录 shell 会去 source Termux 原路径的 /etc/profile
        ['-c', cmd],
        environment: variables,
        workingDirectory: home,
      );
      _current = proc;
      proc.stdout.listen((d) {
        final s = utf8.decode(d, allowMalformed: true);
        out.write(s);
        onChunk?.call(s);
      });
      proc.stderr.listen((d) {
        final s = utf8.decode(d, allowMalformed: true);
        out.write(s);
        onChunk?.call(s);
      });
      final code = await proc.exitCode.timeout(timeout, onTimeout: () {
        proc.kill();
        return -1;
      });
      _current = null;
      final text = out.toString();
      final capped =
          text.length > 200000 ? text.substring(text.length - 200000) : text;
      return (ok: code == 0, output: capped, code: code);
    } catch (e) {
      _current = null;
      return (ok: false, output: '$out\n启动失败：$e', code: -1);
    }
  }

  /// 读取家目录里的文本文件（例如 .webui_url）
  Future<String> readFile(String path) async {
    final r = await run('cat "$path" 2>/dev/null || echo __EMPTY__',
        timeout: const Duration(seconds: 20));
    final t = r.output.trim();
    return t == '__EMPTY__' ? '' : t;
  }

  /// 停止当前任务
  ///
  /// 只杀 bash 不够：它派生的 npm / node 还在跑。这里先杀当前进程，
  /// 再按「命令行里带本应用前缀或家目录」把子进程一并清掉。
  /// 判据用应用自己的绝对路径，不会碰到别的 dsh 实例
  Future<void> cancel() async {
    final proc = _current;
    _current = null;
    try {
      proc?.kill(ProcessSignal.sigkill);
    } catch (_) {}
    await _killLeftovers();
  }

  Future<void> _killLeftovers() async {
    final env = RuntimeEnv.instance;
    final marks = <String>[
      await env.prefixPath(),
      await env.homePath(),
      await env.scriptsPath(),
      await env.runtimePath(),
    ];
    final self = pid;
    try {
      await for (final e in Directory('/proc').list(followLinks: false)) {
        final name = e.path.split('/').last;
        final other = int.tryParse(name);
        if (other == null || other == self) continue;
        String cmd;
        try {
          final bytes = await File('/proc/$name/cmdline').readAsBytes();
          if (bytes.isEmpty) continue;
          cmd = String.fromCharCodes(bytes.where((b) => b != 0));
        } catch (_) {
          continue;
        }
        if (cmd.isEmpty) continue;
        final hit = marks.any((m) => m.isNotEmpty && cmd.contains(m));
        if (!hit) continue;
        try {
          Process.killPid(other, ProcessSignal.sigkill);
        } catch (_) {}
      }
    } catch (_) {}
  }
}
