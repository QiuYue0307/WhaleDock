import 'package:flutter/services.dart';

/// 系统分享：把一段文字交给分享面板
///
/// 走原生 ACTION_SEND，不需要任何权限；用户自己选分享到哪里。
class Share {
  static const MethodChannel _ch = MethodChannel('whaledock/share');

  static Future<bool> text(String text) async {
    if (text.trim().isEmpty) return false;
    try {
      return await _ch.invokeMethod<bool>('text', {'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
