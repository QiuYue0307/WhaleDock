import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'image_attach.dart';

/// 拍照：调系统相机拍一张，取回图片字节
///
/// 走系统相机 Intent，不需要申请相机权限；返回的是相机预览尺寸的缩略图，
/// 用于对话里快速发图，不做原图导出。
class CameraCapture {
  static const MethodChannel _ch = MethodChannel('whaledock/picker');

  static Future<PickedImage?> take() async {
    try {
      final raw = await _ch.invokeMapMethod<String, dynamic>('takePhoto');
      if (raw == null) return null;
      final b64 = raw['base64']?.toString() ?? '';
      if (b64.isEmpty) return null;
      return PickedImage(
        bytes: base64Decode(b64),
        mime: raw['mime']?.toString() ?? 'image/jpeg',
      );
    } catch (_) {
      return null;
    }
  }
}
