import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../store.dart';
import '../util/log_archive.dart';
import 'container_runner.dart';
import '../runner.dart';
import '../model/service_status.dart';
import 'runtime_env.dart';

/// DSH 的实际实现：脚本在运行环境中执行，状态取自 status.sh 输出的 JSON
class RealRunner implements Runner {
  /// 外部注入的回调，用于实时获取容器输出（部署对话框使用）
  static void Function(String chunk)? onLog;
  RealRunner();

  /// 脚本随包拷到应用目录，部署/启停都在这里跑
  static Future<String> _scripts() => RuntimeEnv.instance.scriptsPath();

  Future<TaskResult> _run(
    String cmd,
    String title, {
    Duration timeout = const Duration(minutes: 10),
  }) async {
    final gh = await Store.ghProxy();
    final reg = await Store.npmRegistry();
    final env = (gh.isEmpty ? '' : 'WHALEDOCK_GH_PROXY=$gh ') +
        (reg.isEmpty ? '' : 'WHALEDOCK_NPM_REGISTRY=$reg ');
    final r = await ContainerRunner.instance
        .run('$env$cmd', onChunk: onLog, timeout: timeout);
    var log = r.output;
    // 判定依据写进日志：此前用「日志里出现 error:」这条过宽规则，
    // 明明启动成功后仍被判为失败，界面上却只有一句「启动失败」
    final reasons = <String>[];
    if (r.code != 0) reasons.add('退出码 ${r.code}');
    if (log.contains('[失败]')) reasons.add('日志含 [失败] 标记');
    if (log.contains('Traceback (most recent call last)')) {
      reasons.add('日志含 Python 异常');
    }
    final failed = reasons.isNotEmpty;
    if (failed) {
      final note = '\n>>> 判定为失败：${reasons.join('、')}\n';
      log = '$log$note';
    }
    // 原始输出整份落盘：界面上的行是给人看的摘要，排查要的是引擎与
    // 命令行工具的原始输出，两者不能混为一谈
    try {
      final files = await RuntimeEnv.instance.homePath();
      await File('$files/last-run.log').writeAsString(log, flush: true);
    } catch (_) {}
    // 归档一份（失败必存，成功也存——日志页要有东西看）
    try {
      final service = title.contains('部署') ? 'deploy' : 'system';
      final action = title.contains('部署')
          ? 'deploy'
          : (title.contains('启动')
              ? 'start'
              : (title.contains('停止') ? 'stop' : 'other'));
      await LogArchive.save(service, action, log);
      await LogArchive.prune();
    } catch (_) {}
    return TaskResult(
      ok: !failed,
      title: failed ? '$title 失败' : '$title 完成',
      message: failed
          ? (title.contains('部署')
              ? '详见下方日志；若因等待超时被中断，可重新部署继续安装，已下载的包无需重新下载'
              : '详见下方日志')
          : _okMessage(title),
      // 不再截到 8000 字符：「复制日志」给的是全量，结果框自身可滚动查看
      log: log.length > 200000 ? log.substring(log.length - 200000) : log,
    );
  }

  String _okMessage(String title) {
    if (title.contains('部署')) return 'DSH 引擎已安装完成，可执行启动';
    if (title.contains('启动')) return 'DSH 引擎正在运行，可在对话页对话';
    if (title.contains('停止')) return 'DSH 引擎已停止';
    return '已完成';
  }

  /// 清掉运行环境里的 Key：只删 Key 文件与凭证里的 DEEPSEEK_API_KEY 行
  ///
  /// 之前界面清 Key 只清 SharedPreferences，引擎里的 api_key 还在，
  /// 表现为「界面未登录、引擎仍能对话」。运行中的引擎还要重启才会丢掉环境变量。
  static Future<({bool ok, String output})> clearApiKey() async {
    if (!await RuntimeEnv.instance.ready()) {
      return (ok: false, output: '运行环境尚未就绪');
    }
    final r = await ContainerRunner.instance.run(
      "rm -f \"\$HOME/.whaledock/api_key\" && "
      "if [ -f \"\$HOME/.dsh/.credentials.yaml\" ]; then "
      "sed -i '/DEEPSEEK_API_KEY/d' \"\$HOME/.dsh/.credentials.yaml\"; fi && "
      "echo KEY_CLEARED",
    );
    return (ok: r.ok, output: r.output);
  }

  /// 将选项中保存的 API Key 写入容器
  ///
  /// 此前应用从未把 Key 交给容器，deploy.sh 的「API Key 已写入」一步实际写入为空值，
  /// 表现为部署完成后 DSH 无法对话
  static Future<({bool ok, String output})> pushApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    final key = (prefs.getString('deepseek_api_key') ?? '').trim();
    if (key.isEmpty) {
      return (ok: false, output: '尚未配置 API Key');
    }
    // 仅接受密钥常用字符，避免拼接命令时引入额外 shell 语法
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(key)) {
      return (ok: false, output: 'API Key 含非预期字符，未能写入');
    }
    if (!await RuntimeEnv.instance.ready()) {
      return (ok: false, output: '运行环境尚未就绪');
    }
    // 落 0600 密钥文件，并**同时**写凭证文件：
    // 之前只有 deploy.sh 会写凭证，用户在设置里改 Key 之后引擎仍拿不到，
    // 表现为「余额正常但对话报 no API key for provider route」
    final r = await ContainerRunner.instance.run(
      "mkdir -p \"\$HOME/.whaledock\" \"\$HOME/.dsh\" && "
      "printf '%s' '$key' > \"\$HOME/.whaledock/api_key\" && "
      "chmod 600 \"\$HOME/.whaledock/api_key\" && "
      // 0.2.x 的凭证文件是 version/records 结构（浏览器会话等也在里面），
      // 直接写 flat 映射会把它写坏、整份被判定无效。只在文件不存在或本来就是
      // flat 映射时才写；否则交给环境变量（进程环境优先级最高）
      "if [ ! -f \"\$HOME/.dsh/.credentials.yaml\" ] || "
      "! grep -q '^records:' \"\$HOME/.dsh/.credentials.yaml\" 2>/dev/null; then "
      "printf 'DEEPSEEK_API_KEY: %s\\n' '$key' > \"\$HOME/.dsh/.credentials.yaml\"; "
      "chmod 600 \"\$HOME/.dsh/.credentials.yaml\"; fi && "
      "echo KEY_WRITTEN",
      timeout: const Duration(seconds: 30),
    );
    return (ok: r.ok && r.output.contains('KEY_WRITTEN'), output: r.output);
  }

  @override
  Future<TaskResult> deploy() async {
    // 先落 Key：deploy.sh 会读它写进凭证文件
    await pushApiKey();
    final dir = await _scripts();
    return _run(
      'cd "$dir" && bash deploy.sh',
      '部署 DSH',
      // 下载 Node 与安装依赖耗时较长，预留充足超时，避免中途终止
      timeout: const Duration(minutes: 60),
    );
  }

  @override
  Future<TaskResult> start(String serviceId) async {
    final dir = await _scripts();
    return _run(
        'cd "$dir" && bash start.sh',
        serviceId == 'dsh' ? '启动 DSH' : '启动 $serviceId',
        timeout: const Duration(minutes: 8),
      );
  }

  @override
  Future<TaskResult> stop(String serviceId) async {
    final dir = await _scripts();
    return _run(
        'cd "$dir" && bash stop.sh',
        serviceId == 'dsh' ? '停止 DSH' : '停止 $serviceId',
        timeout: const Duration(minutes: 8),
      );
  }

  /// 状态取自 status.sh 输出的 JSON
  @override
  Future<AppStatus> status() async {
    if (!await RuntimeEnv.instance.ready()) {
      return const AppStatus(provider: 'lagrange', services: []);
    }
    final dir = await _scripts();
    final r = await ContainerRunner.instance.run(
      'cd "$dir" && bash status.sh',
      timeout: const Duration(seconds: 60),
    );
    final line = r.output
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.startsWith('{'))
        .toList();
    if (line.isEmpty) {
      return const AppStatus(provider: 'lagrange', services: []);
    }
    try {
      final data = jsonDecode(line.last) as Map<String, dynamic>;
      return AppStatus.fromJson(data);
    } catch (_) {
      return const AppStatus(provider: 'lagrange', services: []);
    }
  }

  @override
  Future<Balance?> balance(String apiKey) => DeepSeekApi.balance(apiKey);
}
