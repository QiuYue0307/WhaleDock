#!/bin/bash
# 将安装完成的 DSH 运行环境打包，供 APK 预装使用
#
# 用法：bash tools/make-runtime-tarball.sh <rootfs 目录> [输出文件]
# 示例：bash tools/make-runtime-tarball.sh /tmp/busextract
#
# 产物：dsh-runtime.tar.gz，内容为 opt/whaledock/node/...
# 上传至 Releases 的 dsh-runtime 标签后，构建流程会自动将其打入 APK
set -eu

ROOT="${1:?用法: make-runtime-tarball.sh <rootfs 目录>}"
NODE_DIR="$ROOT/opt/whaledock/node"
OUT="${2:-dsh-runtime.tar.gz}"

if [ ! -x "$NODE_DIR/bin/dsh" ]; then
  echo "未找到 $NODE_DIR/bin/dsh，请先在容器内执行 deploy.sh" >&2
  exit 1
fi

echo "> DSH 版本：$("$NODE_DIR/bin/node" --version 2>/dev/null || echo 未知)"
echo "> 正在打包 $NODE_DIR → $OUT"
tar czf "$OUT" -C "$ROOT" opt/whaledock
echo "> 打包完成：$(du -h "$OUT" | cut -f1)"
echo "> 校验："
tar tzf "$OUT" | grep -c . | sed 's/^/  条目数 /'
tar tzf "$OUT" | grep "bin/dsh" | sed 's/^/  含 /'
