#!/bin/bash
# 用 NDK 或 Termux 里的 clang 编译 shebang 改写库
# 用法：bash native/prefixexec/build.sh <输出目录> [clang 路径]
set -eu
OUT="${1:-$(cd "$(dirname "$0")" && pwd)}"
CC="${2:-clang}"
"$CC" -shared -fPIC -O2 \
  -o "$OUT/libwhale-prefixexec.so" \
  "$(dirname "$0")/prefixexec.c"
echo "已编译：$OUT/libwhale-prefixexec.so"
