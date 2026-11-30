#!/usr/bin/env bash
# 本机静态检查（ARM64 手机环境专用）
#
# 官方 Flutter SDK 只有 x86_64 的 dart，本机跑不了。这里用官方 ARM Dart SDK
# 直接跑 Flutter 工具源码（flutter_tools），可以做 pub get 与 analyze；
# flutter test / build 仍由 CI 负责。
set -e
FLUTTER_ROOT=${FLUTTER_ROOT:-/opt/flutter-sdk/flutter}
DART="$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart"
TOOL="$FLUTTER_ROOT/packages/flutter_tools/bin/flutter_tools.dart"
if [ ! -x "$DART" ]; then
  echo "找不到 ARM Dart：$DART（先按交接文档装 /opt/flutter-sdk）" >&2
  exit 1
fi
export FLUTTER_ROOT CI=true FLUTTER_SUPPRESS_ANALYTICS=true
export PUB_HOSTED_URL=${PUB_HOSTED_URL:-https://pub.flutter-io.cn}
export FLUTTER_STORAGE_BASE_URL=${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}
cd "$(dirname "$0")/.."
if [ "$1" = "pub" ]; then
  shift
  exec "$DART" "$TOOL" pub get "$@"
fi
exec "$DART" "$TOOL" analyze "$@"
