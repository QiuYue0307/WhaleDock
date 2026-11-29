import 'dart:io';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// 权限与系统设置入口：全部走 MainActivity 暴露的 channel
///
/// 用 channel 而不是第三方插件：少一个依赖，也少一次 Gradle 兼容性事故。
class Perm {
  static const _ch = MethodChannel('whaledock/perm');

  static Future<bool> notifyGranted() async {
    try {
      final v = await _ch.invokeMethod<bool>('notifyGranted');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestNotify() async {
    try {
      await _ch.invokeMethod<void>('requestNotify');
    } catch (_) {}
  }

  static Future<void> openAppSettings() async {
    try {
      await _ch.invokeMethod<void>('openAppSettings');
    } catch (_) {}
  }

  /// 电池优化列表：部分 ROM 打不开就退回应用详情页
  static Future<void> openBatterySettings() async {
    try {
      await _ch.invokeMethod<void>('openBatterySettings');
    } catch (_) {
      try {
        await launchUrl(
            Uri.parse('package:${Platform.isAndroid ? 'com.whaledock' : ''}'));
      } catch (_) {}
    }
  }

  /// 任务开始：起前台服务，切后台也不会被冻结
  /// 返回 false 表示前台服务没起来：任务能跑，但切后台可能被系统暂停
  static Future<bool> startWork(String title) async {
    try {
      await _ch.invokeMethod<void>('startWork', {'title': title});
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopWork() async {
    try {
      await _ch.invokeMethod<void>('stopWork');
    } catch (_) {}
  }

  /// 返回键回桌面：不退出、不杀后台，引擎继续跑
  static Future<void> moveToBack() async {
    try {
      await _ch.invokeMethod<void>('moveToBack');
    } catch (_) {}
  }

  /// 任务完成通知
  static Future<void> notifyDone(String title, String body) async {
    try {
      await _ch.invokeMethod<void>('notify', {'title': title, 'body': body});
    } catch (_) {}
  }
}
