/// 应用版本号
///
/// 由 tools/stamp_version.py 在构建时依据 pubspec.yaml 写入，勿手工维护。
/// 本地固定为 1.0.0；CI 构建时写为 1.0.<构建号>，与 Releases 的 build-<编号> 对应。
const String kAppVersion = '0.63.0';

/// 构建号：与 Releases 的 build-<编号> 一致；本地构建为 0
const int kAppBuild = 0;
