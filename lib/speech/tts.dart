import 'package:flutter/services.dart';

/// 语音朗读：把文字念出来
///
/// 走系统自带的 TTS，不联网、不额外花钱，装上中文语音包就能念。各厂商引擎
/// 的脾气差得很远（缺中文包、朗读中再开口会叠音、超长文本直接卡住不回调），
/// 所以这一层统一兜住：初始化失败不抛异常，朗读失败静默降级，
/// 界面只看 [ready] 决定要不要提示用户。
///
/// 实现走原生通道 `whaledock/tts`，与传感器通道同一思路：不引 flutter_tts
/// ——该插件 4.2.5 的 Android 端用 Kotlin 2.2 元数据编译，本项目模板的
/// Kotlin 版本较旧，编译期就会报 incompatible metadata。
class TtsService {
  TtsService._();

  static final TtsService instance = TtsService._();

  static const MethodChannel _ch = MethodChannel('whaledock/tts');

  /// 语速可调范围，与语音设置页的滑块保持一致
  static const double minRate = 0.2;
  static const double maxRate = 1.0;

  /// 单次朗读的字数上限
  ///
  /// 部分引擎（三星、部分 MTK 机型）拿到几千字的文本会一直停在「准备中」，
  /// 之后再也不回调完成，表现就是点了没声音、再点也没反应，只能杀进程。
  /// 截到 800 字既覆盖绝大多数回复，也把这类引擎从坑里绕开。
  static const int _maxChars = 800;

  Future<void>? _initializing;
  bool _ready = false;
  bool _speaking = false;
  double _rate = 0.5;

  bool get ready => _ready;

  /// 朗读进行中，供界面显示状态、决定按钮是否可点
  bool get speaking => _speaking;

  double get rate => _rate;

  /// 幂等初始化：页面反复进入、状态重建都会调到，只真正执行一次；
  /// 失败时清缓存，下次调用还能重试（比如用户刚装好中文语音包）
  Future<void> init() {
    _initializing ??= _init().whenComplete(() {
      if (!_ready) _initializing = null;
    });
    return _initializing!;
  }

  Future<void> _init() async {
    try {
      final ok = await _ch.invokeMethod<bool>('init') ?? false;
      _ready = ok;
      if (ok) {
        await _ch.invokeMethod<bool>('setRate', {'rate': _rate});
      }
    } on PlatformException {
      _ready = false;
    } on MissingPluginException {
      _ready = false;
    }
  }

  Future<void> speak(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (!_ready) await init();
    if (!_ready) return;
    try {
      _speaking =
          await _ch.invokeMethod<bool>('speak', {
            'text': _clip(trimmed),
            'rate': _rate,
          }) ??
          false;
    } on PlatformException {
      _speaking = false;
    }
  }

  /// 按字符（不是 UTF-16 码元）截断，避免把 emoji 的代理对切坏
  String _clip(String text) {
    final runes = text.runes;
    if (runes.length <= _maxChars) return text;
    return '${String.fromCharCodes(runes.take(_maxChars))}…';
  }

  Future<void> stop() async {
    try {
      await _ch.invokeMethod<bool>('stop');
    } catch (_) {
      // 引擎没就绪时停止失败没有意义，静默即可
    }
    _speaking = false;
  }

  Future<void> setRate(double value) async {
    _rate = value.clamp(minRate, maxRate).toDouble();
    if (!_ready) return;
    try {
      await _ch.invokeMethod<bool>('setRate', {'rate': _rate});
    } catch (_) {}
  }

  void dispose() {
    _speaking = false;
    stop();
  }
}
