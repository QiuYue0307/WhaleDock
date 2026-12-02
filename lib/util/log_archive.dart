import 'dart:convert';
import 'dart:io';

import '../container/runtime_env.dart';

/// 一条归档日志
class LogEntry {
  final String service;
  final String action;
  final String path;
  final DateTime time;
  final int bytes;
  const LogEntry({
    required this.service,
    required this.action,
    required this.path,
    required this.time,
    required this.bytes,
  });
}

/// 日志归档：所有操作与服务的完整输出落盘，按量上限清掉最早的
///
/// 目录：`~/.whaledock/logs/<服务>/<操作>-<时间戳>.log`
/// - 服务：engine 引擎 / deploy 部署 / qq 协议端 / astrbot / system 其他
/// - 操作：start / stop / build / deploy / install / update / diagnose
///
/// 之前日志页只读脚本目录里的几个 `.*.log`，引擎日志根本不在那里，
/// 于是永远是「暂无内容 / 0MB」；失败现场也没人保存，重来一次就没了
class LogArchive {
  /// 单文件上限：超了就只留末尾，避免一次刷屏把磁盘吃掉
  static const maxFileBytes = 2 * 1024 * 1024;

  /// 归档总量上限：超了从最早的开始删
  static const maxTotalBytes = 100 * 1024 * 1024;

  static Future<String> baseDir() async {
    final home = await RuntimeEnv.instance.homePath();
    return '$home/.whaledock/logs';
  }

  static String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}'
        '${two(t.minute)}${two(t.second)}';
  }

  /// 新建一份日志文件（先建空文件），返回路径；后续用 append 往里写
  static Future<String> create(String service, String action) async {
    final dir = Directory('${await baseDir()}/$service');
    await dir.create(recursive: true);
    final t = DateTime.now();
    var path = '${dir.path}/${action}-${_stamp(t)}.log';
    // 同一秒内重复创建时补序号，避免两份日志互相覆盖
    var i = 1;
    while (await File(path).exists()) {
      path = '${dir.path}/${action}-${_stamp(t)}-$i.log';
      i++;
    }
    await File(path).writeAsString('');
    return path;
  }

  /// 一次性保存整份文本（失败日志必须存）
  static Future<String> save(
    String service,
    String action,
    String text,
  ) async {
    final path = await create(service, action);
    await append(path, text);
    return path;
  }

  /// 追加写入，并压到单文件上限（只留末尾）
  static Future<void> append(String path, String chunk) async {
    if (path.isEmpty || chunk.isEmpty) return;
    try {
      final f = File(path);
      if (!await f.exists()) return;
      await f.writeAsString(chunk, mode: FileMode.append, flush: true);
      final st = await f.stat();
      if (st.size > maxFileBytes) {
        // 按字节裁尾巴：用字符下标套字节上限时，中文日志（1 字 3 字节）会算出
        // 负的 start，substring 抛 RangeError 被吞掉 → 文件永不裁剪，
        // 每次追加还整文件读一遍，最后把磁盘吃满
        final bytes = await f.readAsBytes();
        final keep = maxFileBytes ~/ 2;
        final start = bytes.length > keep ? bytes.length - keep : 0;
        // 从下一个换行开始留，避免切开半个多字节字符
        var from = start;
        for (var k = start; k < bytes.length && k < start + 4; k++) {
          if (bytes[k] == 0x0A) {
            from = k + 1;
            break;
          }
        }
        final kept =
            utf8.decode(bytes.sublist(from), allowMalformed: true);
        await f.writeAsString(kept, flush: true);
      }
    } catch (_) {}
  }

  /// 读取末尾 [maxBytes] 字节（日志框只显示末尾，复制走全文）
  static Future<String> tail(String path, {int maxBytes = 200000}) async {
    try {
      final f = File(path);
      if (!await f.exists()) return '';
      final st = await f.stat();
      if (st.size <= maxBytes) return await f.readAsString();
      final raf = await f.open();
      try {
        await raf.setPosition(st.size - maxBytes);
        final bytes = await raf.read(maxBytes);
        return utf8.decode(bytes, allowMalformed: true);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return '';
    }
  }

  static Future<List<LogEntry>> list() async {
    final root = Directory(await baseDir());
    if (!await root.exists()) return const [];
    final out = <LogEntry>[];
    try {
      await for (final s in root.list(followLinks: false)) {
        if (s is! Directory) continue;
        final service = s.path.split('/').last;
        await for (final f in s.list(followLinks: false)) {
          if (f is! File || !f.path.endsWith('.log')) continue;
          final name = f.path.split('/').last;
          final duty = name.split('-').first;
          final st = await f.stat();
          // 空文件是失败/中断留下的假条目：清掉，不列出来
          if (st.size == 0) {
            try {
              await f.delete();
            } catch (_) {}
            continue;
          }
          out.add(LogEntry(
            service: service,
            action: duty,
            path: f.path,
            time: st.modified,
            bytes: st.size,
          ));
        }
      }
    } catch (_) {}
    out.sort((a, b) => b.time.compareTo(a.time));
    return out;
  }

  /// 按量清理：总量超过上限时，从最早的开始删
  static Future<void> prune() async {
    try {
      final entries = await list();
      var total = 0;
      for (final e in entries) {
        total += e.bytes;
      }
      if (total <= maxTotalBytes) return;
      // entries 已按时间倒序：从末尾（最早）删起
      for (final e in entries.reversed) {
        if (total <= maxTotalBytes) break;
        try {
          await File(e.path).delete();
          total -= e.bytes;
        } catch (_) {}
      }
    } catch (_) {}
  }
}
