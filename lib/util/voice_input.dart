import 'package:flutter/services.dart';

import 'perm.dart';

/// 语音输入：调用系统识别器把一段话变成文字
///
/// 录音权限在第一次点按时才申请（对应功能当场出现，不做启动预申请）；
/// 识别期间由系统界面负责交互，取消或失败返回 null。
class VoiceInput {
  static const MethodChannel _ch = MethodChannel('whaledock/voice');

  static Future<String?> recognize() async {
    var granted = await Perm.recordAudioGranted();
    if (!granted) {
      granted = await Perm.requestRecordAudio();
    }
    if (!granted) return null;
    try {
      final text = await _ch.invokeMethod<String>('recognize');
      final t = (text ?? '').trim();
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }
}
