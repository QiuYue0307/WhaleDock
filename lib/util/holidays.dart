import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../container/runtime_env.dart';
import 'http.dart';

/// 一年的法定节假日表
///
/// 数据来源是国务院办公厅每年的放假通知（由公开仓库 holiday-cn 整理成 JSON）。
/// 高峰计费只认「工作日」：法定节假日全天算低谷，调休上班日算工作日——
/// 只判周末是不够的，春节、国庆那几天会被误报成高峰（实际半价）。
class HolidayYear {
  final int year;
  final Set<String> offDays;

  /// 调休上班日（周末但要上班）：这些日子按工作日算
  final Set<String> workDays;
  final String source;

  const HolidayYear({
    required this.year,
    required this.offDays,
    required this.workDays,
    this.source = 'bundled',
  });

  static HolidayYear? parse(String raw, {String source = 'remote'}) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      final y = (j['year'] as num?)?.toInt();
      final days = j['days'];
      if (y == null || days is! List) return null;
      final off = <String>{};
      final work = <String>{};
      for (final d in days) {
        if (d is! Map) continue;
        final date = d['date']?.toString() ?? '';
        if (date.length != 10) continue;
        // 只收本年份、格式正确的日期，防止上游把别的年份塞进来
        if (!date.startsWith('$y-')) continue;
        if (d['isOffDay'] == true) {
          off.add(date);
        } else {
          work.add(date);
        }
      }
      // 合理性校验：法定节假日一年至少二十来天，条目少得离谱就当没取到
      if (off.length < 10 || off.length > 60) return null;
      return HolidayYear(year: y, offDays: off, workDays: work, source: source);
    } catch (_) {
      return null;
    }
  }
}

/// 节假日表的加载与缓存
///
/// 优先级：磁盘缓存 → 随包内置 → 联网获取。取不到就降级为「只判周末」，
/// 功能不中断，界面如实说明当前是按工作日算的。
class Holidays {
  Holidays._();

  static final Map<int, HolidayYear> _cache = {};
  static bool _loading = false;
  static String _status = '';

  /// 当前生效的说明文案（弹窗里显示）
  static String get status => _status;

  static HolidayYear? table(int year) => _cache[year];

  /// 该日期是否法定节假日（true=低谷全天）
  static bool? isOffDay(DateTime bj) {
    final t = table(bj.year);
    if (t == null) return null;
    return t.offDays.contains(_key(bj));
  }

  /// 该日期是否调休上班日
  static bool isMakeUpWorkday(DateTime bj) {
    final t = table(bj.year);
    if (t == null) return false;
    return t.workDays.contains(_key(bj));
  }

  static String _key(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  static Future<File> _cacheFile(int year) async {
    final home = await RuntimeEnv.instance.homePath();
    final dir = Directory('$home/.whaledock/holidays');
    await dir.create(recursive: true);
    return File('${dir.path}/$year.json');
  }

  /// 确保 [year] 的表可用：没有就依次尝试缓存、内置、联网
  ///
  /// 触发条件是「拿不到当年的表就再取一次」，不绑死在元旦：
  /// 放假通知通常提前发布，新年份一发布下次启动就能取到。
  static Future<void> ensure(int year) async {
    if (_cache.containsKey(year) || _loading) return;
    _loading = true;
    try {
      // 1. 磁盘缓存
      try {
        final f = await _cacheFile(year);
        if (await f.exists()) {
          final t = HolidayYear.parse(await f.readAsString(), source: 'cached');
          if (t != null && t.year == year) {
            _cache[year] = t;
            _status = '$year（本地缓存）';
            return;
          }
        }
      } catch (_) {}

      // 2. 随包内置
      try {
        final raw = await rootBundle.loadString('assets/holidays/$year.json');
        final t = HolidayYear.parse(raw);
        if (t != null && t.year == year) {
          _cache[year] = t;
          _status = '$year（内置）';
          _save(year, raw);
          return;
        }
      } catch (_) {}

      // 3. 联网获取
      final raw = await _fetch(year);
      final t = raw == null ? null : HolidayYear.parse(raw, source: 'remote');
      if (t != null && t.year == year) {
        _cache[year] = t;
        _status = '$year（官方放假通知）';
        _save(year, raw!);
        return;
      }
      _status = '未获取，按工作日计算';
    } finally {
      _loading = false;
    }
  }

  static Future<void> _save(int year, String raw) async {
    try {
      final f = await _cacheFile(year);
      await f.writeAsString(raw, flush: true);
    } catch (_) {}
  }

  static Future<String?> _fetch(int year) async {
    HttpClient? c;
    try {
      c = await newHttpClient();
      final req = await c.getUrl(Uri.parse(
          'https://raw.githubusercontent.com/NateScarlet/holiday-cn/'
          'master/$year.json'));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      final text = await resp.transform(utf8.decoder).join();
      return text;
    } catch (_) {
      return null;
    } finally {
      c?.close(force: true);
    }
  }
}
