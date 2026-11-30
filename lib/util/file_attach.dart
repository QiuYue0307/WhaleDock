import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// 通过系统文件选择器选一个文件
///
/// 走 ACTION_OPEN_DOCUMENT，不需要存储权限；超过 20MB 的文件在原生侧直接拒绝。
class PickedFile {
  final Uint8List bytes;
  final String name;
  final String mime;

  const PickedFile({
    required this.bytes,
    required this.name,
    required this.mime,
  });

  String get sizeLabel {
    final b = bytes.length;
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class FileAttach {
  static const MethodChannel _ch = MethodChannel('whaledock/picker');

  static Future<PickedFile?> pick() async {
    try {
      final raw = await _ch.invokeMapMethod<String, dynamic>('pickFile');
      if (raw == null) return null;
      final data = raw['base64']?.toString() ?? '';
      if (data.isEmpty) return null;
      return PickedFile(
        bytes: base64Decode(data),
        name: raw['name']?.toString() ?? 'file',
        mime: raw['mime']?.toString() ?? 'application/octet-stream',
      );
    } catch (_) {
      return null;
    }
  }
}
