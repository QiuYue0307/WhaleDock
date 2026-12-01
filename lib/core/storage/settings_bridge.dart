/// 存储模块对外出口
///
/// 迁移期转发到旧的 Store；后续拆成 SettingsStore / SessionPrefs / SecureStore
/// 时，调用方只改 import。
export '../../store.dart';
