import 'package:flutter/services.dart';

/// 目录选择：系统文件树选择器，不需要存储权限
class DirPicker {
  static const MethodChannel _ch = MethodChannel('whaledock/picker');

  static Future<String?> pick() async {
    try {
      return await _ch.invokeMethod<String>('pickDirectory');
    } catch (_) {
      return null;
    }
  }
}
