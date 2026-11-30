import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// 文件相关：外部目录、写导出包、分享文件
class FileService {
  static const MethodChannel _ch = MethodChannel('whaledock/files');

  static Future<String> externalDir() async {
    try {
      return await _ch.invokeMethod<String>('externalDir') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 把二进制写进应用外部目录的 exports/，返回绝对路径
  static Future<String> writeExport(String name, Uint8List bytes) async {
    try {
      return await _ch.invokeMethod<String>('writeExport', {
            'name': name,
            'base64': base64Encode(bytes),
          }) ??
          '';
    } catch (_) {
      return '';
    }
  }

  /// 保存图片到系统相册；返回空串表示失败
  static Future<String> saveImage(Uint8List bytes, String name) async {
    try {
      return await _ch.invokeMethod<String>('saveImage', {
            'name': name,
            'base64': base64Encode(bytes),
          }) ??
          '';
    } catch (_) {
      return '';
    }
  }

  static Future<bool> shareFile(
    String path, {
    String mime = 'application/zip',
  }) async {
    try {
      return await _ch.invokeMethod<bool>('shareFile', {
            'path': path,
            'mime': mime,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
