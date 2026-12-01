import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 文件相关：外部目录、写导出包、保存图片到相册、分享文件
///
/// 原生实现在 MainActivity 的 `whaledock/files` 通道。以前原生侧没注册这个通道，
/// 这里又把异常全部吞掉，界面只表现为「保存失败/没有反应」；现在失败会记录
/// [lastError] 并打到调试日志，调用方可以把原因展示给用户。
class FileService {
  static const MethodChannel _ch = MethodChannel('whaledock/files');

  /// 最近一次失败的原因；空串表示上一次调用成功
  static String lastError = '';

  static void clearError() => lastError = '';

  /// 把原生异常翻成能直接展示的一句话
  static String _reason(Object e) {
    if (e is PlatformException) {
      final msg = (e.message ?? '').trim();
      if (msg.isNotEmpty) return msg;
      final details = (e.details ?? '').toString().trim();
      if (details.isNotEmpty) return details;
      return '系统调用失败（${e.code}）';
    }
    if (e is MissingPluginException) return '原生文件通道不可用，请重新安装应用';
    return '$e';
  }

  static String _fail(String method, Object e) {
    final reason = _reason(e);
    lastError = reason;
    debugPrint('[files] $method 失败：$reason');
    return reason;
  }

  /// 应用外部目录（getExternalFilesDir），失败回退应用私有目录
  static Future<String> externalDir() async {
    clearError();
    try {
      return await _ch.invokeMethod<String>('externalDir') ?? '';
    } catch (e) {
      _fail('externalDir', e);
      return '';
    }
  }

  /// 把二进制写进应用外部目录的 exports/，返回绝对路径
  static Future<String> writeExport(String name, Uint8List bytes) async {
    clearError();
    try {
      return await _ch.invokeMethod<String>('writeExport', {
            'name': name,
            'base64': base64Encode(bytes),
          }) ??
          '';
    } catch (e) {
      _fail('writeExport', e);
      return '';
    }
  }

  /// 保存图片到系统相册；返回空串表示失败，原因见 [lastError]
  static Future<String> saveImage(Uint8List bytes, String name) async {
    clearError();
    try {
      return await _ch.invokeMethod<String>('saveImage', {
            'name': name,
            'base64': base64Encode(bytes),
          }) ??
          '';
    } catch (e) {
      _fail('saveImage', e);
      return '';
    }
  }

  /// 调起系统分享面板；返回 false 表示没调起，原因见 [lastError]
  static Future<bool> shareFile(
    String path, {
    String mime = 'application/zip',
  }) async {
    clearError();
    try {
      return await _ch.invokeMethod<bool>('shareFile', {
            'path': path,
            'mime': mime,
          }) ??
          false;
    } catch (e) {
      _fail('shareFile', e);
      return false;
    }
  }
}
