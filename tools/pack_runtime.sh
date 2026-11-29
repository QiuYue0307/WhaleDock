#!/usr/bin/env bash
# 把装好的 DSH 依赖树打成可随包发布的运行时
#
# 用法：bash tools/pack_runtime.sh <node_modules 目录> <输出目录> <DSH 版本> [full|base]
#   默认 full：含文档预览（libreoffice-kit-wasm，约 145MB）
#   base：不含文档预览，应用首启只解压基础运行时，预览包按需下载
# 产物：<输出目录>/runtime-<版本>.tar.zst 与 runtime-<版本>.json
#
# 裁剪口径（2026-11 实测，裁完能正常启动，带 token 的地址返回 200）：
#   - 删 sourcemap：只影响调试，运行不需要
#   - 删 test / tests / __tests__ / docs 目录：开发期产物
#   - .ts 一律保留：有 23 个包的 package.json 入口指向 .ts（例如 zod 的
#     ./src/index.ts），一刀切删掉会让这些包解析不到入口。.ts 压缩后代价很小，
#     不值得为几十 MB 冒这个风险
#   - .d.ts、LICENSE、README 全部保留
set -eu

SRC=${1:?用法: pack_runtime.sh <node_modules 目录> <输出目录> <版本>}
OUT=${2:?缺输出目录}
VER=${3:?缺版本号}
MODE=${4:-full}

[ -d "$SRC" ] || { echo "找不到依赖树：$SRC" >&2; exit 1; }
mkdir -p "$OUT"
# 后面会 cd 到暂存目录，输出路径必须先转成绝对路径，否则相对路径会指到 /tmp 下
OUT="$(cd "$OUT" && pwd)"
SRC="$(cd "$SRC" && pwd)"

# 1. 先在暂存目录里裁，绝不动源树
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pack-rt.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
echo "[1/4] 复制依赖树"
cp -a "$SRC" "$STAGE/node_modules"

echo "[2/4] 裁剪"
cd "$STAGE/node_modules"
find . -type f -name '*.map' -delete 2>/dev/null || true
find . -type d \( -name test -o -name tests -o -name __tests__ -o -name docs \) \
  -prune -exec rm -rf {} + 2>/dev/null || true
if [ "$MODE" = "base" ]; then
  # 文档预览是独立可选项：一次没用过的人不该为它多下 40MB
  rm -rf "@deepseek-ai/libreoffice-kit-wasm"
fi
cd "$STAGE"

SIZE_RAW=$(du -sm node_modules | awk '{print $1}')
echo "      裁完约 ${SIZE_RAW}MB"

# 2. 打包：node_modules 这一层必须留着，@deepseek-ai/dsh 靠它解析兄弟包
echo "[3/4] zstd 打包（前缀里带 zstd，应用侧直接解）"
ZST="$OUT/runtime-$VER.tar.zst"
tar cf - node_modules | zstd -19 -T0 -q -o "$ZST" -

# 3. 清单：应用侧靠它判断要不要下载、下载完怎么校验
echo "[4/4] 写清单"
SHA=$(sha256sum "$ZST" | awk '{print $1}')
BYTES=$(wc -c < "$ZST")
cat > "$OUT/runtime-$VER.json" <<JSON
{
  "version": "$VER",
  "mode": "$MODE",
  "file": "runtime-$VER.tar.zst",
  "sha256": "$SHA",
  "bytes": $BYTES,
  "unpackedMB": $SIZE_RAW,
  "note": "解压到 <filesDir>/rt/$VER/ 后应得到 rt/$VER/node_modules/..."
}
JSON

echo "完成：$ZST ($((BYTES / 1048576))MB)"
echo "清单：$OUT/runtime-$VER.json"
echo "sha256：$SHA"
