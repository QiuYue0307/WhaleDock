import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 传感器中枢：全应用只订阅一次 `whaledock/sensors`，其余页面读这里
///
/// 之前余额卡片（WaveCard）与设置页各自去订阅同一个 EventChannel，
/// 原生侧只有一条通道，谁先注册谁独占，后注册的一方收不到事件——
/// 表现就是「彩蛋有时候完全没反应，日志里什么都没有」。
class SensorHub {
  SensorHub._();
  static final SensorHub instance = SensorHub._();

  /// 倾斜（-1.4~1.4）：驱动海面浪向
  final ValueNotifier<double> tilt = ValueNotifier<double>(0);

  /// 晃动强度（0~1）：驱动浪高
  final ValueNotifier<double> surge = ValueNotifier<double>(0);

  /// 合加速度方向：彩蛋期间米粒的重力方向
  final ValueNotifier<Offset> gravity = ValueNotifier<Offset>(Offset.zero);

  /// 原始事件流（type=gyro / accel，带 xyz）
  final StreamController<Map<dynamic, dynamic>> _raw =
      StreamController<Map<dynamic, dynamic>>.broadcast();
  Stream<Map<dynamic, dynamic>> get raw => _raw.stream;

  StreamSubscription<dynamic>? _sub;
  bool _started = false;
  bool get started => _started;

  void start() {
    if (_started) return;
    _started = true;
    try {
      _sub = const EventChannel('whaledock/sensors')
          .receiveBroadcastStream()
          .listen((dynamic event) {
        final map = event is Map ? event : null;
        if (map == null) return;
        _raw.add(map);
      }, onError: (_) {});
    } catch (_) {
      // 原生通道不存在（旧系统/测试环境）：保持静默，页面按无数据渲染
    }
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    _started = false;
  }
}
