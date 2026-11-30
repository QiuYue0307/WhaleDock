import 'package:flutter/services.dart';

/// 手机操控：无障碍服务提供的读屏与动作
///
/// 需要在系统设置里手动开启服务（Android 不允许应用直接开启无障碍）；
/// 未开启时所有调用返回失败或提示文本，不会抛异常。
class PhoneControl {
  static const MethodChannel _ch = MethodChannel('whaledock/perm');

  static Future<bool> ready() async {
    try {
      return await _ch.invokeMethod<bool>('accessibilityReady') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openSettings() async {
    try {
      await _ch.invokeMethod<void>('openAccessibilitySettings');
    } catch (_) {}
  }

  static Future<String> screen() async {
    try {
      return await _ch.invokeMethod<String>('phoneScreen') ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<bool> tap(double x, double y) async {
    try {
      return await _ch.invokeMethod<bool>('phoneTap', {'x': x, 'y': y}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> swipe(double x1, double y1, double x2, double y2) async {
    try {
      return await _ch.invokeMethod<bool>('phoneSwipe', {
            'x1': x1,
            'y1': y1,
            'x2': x2,
            'y2': y2,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> global(String action) async {
    try {
      return await _ch.invokeMethod<bool>('phoneGlobal', {'action': action}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> typeText(String text) async {
    try {
      return await _ch.invokeMethod<bool>('phoneType', {'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
