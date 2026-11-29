import 'holidays.dart';

/// DeepSeek 计费时段
///
/// 官方口径（api-docs.deepseek.com 定价页）：空闲时段价格为高峰时段价格的一半；
/// 北京时间周一至周五（不含中国法定节假日）09:00-12:00、14:00-18:00 为高峰时段；
/// 其余时段，包括周末及中国法定节假日全天均为空闲时段。调休上班日按工作日算。
class PeakPricing {
  /// 北京时间（固定 UTC+8）
  ///
  /// 用 epoch 毫秒加偏移，再按 UTC 读出字段：这样得到的是「北京时间的墙上时间」，
  /// 与设备时区、`toUtc()` 的语义都无关。
  /// 旧实现是 `DateTime.now().toUtc().add(8h)`，真机上出现过偏移被重复计算、
  /// 半夜显示「距高峰 2 小时」的情况——那种写法依赖太多前提，不该再用。
  static DateTime beijing([DateTime? now]) {
    final ms = (now ?? DateTime.now()).millisecondsSinceEpoch +
        const Duration(hours: 8).inMilliseconds;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  static bool isWeekend(DateTime d) => d.weekday >= DateTime.saturday;

  /// 工作日高峰时段（只看钟点，不看日期）
  static bool _peakByClock(DateTime bj) {
    final m = bj.hour * 60 + bj.minute;
    return (m >= 9 * 60 && m < 12 * 60) || (m >= 14 * 60 && m < 18 * 60);
  }

  /// 判断给定时刻是否处于高峰时段（bj 必须是北京时间）
  static bool isPeak(DateTime bj) {
    // 调休上班日：按工作日算
    if (Holidays.isMakeUpWorkday(bj)) return _peakByClock(bj);
    // 法定节假日：全天低谷
    if (Holidays.isOffDay(bj) == true) return false;
    if (isWeekend(bj)) return false;
    return _peakByClock(bj);
  }

  /// 下一个时段切换点
  ///
  /// 工作日切换点出现在 00:00、09:00、12:00、14:00、18:00；
  /// 节假日与周末在 00:00 切换，因此一并检查。逐日推进，节假日表覆盖不到的
  /// 日子按「只判周末」处理，不会算错方向。
  static DateTime? nextSwitch(DateTime bj) {
    final nowPeak = isPeak(bj);
    final base = DateTime.utc(bj.year, bj.month, bj.day);
    for (var day = 0; day <= 10; day++) {
      final d = base.add(Duration(days: day));
      for (final minutes in const [0, 9 * 60, 12 * 60, 14 * 60, 18 * 60]) {
        final t = d.add(Duration(minutes: minutes));
        if (!t.isAfter(bj)) continue;
        if (isPeak(t) != nowPeak) return t;
      }
    }
    return null;
  }

  static PeakWindow current([DateTime? now]) {
    final bj = beijing(now);
    final peak = isPeak(bj);
    final next = nextSwitch(bj);
    return PeakWindow(
      peak: peak,
      remain: next == null ? Duration.zero : next.difference(bj),
      nextAt: next,
      now: bj,
    );
  }
}

class PeakWindow {
  final bool peak;
  final Duration remain;
  final DateTime? nextAt;
  final DateTime now;
  const PeakWindow({
    required this.peak,
    required this.remain,
    required this.now,
    this.nextAt,
  });

  /// 形如「空闲时段 · 距高峰还有 10 小时 11 分」
  String get label {
    if (nextAt == null) return peak ? '高峰时段' : '空闲时段';
    final target = peak ? '空闲' : '高峰';
    final h = remain.inHours;
    final m = remain.inMinutes % 60;
    final left = h > 0 ? '$h 小时 $m 分' : '$m 分';
    return '${peak ? '高峰时段' : '空闲时段'} · 距$target还有 $left';
  }

  /// 北京时间的「时:分:秒」（弹窗大字用）
  String get clock {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
  }

  /// 北京时间的日期
  String get dateLabel {
    const week = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    String two(int v) => v.toString().padLeft(2, '0');
    return '${now.year}-${two(now.month)}-${two(now.day)} ${week[now.weekday - 1]}';
  }

  /// 下一个切换点的可读时间
  String get nextLabel {
    final t = nextAt;
    if (t == null) return '—';
    String two(int v) => v.toString().padLeft(2, '0');
    final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
    final hm = '${two(t.hour)}:${two(t.minute)}';
    return sameDay ? hm : '${two(t.month)}-${two(t.day)} $hm';
  }
}
