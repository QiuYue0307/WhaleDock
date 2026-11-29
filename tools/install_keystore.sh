#!/bin/bash
# CI 用：把签名钥匙还原成 Gradle 可读的文件
#
# 仓库里不保存任何签名材料。钥匙来自 GitHub Secrets：
#   WHALEDOCK_KS_B64  signing/whaledock.b64 的内容（PKCS12 的 base64）
#   WHALEDOCK_KS_ENV  signing/keystore.env 的内容（KS_FILE/KS_ALIAS/KS_PASSWORD）
# 还原后下游步骤（patch_android.py、证书校验）仍按仓库内路径读取，改动面最小。
set -eu
cd "$(dirname "$0")/.."

[ -n "${WHALEDOCK_KS_B64:-}" ] || { echo "FAIL: 缺少 WHALEDOCK_KS_B64（GitHub Secrets）"; exit 1; }
[ -n "${WHALEDOCK_KS_ENV:-}" ] || { echo "FAIL: 缺少 WHALEDOCK_KS_ENV（GitHub Secrets）"; exit 1; }

mkdir -p signing android/app
printf '%s\n' "$WHALEDOCK_KS_B64" > signing/whaledock.b64
printf '%s\n' "$WHALEDOCK_KS_ENV" > signing/keystore.env
base64 -d signing/whaledock.b64 > android/app/whaledock.p12
test -s android/app/whaledock.p12 || { echo "FAIL: 签名钥匙还原失败"; exit 1; }
echo "签名钥匙已从 Secrets 还原：$(wc -c < android/app/whaledock.p12) 字节"
