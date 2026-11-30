#!/data/data/com.termux/files/usr/bin/bash
# 部署 = 校验运行时 + 落 API Key
#
# 迁移后运行时随 APK 分发，不再联网装 node/npm 依赖，
# 所以这一步从「十几分钟」变成「几秒」，失败也不会再因为下载中断
set -u

HOME_DIR="${HOME:-$PWD}"
FILES="${WHALE_FILES:-$(cd "$(dirname "$0")/.." && pwd)}"
STATE_DIR="$HOME_DIR/.whaledock"
mkdir -p "$STATE_DIR" "$HOME_DIR/.dsh" "$HOME_DIR/tmp"

say() { echo "[$(date +%H:%M:%S)] $*"; }
fail() { echo "[失败] $*"; exit 1; }

say "[1/3] 校验运行时"
RT=""
for d in "$FILES"/rt/*; do
  [ -x "$d/node_modules/.bin/dsh" ] && RT="$d" && break
done
[ -n "$RT" ] || fail "运行时缺失：请回到首页重新展开运行环境"
VER="$("$PREFIX/bin/node" "$RT/node_modules/.bin/dsh" --version 2>&1 | tail -1)"
case "$VER" in
  [0-9]*) say "DSH 版本 $VER" ;;
  *) fail "dsh --version 输出异常：$VER" ;;
esac

say "[2/4] 补齐 pnpm"
# DSH 的插件管理器靠 pnpm 装依赖，而前缀只带 node/npm，没有 pnpm。
# 缺了它 `dsh plugin add` 会 ENOENT 直接失败，所以部署时先补上。
# 失败不阻断部署（插件安装本来也要联网），只留一句提示。
if [ -x "$PREFIX/bin/pnpm" ] || [ -x "$PREFIX/bin/pnpm.cjs" ]; then
  say "pnpm 已就绪"
else
  if "$PREFIX/bin/npm" install -g pnpm --prefix "$PREFIX" >/dev/null 2>&1; then
    say "pnpm 安装完成"
  else
    say "pnpm 安装失败（不影响部署，插件安装时会再尝试）"
  fi
fi

say "[3/4] 写入 API Key"
KEY_FILE="$STATE_DIR/api_key"
if [ -s "$KEY_FILE" ]; then
  KEY="$(cat "$KEY_FILE")"
  mkdir -p "$HOME_DIR/.dsh"
  printf 'DEEPSEEK_API_KEY: %s\n' "$KEY" > "$HOME_DIR/.dsh/.credentials.yaml"
  chmod 600 "$HOME_DIR/.dsh/.credentials.yaml" 2>/dev/null || true
  say "已写入凭证"
else
  say "尚未配置 API Key，跳过（可在设置里补）"
fi

say "[4/5] 挂载手机操控工具"
# 插件随运行时分发；profile 的补丁层负责把它加载进引擎。
# 只用 id 判断是否写过，重复部署不会叠加。
PATCH_FILE="$HOME_DIR/.dsh/profiles/web/cordis.patch.yml"
if [ -f "$PATCH_FILE" ] || mkdir -p "$HOME_DIR/.dsh/profiles/web"; then
  if ! grep -q "whaledock-phone" "$PATCH_FILE" 2>/dev/null; then
    if [ ! -s "$PATCH_FILE" ]; then
      printf '# Your patch layer for this dsh profile.\n' > "$PATCH_FILE"
    fi
    # 空数组 [] 不能直接接列表项：先去掉空数组那一行
    if grep -qx '\[\]' "$PATCH_FILE" 2>/dev/null; then
      sed -i 's/^\[\]$//' "$PATCH_FILE"
    fi
    printf -- '- id: whaledock-phone\n  name: "@whaledock/tool-phone"\n' >> "$PATCH_FILE"
    say "已挂载手机操控工具"
  else
    say "手机操控工具已挂载"
  fi
else
  say "profile 目录不可写，跳过手机操控工具挂载"
fi

say "[5/5] 记录状态"
echo "done" > "$STATE_DIR/deploy_state"
echo "$VER" > "$STATE_DIR/dsh_version"
say "部署完成"
exit 0
