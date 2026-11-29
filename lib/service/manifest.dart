import 'dart:convert';

import 'package:flutter/services.dart';

/// 一个服务的清单：应用只认它，不认具体服务
///
/// 加一个模型服务 = 加一份 assets/services/<id>.json + 安装脚本，不改 UI 代码
class ServiceManifest {
  final String id;
  final String name;
  final String category; // ai / qq / framework ...
  final String installScript;
  final List<String> installArgs;
  final String sizeHint;

  /// 启动前是否要求「已安装」记号：DSH 这类由别处负责部署的服务不需要
  final bool requireInstalled;

  /// 启动：直接 spawn 这条命令（应用持有句柄）
  final String exec;
  final List<String> args;

  /// 就绪判定
  final String readyType; // http | tcp | token | none
  final String readyPath;
  final int readyTimeoutSec;

  /// readyType 为 token 时用来从 stdout 里认地址的正则（第 1 组是端口）
  final String readyPattern;

  /// 端口
  final int portBase;
  final bool portAuto;

  final String stopScript;
  final List<String> stopArgs;

  /// 状态记号（相对 state.dir）
  final String marker;
  final String portFile;
  final String urlFile;

  /// 进程 pid 记号；为空时用 `<id>.pid`
  final String pidFile;

  /// 记号所在目录：`app-runtime`（脚本旁）或 `.whaledock`（家目录下的状态目录）
  final String stateDir;

  /// 就绪时额外要落的记号（名 → 值，值里的 $PORT 会替换成实际端口）
  final Map<String, String> extraMarkers;

  final bool webui;
  final String logFile;

  const ServiceManifest({
    required this.id,
    required this.name,
    required this.category,
    required this.installScript,
    required this.installArgs,
    required this.sizeHint,
    required this.requireInstalled,
    required this.exec,
    required this.args,
    required this.readyType,
    required this.readyPath,
    required this.readyTimeoutSec,
    required this.readyPattern,
    required this.portBase,
    required this.portAuto,
    required this.stopScript,
    required this.stopArgs,
    required this.marker,
    required this.portFile,
    required this.urlFile,
    required this.pidFile,
    required this.stateDir,
    required this.extraMarkers,
    required this.webui,
    required this.logFile,
  });

  factory ServiceManifest.fromJson(Map<String, dynamic> j) {
    final install = (j['install'] as Map?) ?? const {};
    final run = (j['run'] as Map?) ?? const {};
    final ready = (run['ready'] as Map?) ?? const {};
    final port = (run['port'] as Map?) ?? const {};
    final stop = (j['stop'] as Map?) ?? const {};
    final state = (j['state'] as Map?) ?? const {};
    final ui = (j['ui'] as Map?) ?? const {};
    List<String> strs(Object? v) =>
        (v is List) ? v.map((e) => e.toString()).toList() : const [];
    return ServiceManifest(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      category: j['category']?.toString() ?? 'other',
      installScript: install['script']?.toString() ?? '',
      installArgs: strs(install['args']),
      sizeHint: install['sizeHint']?.toString() ?? '',
      requireInstalled: install['requireMarker'] != false,
      exec: run['exec']?.toString() ?? '',
      args: strs(run['args']),
      readyType: ready['type']?.toString() ?? 'none',
      readyPath: ready['path']?.toString() ?? '/',
      readyTimeoutSec: (ready['timeout'] as num?)?.toInt() ?? 90,
      readyPattern: ready['pattern']?.toString() ?? '',
      portBase: (port['base'] as num?)?.toInt() ?? 0,
      portAuto: port['auto'] == true,
      stopScript: stop['script']?.toString() ??
          (install['script']?.toString() ?? ''),
      stopArgs: strs(stop['args']),
      marker: state['marker']?.toString() ?? '.unknown_state',
      portFile: state['port']?.toString() ?? '',
      urlFile: state['url']?.toString() ?? '',
      pidFile: state['pid']?.toString() ?? '',
      stateDir: state['dir']?.toString() ?? 'app-runtime',
      extraMarkers: () {
        final raw = state['extra'];
        if (raw is! Map) return const <String, String>{};
        return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
      }(),
      webui: ui['webui'] == true,
      logFile: j['log']?.toString() ?? '',
    );
  }

  /// 当前版本内置的清单 id 列表（新增服务时在这里登记，或换成目录扫描）
  static const known = ['dsh', 'llama'];

  static Future<List<ServiceManifest>> loadAll() async {
    final out = <ServiceManifest>[];
    for (final id in known) {
      try {
        final raw = await rootBundle.loadString('assets/services/$id.json');
        final j = jsonDecode(raw);
        if (j is Map<String, dynamic>) {
          out.add(ServiceManifest.fromJson(j));
        }
      } catch (_) {}
    }
    return out;
  }
}
