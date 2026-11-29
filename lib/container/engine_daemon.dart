import 'dart:io';

import 'package:flutter/services.dart';

/// 引擎前台 Service 的拉起/停止入口
///
/// 引擎进程归安卓 Service 所有（独立进程 :engine），App 只负责叫它起来或停下；
/// 真正的启动命令与状态标记都在 Service 侧（DshEngineService.kt），
/// Dart 这边只能读 `.whaledock` 下的标记来判断是否就绪。
class EngineDaemon {
  static const MethodChannel _ch = MethodChannel('whaledock/perm');

  /// 非安卓（桌面/测试）没有这个 Service，退回原来的进程模式
  static bool get enabled => Platform.isAndroid;

  static Future<void> start() async {
    await _ch.invokeMethod<void>('engineStart');
  }

  static Future<void> stop() async {
    await _ch.invokeMethod<void>('engineStop');
  }
}
