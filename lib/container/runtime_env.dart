import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/services.dart';

import '../store.dart';

/// Termux 前缀运行时：把随包的 prefix 与 DSH 依赖树铺到应用私有目录，之后直接 exec
///
/// 为什么不再用 proot：
/// - proot 拦截每次系统调用，npm 装依赖慢一个数量级
/// - proot 曾把宿主 /proc 绑进去，把宿主进程连同 DSH 一起杀掉
/// - 工作区在 proot 下存不住（rename/lock 被拦）
/// 前缀方案没有这些代价：它就是一套 android 原生二进制，直接跑
class RuntimeEnv {
  RuntimeEnv._();
  static final RuntimeEnv instance = RuntimeEnv._();

  static const _channel = MethodChannel('whaledock/native');

  /// 随包分发的 DSH 版本，与 CI 打进包的运行时包一致
  static const dshVersion = '0.2.2-rc.5';

  static const prefixAsset = 'prefix-aarch64.zip';
  static const runtimeAsset = 'runtime-0.2.2-rc.5.tar.zst';

  /// 随包运行时的版本标记：运行时里打了 android 补丁（flock 原生模块等）后
  /// 要递增，应用更新后首启据此把旧运行时整棵重铺，旧树不带新修复。
  /// 脚本（start.sh/stop.sh 等）也随这一步重装：改脚本必须一起递增
  static const runtimeRev = '20261123-engine3';

  /// 随包运行时包的 SHA-256（由 CI 在打包后写入）
  ///
  /// 「完整性清单」的锚点：设备上拷出来的包必须和构建产物逐字节一致，
  /// 否则装上去的是一棵来路不明的树——标记会写成功，补丁却可能不在。
  /// 值为空表示未启用校验（本地构建时）
  static const runtimeTarSha = '';

  /// 展开前需要的空间：前缀约 160MB、运行时约 750MB，另留余量
  static const needBytes = 1100 * 1024 * 1024;

  String? _cachedFiles;

  Future<String> _files() async {
    final hit = _cachedFiles;
    if (hit != null) return hit;
    final f = await _channel.invokeMethod<String>('filesDir') ?? '';
    _cachedFiles = f;
    return f;
  }

  /// 应用私有根目录
  Future<String> filesPath() => _files();

  /// Termux 前缀：`<files>/usr`，里面有 bin/bash、bin/tar、bin/zstd、bin/node
  Future<String> prefixPath() async => '${await _files()}/usr';

  /// 用户家目录：脚本、DSH 配置都在这里
  Future<String> homePath() async => '${await _files()}/home';

  /// 脚本目录：随包脚本落在这里
  Future<String> scriptsPath() async => '${await _files()}/app-runtime';

  /// 当前版本的运行时树：`<files>/rt/<版本>`，里面是 `node_modules/...`
  Future<String> runtimePath() async => '${await _files()}/rt/$dshVersion';

  /// dsh 可执行入口
  Future<String> dshBin() async =>
      '${await runtimePath()}/node_modules/.bin/dsh';

  Future<bool> _executable(String path) async {
    final f = File(path);
    if (!await f.exists()) return false;
    final st = await f.stat();
    return (st.mode & 0x49) != 0;
  }

  Future<bool> ready() async {
    try {
      return await _executable('${await prefixPath()}/bin/bash');
    } catch (_) {
      return false;
    }
  }

  Future<bool> deployed() async {
    try {
      return await _executable(await dshBin());
    } catch (_) {
      return false;
    }
  }

  Future<String> marker(String name) async {
    try {
      final h = await homePath();
      final f = File('$h/.whaledock/$name');
      if (!await f.exists()) return '';
      return (await f.readAsString()).trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> writeMarker(String name, String value) async {
    final h = await homePath();
    final d = Directory('$h/.whaledock');
    if (!await d.exists()) await d.create(recursive: true);
    // 用 d.path：'$d' 会展开成 "Directory: '/path'"，拼出来的文件路径是坏的
    await File('${d.path}/$name').writeAsString(value, flush: true);
  }

  /// 直接 exec 一条命令时的环境变量
  Future<Map<String, String>> execEnv() async {
    final p = await prefixPath();
    final h = await homePath();
    final files = await _files();
    return {
      'PREFIX': p,
      'HOME': h,
      'TMPDIR': '$h/tmp',
      'PATH': '$p/bin:$p/bin/applets',
      'LANG': 'C.UTF-8',
      'TERM': 'xterm-256color',
      'SHELL': '$p/bin/bash',
      // 应用进程 PID：引擎看门狗靠它判断「应用还在不在」，比从进程链上猜可靠
      'WHALE_APP_PID': '$pid',
      // 库搜索路径：前缀是从 Termux 原位置搬过来的，二进制里烤死的库路径
      // 仍指向 Termux 自己的目录；不设这行，bash 一启动就报
      // "library libandroid-support.so not found"
      'LD_LIBRARY_PATH': '$p/lib',
      // OpenSSL 配置：前缀里的 libcrypto 把 OPENSSLDIR 烤死在 Termux 原路径，
      // 不显式指向前缀内的配置，node 启动就报 OpenSSL configuration error
      'OPENSSL_CONF': '$p/etc/tls/openssl.cnf',
      'SSL_CERT_FILE': '$p/etc/tls/cert.pem',
      // shebang 改写：让 #!/usr/bin/env xxx 在本前缀下能找到对应程序
      'LD_PRELOAD': '$p/lib/libwhale-prefixexec.so',
      'WHALE_PREFIX': p,
      'FILES_DIR': files,
      'COLORTERM': 'truecolor',
      'ANDROID_DATA': '/data',
      'ANDROID_ROOT': '/system',
    };
  }

  /// 在前缀里执行一条 shell 命令
  Future<({bool ok, String output, int code})> run(
    String cmd, {
    Duration timeout = const Duration(minutes: 10),
    void Function(String chunk)? onChunk,
  }) async {
    if (!await ready()) {
      return (ok: false, output: '运行环境尚未就绪，请等待展开完成', code: -1);
    }
    final p = await prefixPath();
    final h = await homePath();
    final env = await execEnv();
    final tmp = Directory('$h/tmp');
    if (!await tmp.exists()) await tmp.create(recursive: true);

    Process proc;
    try {
      proc = await Process.start(
        '$p/bin/bash',
        // 用 -c 而不是 -lc：前缀 bash 的 sysconfdir 烤死在 Termux 路径上，
        // 登录 shell 会去 source 应用无权访问的 /etc/profile 并报错
        ['-c', cmd],
        environment: env,
        workingDirectory: h,
      );
    } catch (e) {
      return (ok: false, output: '无法启动 shell：$e', code: -1);
    }

    final out = StringBuffer();
    final done = Completer<int>();
    proc.stdout.transform(utf8.decoder).listen((s) {
      out.write(s);
      onChunk?.call(s);
    });
    proc.stderr.transform(utf8.decoder).listen((s) {
      out.write(s);
      onChunk?.call(s);
    });
    proc.exitCode.then((c) {
      if (!done.isCompleted) done.complete(c);
    });
    int code;
    try {
      code = await done.future.timeout(timeout);
    } on TimeoutException {
      proc.kill(ProcessSignal.sigkill);
      return (ok: false, output: '${out.toString()}\n[超时] 命令已终止', code: -1);
    }
    final text = out.toString();
    final capped =
        text.length > 200000 ? text.substring(text.length - 200000) : text;
    return (ok: code == 0, output: capped, code: code);
  }

  /// 展开运行环境：解压前缀 → 补软链与执行权限 → 解压运行时树
  ///
  /// 全程不联网：两个包都随 APK 分发。每步都可由标记与文件存在性判断跳过，
  /// 中断后重入不会重做已完成的部分。
  ///
  /// 单飞：同一时刻只允许一份展开流程——页面初始化两次时两个流程会同时
  /// 删/建同一个 staging 目录，tar 会报 "node_modules/.bin: Cannot stat"
  Future<({bool ok, String log})>? _ensureInflight;

  Future<({bool ok, String log})> ensure({
    void Function(String status)? onStatus,
  }) {
    final inflight = _ensureInflight;
    if (inflight != null) {
      onStatus?.call('正在展开运行环境');
      return inflight;
    }
    final f = _ensureInner(onStatus: onStatus);
    _ensureInflight = f;
    return f.whenComplete(() {
      if (identical(_ensureInflight, f)) _ensureInflight = null;
    });
  }

  Future<({bool ok, String log})> _ensureInner({
    void Function(String status)? onStatus,
  }) async {
    final log = StringBuffer();
    final files = await _files();
    final p = await prefixPath();
    final h = await homePath();

    try {
      final free = await _channel.invokeMethod<int>('freeBytes') ?? 0;
      if (free > 0 && free < needBytes) {
        final left = (free / 1048576).toStringAsFixed(0);
        return (ok: false, log: '剩余空间 ${left}MB，展开需要约 1GB，清理后重试');
      }
    } catch (_) {}

    await Directory(h).create(recursive: true);
    await Directory('$h/tmp').create(recursive: true);
    await Directory('$h/.whaledock').create(recursive: true);

    if (!await ready()) {
      onStatus?.call('正在展开运行环境 0%');
      log.writeln('展开前缀到 $p');
      try {
        await _channel.invokeMethod<int>('unzipAsset', {
          'name': prefixAsset,
          'dest': p,
        });
      } catch (e) {
        log.writeln('前缀解压失败：$e');
        return (ok: false, log: '$log');
      }
      onStatus?.call('正在补执行权限');
      await _applyManifest(p);
      if (!await ready()) {
        log.writeln('前缀解压后仍没有可用的 bash');
        return (ok: false, log: '$log');
      }
      log.writeln('前缀展开完成');
    } else {
      log.writeln('前缀已就绪');
    }

    final haveRev = await marker('runtime_rev');
    if (!await deployed() || haveRev != runtimeRev) {
      final rtDir = await runtimePath();
      // 先在 staging 目录里解压、校验通过后再替换正式树：
      // 旧树在验证前保持完好，避免「重铺失败」把本来能用的环境弄坏
      final staging = '$files/rt/.staging-$runtimeRev';
      try {
        await Directory(staging).delete(recursive: true);
      } catch (_) {}
      await Directory(staging).create(recursive: true);
      // 缓存文件名带上 rev：旧版用固定名 runtime.tar.zst，一旦留下旧包，
      // 后续更新永远「复用旧包解压」——标记写新、树却是旧的，补丁永远进不来。
      // 名字带 rev 后，换版本必然换文件名，旧包同时清掉
      final zst = '$files/runtime-$runtimeRev.tar.zst';
      for (final old in ['runtime.tar.zst']) {
        try {
          final of = File('$files/$old');
          if (await of.exists()) await of.delete();
        } catch (_) {}
      }
      try {
        await for (final e in Directory(files).list(followLinks: false)) {
          final n = e.path.split('/').last;
          if (e is File && n.startsWith('runtime-') && n.endsWith('.tar.zst') && n != 'runtime-$runtimeRev.tar.zst') {
            await e.delete();
          }
        }
      } catch (_) {}
      final f = File(zst);
      var haveIt = await f.exists() && await f.length() > 0;
      if (!haveIt) {
        onStatus?.call('正在拷贝运行时 0%');
        try {
          await _channel.invokeMethod<dynamic>('copyAsset', {
            'name': runtimeAsset,
            'dest': zst,
          });
          haveIt = await f.exists();
        } catch (e) {
          log.writeln('运行时拷贝失败：$e');
          return (ok: false, log: '$log');
        }
      }
      if (!haveIt) {
        log.writeln('运行时包没拷到应用目录');
        return (ok: false, log: '$log');
      }
      onStatus?.call('正在解压运行时');
      final r = await run(
        'zstd -dc "$zst" | tar -xf - -C "$staging"',
        timeout: const Duration(minutes: 15),
      );
      final stagedOk = await _executable('$staging/node_modules/.bin/dsh');
      if (!stagedOk) {
        log.writeln('运行时解压失败（退出码 ${r.code}）');
        log.writeln(r.output);
        try {
          await Directory(staging).delete(recursive: true);
        } catch (_) {}
        return (ok: false, log: '$log');
      }
      log.writeln('运行时校验通过，替换旧树');
      var swapped = false;
      // 就地解压成功同样是「树已经是新的」，与替换同级；两者都没成时绝不能写
      // 标记——标记=新、树=旧会让补丁永远进不来（v0.59.24 之前的 EACCES 根源）
      var inPlace = false;
      // 旧树不能先删：先把它改名让位，新树 rename 成功后再删旧树；
      // 任何一步失败都把旧树改回来，保证任何时刻都有一棵完整可用的树。
      // （以前是先 delete 再 rename，rename 一失败就把能用的环境删了，
      //   只剩就地解压兜底，兜底再失败就彻底没有环境）
      final old = '$rtDir.old';
      try {
        if (await Directory(rtDir).exists()) {
          try {
            await Directory(old).delete(recursive: true);
          } catch (_) {}
          await Directory(rtDir).rename(old);
        }
        await Directory(staging).rename(rtDir);
        swapped = true;
        try {
          await Directory(old).delete(recursive: true);
        } catch (_) {}
      } catch (e) {
        log.writeln('替换运行时树失败：$e');
        // 回滚：把旧树改回来，环境仍是可用的
        try {
          if (await Directory(old).exists() && !await Directory(rtDir).exists()) {
            await Directory(old).rename(rtDir);
          }
        } catch (_) {}
        // 兜底：直接就地解压覆盖（新树内容同样会落盘）
        try {
          await Directory(rtDir).create(recursive: true);
          final r2 = await run(
            'zstd -dc "$zst" | tar -xf - -C "$rtDir"',
            timeout: const Duration(minutes: 15),
          );
          if (r2.code == 0 && await deployed()) {
            inPlace = true;
          } else {
            log.writeln('就地解压仍失败（退出码 ${r2.code}）');
            log.writeln(r2.output);
          }
        } catch (e2) {
          log.writeln('就地解压异常：$e2');
        }
        try {
          await Directory(staging).delete(recursive: true);
        } catch (_) {}
      }
      if (swapped || inPlace) {
        // 完整性最后一道：link 兜底补丁必须在树里。只认「换上了新树」不够，
        // 还可能「换了但内容不对」——就是它让 v0.59.24 之前的 EACCES 反复出现
        if (!await patchApplied()) {
          log.writeln('运行时完整性校验失败：会话发布补丁不在树里，本次不写标记');
          return (ok: false, log: '$log');
        }
        // 先算哈希再删包：hash 读的是 zst 文件，删了就永远是 skipped，
        // 完整性校验（runtime_sha）等于被静默关掉
        final sha = await _sha256Of(zst);
        try {
          await f.delete();
        } catch (_) {}
        // 只有「树真的换成了新的、且补丁在」才写标记：写入时机 = 完整性确认之后
        await writeMarker('runtime_rev', runtimeRev);
        // 算不出来就记 skipped：宁可少验一项，也不能把「算不出」当成「不一致」，
        // 否则卡片会永远显示「有更新」，点一次成功一次
        await writeMarker('runtime_sha', sha.isEmpty ? 'skipped' : sha);
        log.writeln(swapped ? '运行时解压完成' : '运行时已就地解压完成');
      } else if (await deployed()) {
        // 换新失败但旧树还能用：如实报失败，不写标记。
        // 下次启动会再次尝试更新（标记仍对不上），不会出现「假装已更新」
        log.writeln('运行时未能更新为最新版本（旧树暂时可用），下次启动会再次尝试更新');
        return (ok: false, log: '$log');
      } else {
        return (ok: false, log: '$log');
      }
    } else {
      log.writeln('运行时已就绪');
    }

    await installScripts();
    await writeMarker('version', dshVersion);
    onStatus?.call('运行环境就绪');
    return (ok: true, log: log.toString());
  }

  /// 按清单补执行权限与软链
  ///
  /// zip 没有可靠的 unix 权限位，不改的话 bin/ 下全是 0644 根本跑不起来；
  /// bootstrap 里还有一千多个软链，zip 解压只能得到普通文件
  Future<void> _applyManifest(String prefix) async {
    final modes = await _loadText('assets/prefix-modes.txt');
    for (final line in modes.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      // 清单用 Tab 分隔：路径里可能出现空格（例如 share/LICENSES/Public Domain.txt）
      var idx = t.lastIndexOf('\t');
      if (idx <= 0) idx = t.lastIndexOf(' ');
      if (idx <= 0) continue;
      final rel = t.substring(0, idx).trim();
      final mode = int.tryParse(t.substring(idx + 1).trim()) ?? 0;
      if (mode == 0) continue;
      try {
        await _channel.invokeMethod<bool>('chmodPath', {
          'path': '$prefix/$rel',
          'mode': mode,
        });
      } catch (_) {}
    }

    final links = await _loadText('assets/prefix-symlinks.txt');
    for (final line in links.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      var idx = t.indexOf('\t');
      if (idx <= 0) idx = t.indexOf(' ');
      if (idx <= 0) continue;
      final target = t.substring(0, idx).trim();
      final link = t.substring(idx + 1).trim();
      if (link.isEmpty || target.isEmpty) continue;
      final full = '$prefix/$link';
      try {
        final st = await FileStat.stat(full);
        if (st.type != FileSystemEntityType.notFound) {
          await File(full).delete();
        }
      } catch (_) {}
      try {
        await Link(full).create(target);
      } catch (_) {}
    }
  }

  Future<String> _loadText(String asset) async {
    try {
      final data = await rootBundle.load(asset);
      return utf8.decode(data.buffer.asUint8List(), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  /// 把脚本拷到 scriptsPath，每次展开都覆盖，保证脚本与运行时同版本
  /// 随包资产清单：脚本 + 服务清单 + 节假日表
  ///
  /// 这些文件随 APK 走，改了它们（比如 start.sh 里加 Key 导出）就必须让用户
  /// 更新一次运行环境。只比 runtimeRev 是比不出来的——rev 是手写常量，
  /// 忘了递增就会出现「新包装上了、脚本还是旧的」（API Key 修复没生效就是这样）
  static const _scriptAssets = [
    'assets/scripts/deploy.sh',
    'assets/scripts/start.sh',
    'assets/scripts/stop.sh',
    'assets/scripts/status.sh',
    'assets/scripts/engine_guard.js',
    'assets/scripts/link_guard.js',
    'assets/scripts/diagnose.sh',
    'assets/scripts/sysinfo.sh',
    'assets/scripts/backup.sh',
    'assets/scripts/plugins.sh',
    'assets/scripts/session_delete.sh',
    'assets/scripts/pnpm_ensure.sh',
    'assets/scripts/catalog.sh',
    'assets/scripts/check.sh',
    'assets/scripts/cleanup.sh',
    'assets/scripts/qqbot.sh',
    'assets/scripts/napcat.sh',
    'assets/scripts/astrbot.sh',
    'assets/scripts/llama.sh',
    'assets/scripts/services.json',
    'assets/services/dsh.json',
    'assets/services/llama.json',
  ];

  static String? _sigCache;

  /// 随包资产的差异指纹（FNV-1a 64 位，逐文件内容累加）
  ///
  /// 不引第三方包：只需要「一样/不一样」，不需要密码学强度
  Future<String> assetsSignature() async {
    final cached = _sigCache;
    if (cached != null) return cached;
    var hash = 0xcbf29ce484222325;
    for (final path in _scriptAssets) {
      try {
        final data = await rootBundle.load(path);
        final bytes = data.buffer.asUint8List();
        for (final b in bytes) {
          hash ^= b;
          hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
        }
        // 文件名也参与，避免两个文件内容互换后指纹不变
        for (final c in path.codeUnits) {
          hash ^= c;
          hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
        }
      } catch (_) {}
    }
    final hex = hash.toRadixString(16).padLeft(16, '0');
    _sigCache = hex;
    return hex;
  }

  Future<void> installScripts() async {
    const names = [
      'deploy.sh',
      'start.sh',
      'stop.sh',
      'status.sh',
      'engine_guard.js',
      'link_guard.js',
      'diagnose.sh',
      'sysinfo.sh',
      'backup.sh',
      'plugins.sh',
      'session_delete.sh',
      'pnpm_ensure.sh',
      'catalog.sh',
      'check.sh',
      'cleanup.sh',
      'qqbot.sh',
      'napcat.sh',
      'astrbot.sh',
      'llama.sh',
      'services.json',
    ];
    final dir = Directory(await scriptsPath());
    if (!await dir.exists()) await dir.create(recursive: true);
    for (final n in names) {
      try {
        final data = await rootBundle.load('assets/scripts/$n');
        final f = File('${dir.path}/$n');
        await f.writeAsBytes(data.buffer.asUint8List(), flush: true);
        await _channel.invokeMethod<bool>('chmodPath', {
          'path': f.path,
          'mode': 493, // 0755
        });
      } catch (_) {}
    }
    // 装完才写指纹：写在前面的话，中途失败会留下「看起来已是最新」的假状态
    try {
      await writeMarker('assets_sig', await assetsSignature());
    } catch (_) {}
  }

  /// 开屏检测结果：运行环境是否需要更新（只检测，不动手）。
  /// 用户确认后才走更新流程——不允许静默更新后通知「已经更新完了」
  static bool updatePending = false;

  /// 更新流程的全局状态：谁问的、谁点的都无关，卡片与进度只看这两个记号。
  /// 页面重建两次不影响显示，避免「点了更新没反应、切页面才出现卡片」。
  static final ValueNotifier<bool> updateDeclined = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> updateRunning = ValueNotifier<bool>(false);
  static bool updateChecked = false;

  /// 开屏检测的结论：none / update（版本更新）/ envdiff（环境差异）
  ///
  /// 检测搬到开屏里做，主界面只负责按这个结论出卡片与弹窗，不再自己算
  static String launchVerdict = 'none';

  /// 是否需要更新：记号对不上，或者记号说最新但补丁不在树里
  /// （旧版复用 runtime.tar.zst 留下的毒化态）。只读记号与文件，不跑脚本
  Future<bool> updateNeeded() async {
    try {
      if (!await deployed()) {
        // 树没了但「已搭建」记号还在：这是环境被毁的状态。不能再返回 false，
        // 否则 updateNeeded 短路、主界面不弹窗、部署报「运行时缺失」，用户无路可走。
        // 让调用方看到「需要处理」并走重建流程。
        final built = await Store.runtimeBuilt();
        return built;
      }
      final rev = await marker('runtime_rev');
      if (rev != runtimeRev) return true;
      // 随包脚本变了（内容指纹不同）也要更新：只比 rev 会漏掉脚本改动
      final sig = (await marker('assets_sig')).trim();
      final now = await assetsSignature();
      if (sig != now) return true;
      // 完整性：装的那棵树必须是随包发的那一份
      if (runtimeTarSha.isNotEmpty) {
        final sha = (await marker('runtime_sha')).trim();
        if (sha.isNotEmpty && sha != 'skipped' && sha != runtimeTarSha) {
          return true;
        }
      }
      return !(await patchApplied());
    } catch (_) {
      return false;
    }
  }

  /// 会话发布 link 兜底补丁是否在运行时树里（v0.59.13/16 的 EACCES 修复）
  ///
  /// 记号只能证明「树换上了」，证明不了「树里是这套补丁」——安装最后一步
  /// 必须验内容：主线程 lib/index.js 与 worker 线程 lib/worker.cjs 都要有
  static const _patchNeedle = 'EOPNOTSUPP';

  /// 用前缀里的 sha256sum 算文件哈希；前缀缺这个命令时返回空串（不阻断流程）
  Future<String> _sha256Of(String path) async {
    try {
      // 必须用 run()：前缀二进制把库路径烤死在 Termux 原路径，不设
      // LD_LIBRARY_PATH 起不来；直接用 Process.run 会一直算出空 → runtime_sha
      // 永远 skipped，完整性锚点失效
      final p = await prefixPath();
      final r = await run('"$p/bin/sha256sum" "$path"',
          timeout: const Duration(seconds: 30));
      if (r.code != 0) return '';
      final out = r.output.trim();
      final sp = out.indexOf(' ');
      return (sp > 0 ? out.substring(0, sp) : out).toLowerCase();
    } catch (_) {
      return '';
    }
  }

  Future<bool> patchApplied() async {
    try {
      final rt = await runtimePath();
      final base = '$rt/node_modules/@deepseek-ai/dsh-session-persistence-jsonl/lib';
      final a = File('$base/index.js');
      final b = File('$base/worker.cjs');
      if (!await a.exists() || !await b.exists()) return false;
      final sa = await a.readAsString();
      final sb = await b.readAsString();
      return sa.contains(_patchNeedle) && sb.contains(_patchNeedle);
    } catch (_) {
      return false;
    }
  }

  /// 初始化流水（init.log）尾部：搭建/启动流程的关键步骤都记在这里，
  /// 排查「点了没反应」这类问题时随自检报告一起带走
  Future<String> initLogTail({int maxChars = 40000}) async {
    try {
      final files = await _files();
      final f = File('$files/init.log');
      if (!await f.exists()) return '';
      final text = await f.readAsString();
      if (text.length <= maxChars) return text;
      return text.substring(text.length - maxChars);
    } catch (_) {
      return '';
    }
  }

  /// 初始化过程的流水记录：出问题时用户能直接把文件发出来
  Future<void> trace(String msg) async {
    try {
      final files = await _files();
      await File('$files/init.log')
          .writeAsString('[${DateTime.now().toIso8601String()}] $msg\n',
              mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  /// 自检：把「能不能跑」的判据逐条落成文本
  Future<({bool ok, String output})> selfCheck() async {
    final buf = StringBuffer();
    final p = await prefixPath();
    final h = await homePath();
    final rt = await runtimePath();
    Future<void> probe(String label, String path) async {
      final ex = await File(path).exists();
      final ok = ex && await _executable(path);
      buf.writeln('$label: ${ok ? 'ok' : (ex ? '无执行权限' : '缺失')} ($path)');
    }

    await probe('bash', '$p/bin/bash');
    await probe('node', '$p/bin/node');
    await probe('tar', '$p/bin/tar');
    await probe('zstd', '$p/bin/zstd');
    await probe('prefixexec', '$p/lib/libwhale-prefixexec.so');
    await probe('dsh', await dshBin());
    buf.writeln('HOME: $h');
    buf.writeln('RUNTIME: $rt');
    final v = await run(
        '"' + p + '/bin/node" "' + rt + '/node_modules/.bin/dsh" --version 2>&1 | tail -1',
        timeout: const Duration(seconds: 30));
    buf.writeln('dsh --version: ${v.output.trim()}');
    final ok = await ready() && await deployed();
    return (ok: ok, output: buf.toString());
  }

  /// 重置：清掉运行时树与标记，下次进入时重新展开
  Future<void> reset() async {
    try {
      final rtRoot = Directory('${await _files()}/rt');
      if (await rtRoot.exists()) await rtRoot.delete(recursive: true);
      final h = await homePath();
      final marks = Directory('$h/.whaledock');
      if (await marks.exists()) await marks.delete(recursive: true);
    } catch (_) {}
  }
}
