import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// 通过系统文件选择器选一张图片
///
/// 走原生通道（ACTION_OPEN_DOCUMENT），不需要存储权限；图片以 base64 交给对话，
/// 超过 12MB 的图在原生侧直接被拒，避免一条消息大到没有意义。
class PickedImage {
  final Uint8List bytes;
  final String mime;

  const PickedImage({required this.bytes, required this.mime});
}

class ImageAttach {
  static const MethodChannel _ch = MethodChannel('whaledock/picker');

  /// 用户取消或失败时返回 null
  static Future<PickedImage?> pick() async {
    try {
      final raw = await _ch.invokeMapMethod<String, dynamic>('pickImage');
      if (raw == null) return null;
      final base64 = raw['base64']?.toString() ?? '';
      if (base64.isEmpty) return null;
      return PickedImage(
        bytes: base64Decode(base64),
        mime: raw['mime']?.toString() ?? 'image/*',
      );
    } catch (_) {
      return null;
    }
  }
}
