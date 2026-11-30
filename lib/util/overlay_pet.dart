import 'package:flutter/services.dart';

import 'perm.dart';

/// 宠物应用外显示：在桌面之上叠一个小鲸鲸
///
/// 需要「显示在其他应用上层」权限；没有权限时先弹系统授权页，
/// 授权回到应用后由开关再次点按启动。停止时窗口与通知一起收起。
class OverlayPet {
  static const MethodChannel _ch = MethodChannel('whaledock/perm');

  static Future<bool> isGranted() => Perm.overlayGranted();

  /// 启动；返回 false 表示权限不足或服务没起来
  static Future<bool> start() async {
    try {
      return await _ch.invokeMethod<bool>('overlayStart') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod<void>('overlayStop');
    } catch (_) {}
  }
}
