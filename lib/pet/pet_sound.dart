import 'package:flutter/services.dart';

/// 挂件音效：按压、等待确认、请求结束、彩蛋
///
/// 音效文件随包分发；播放交给原生 MediaPlayer，失败静默——声音缺失不该影响挂件动作。
class PetSound {
  static const MethodChannel _ch = MethodChannel('whaledock/sound');

  static Future<void> play(String name) async {
    try {
      await _ch.invokeMethod<void>('play', {'name': name});
    } catch (_) {}
  }

  static Future<void> poke() => play('poke');
  static Future<void> approve() => play('approve');
  static Future<void> ask() => play('ask');
  static Future<void> cost() => play('cost');
  static Future<void> taskEnd() => play('task_end');
}
