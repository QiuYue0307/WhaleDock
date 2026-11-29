import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 余额观测记账
///
/// 逻辑移植自 DeepSeek-Balance-Whale-Widget 的 `lib/accounting.mjs`
/// （MIT License，Copyright (c) 2026 MeteorNOX）。
///
/// 余额接口不是交易流水，因此采用观测口径：余额下降记为消费，余额上升单独记为
/// 充值或赠金，两者互不抵消。金额以 1e8 为单位做整数运算，避免浮点累计误差。
class Accounting {
  static const int _scale = 100000000;
  static const int _version = 1;

  /// 北京时间的日期字符串 yyyy-MM-dd
  static String beijingDay([DateTime? t]) {
    final bj = (t ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
    final y = bj.year.toString().padLeft(4, '0');
    final m = bj.month.toString().padLeft(2, '0');
    final d = bj.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static int _units(num value) => (value * _scale).round();
  static double _money(int units) => units / _scale;

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/accounting.json');
  }

  static Future<Map<String, dynamic>> _load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return <String, dynamic>{};
      final raw = await f.readAsString();
      if (raw.trim().isEmpty) return <String, dynamic>{};
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic> && data['version'] == _version) {
        return data;
      }
    } catch (_) {}
    return <String, dynamic>{};
  }

  static Future<void> _save(Map<String, dynamic> data) async {
    try {
      final f = await _file();
      // 原子写：先写临时文件再 rename，中途被杀也不会留下半个 JSON 被当成「清零」
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  // observe() 是「读文件→改内存→整文件覆盖写」，多个入口（60 秒 ticker、
  // 切 tab、手动查询）可以同时触发。这里用一把进程内锁把所有观察串行化，
  // 避免丢笔、重复记一笔，或读到半个 JSON。
  static Future<void> _pending = Future.value();
  static Future<DaySummary?> _enqueueObserve(
      double balance, String currency, String scope, DateTime? at) {
    final next = _pending.then((_) => _observeInner(balance, currency, scope, at));
    _pending = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// 记录一次余额观测，返回当天的汇总
  static Future<DaySummary?> observe({
    required double balance,
    String currency = 'CNY',
    String scope = 'default',
    DateTime? at,
  }) {
    // 非法值直接拒绝：NaN/Infinity 会让 _units 的 round 抛异常
    if (!balance.isFinite || balance < 0) {
      return Future.value(null);
    }
    return _enqueueObserve(balance, currency, scope, at);
  }

  static Future<DaySummary?> _observeInner(
    double balance, String currency, String scope, DateTime? at) async {
    final now = at ?? DateTime.now();
    final day = beijingDay(now);
    final units = _units(balance);
    final cur = currency.toUpperCase();
    final context = '$scope-$cur';

    final data = await _load();
    data['version'] = _version;
    final books = (data['books'] as Map?)?.cast<String, dynamic>() ??
        <String, dynamic>{};
    data['books'] = books;
    final book = (books[context] as Map?)?.cast<String, dynamic>() ??
        <String, dynamic>{'currency': cur, 'days': <String, dynamic>{}};
    books[context] = book;
    final days = (book['days'] as Map?)?.cast<String, dynamic>() ??
        <String, dynamic>{};
    book['days'] = days;

    final lastAt = book['lastAt'];
    final nowMs = now.millisecondsSinceEpoch;
    // 忽略重复与乱序观测，避免把旧样本当成新观测
    if (lastAt is int && nowMs <= lastAt) {
      return _summaryOf(days[day], day);
    }

    data['active'] = context;
    final row = (days[day] as Map?)?.cast<String, dynamic>();
    if (row == null) {
      days[day] = <String, dynamic>{
        'day': day,
        'firstAt': nowMs,
        'lastAt': nowMs,
        'openingUnits': units,
        'lastUnits': units,
        'debitUnits': 0,
        'creditUnits': 0,
      };
    } else {
      final prev = (row['lastUnits'] as num?)?.toInt() ?? units;
      final delta = prev - units;
      if (delta > 0) {
        row['debitUnits'] = ((row['debitUnits'] as num?)?.toInt() ?? 0) + delta;
      }
      if (delta < 0) {
        row['creditUnits'] =
            ((row['creditUnits'] as num?)?.toInt() ?? 0) - delta;
      }
      row['lastUnits'] = units;
      row['lastAt'] = nowMs;
      days[day] = row;
    }
    book['lastAt'] = nowMs;

    await _save(data);
    return _summaryOf(days[day], day);
  }

  static DaySummary? _summaryOf(dynamic rawRow, String day) {
    if (rawRow is! Map) return null;
    final row = rawRow.cast<String, dynamic>();
    final debit = (row['debitUnits'] as num?)?.toInt() ?? 0;
    final credit = (row['creditUnits'] as num?)?.toInt() ?? 0;
    return DaySummary(
      day: day,
      amount: _money(debit),
      opening: _money((row['openingUnits'] as num?)?.toInt() ?? 0),
      current: _money((row['lastUnits'] as num?)?.toInt() ?? 0),
      decrease: _money(debit),
      increase: _money(credit),
      needsReview: credit > 0,
    );
  }

  /// 指定日期的汇总
  static Future<DaySummary?> summary(String day) async {
    final data = await _load();
    final active = data['active'];
    final books = (data['books'] as Map?)?.cast<String, dynamic>();
    final book = (books?[active] as Map?)?.cast<String, dynamic>();
    final days = (book?['days'] as Map?)?.cast<String, dynamic>();
    if (days == null) return null;
    return _summaryOf(days[day], day);
  }

  /// 最近若干天的汇总，按日期倒序
  static Future<List<DaySummary>> recent({int days = 7}) async {
    final data = await _load();
    final active = data['active'];
    final books = (data['books'] as Map?)?.cast<String, dynamic>();
    final book = (books?[active] as Map?)?.cast<String, dynamic>();
    final rows = (book?['days'] as Map?)?.cast<String, dynamic>();
    if (rows == null) return const [];
    final keys = rows.keys.toList()..sort();
    final tail = keys.length > days ? keys.sublist(keys.length - days) : keys;
    final out = <DaySummary>[];
    for (final k in tail.reversed) {
      final s = _summaryOf(rows[k], k);
      if (s != null) out.add(s);
    }
    return out;
  }

  /// 全部记录合计
  static Future<({double amount, int dayCount})> total() async {
    final list = await recent(days: 100000);
    var sum = 0.0;
    for (final d in list) {
      sum += d.amount;
    }
    return (amount: sum, dayCount: list.length);
  }
}

/// 单日记账汇总
class DaySummary {
  final String day;
  final double amount;
  final double opening;
  final double current;
  final double decrease;
  final double increase;
  final bool needsReview;

  const DaySummary({
    required this.day,
    required this.amount,
    required this.opening,
    required this.current,
    required this.decrease,
    required this.increase,
    required this.needsReview,
  });
}
