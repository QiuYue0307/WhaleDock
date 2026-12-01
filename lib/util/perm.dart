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

  /// 请求「本应用」的电池优化豁免
  ///
  /// 原生侧按顺序尝试：只针对鲸坞的豁免确认框 → 电池优化列表 → 应用详情页。
  /// 不再直接跳「所有应用」的列表，免得用户还要自己找鲸坞。
  static Future<void> requestBatteryExempt() async {
    try {
      await _ch.invokeMethod<void>('openBatterySettings');
    } catch (_) {
      try {
        await launchUrl(
          Uri.parse('package:${Platform.isAndroid ? 'com.whaledock' : ''}'),
        );
      } catch (_) {}
    }
  }

  /// 兼容旧调用名
  static Future<void> openBatterySettings() => requestBatteryExempt();

  /// 本应用是否已豁免电池优化；引擎保活的前提
  static Future<bool> batteryExempt() async {
    try {
      final v = await _ch.invokeMethod<bool>('batteryExempt');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 本应用的通知设置页（不是「所有应用」的通知列表）
  static Future<void> openNotificationSettings() async {
    try {
      await _ch.invokeMethod<void>('openNotificationSettings');
    } catch (_) {}
  }

  /// 悬浮窗权限：宠物在 App 外显示、引擎保活提示都需要
  static Future<bool> overlayGranted() async {
    try {
      final v = await _ch.invokeMethod<bool>('overlayGranted');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 录音权限：语音输入需要，点按语音按钮时才申请
  static Future<bool> recordAudioGranted() async {
    try {
      final v = await _ch.invokeMethod<bool>('recordAudioGranted');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestRecordAudio() async {
    try {
      final v = await _ch.invokeMethod<bool>('requestRecordAudio');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 无障碍服务是否已开启（手机操控的前提）
  static Future<bool> accessibilityReady() async {
    try {
      final v = await _ch.invokeMethod<bool>('accessibilityReady');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 打开系统无障碍设置：Android 不允许应用直接开启，只能引导用户去开
  static Future<void> openAccessibilitySettings() async {
    try {
      await _ch.invokeMethod<void>('openAccessibilitySettings');
    } catch (_) {}
  }

  /// 文件访问：打开应用详情页（含存储占用），打不开再退系统存储设置
  static Future<void> openStorageSettings() async {
    try {
      await _ch.invokeMethod<void>('openStorageSettings');
    } catch (_) {
      await openAppSettings();
    }
  }

  static Future<void> requestOverlay() async {
    try {
      await _ch.invokeMethod<void>('requestOverlay');
    } catch (_) {}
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
