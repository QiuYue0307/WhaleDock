#!/bin/bash
# ============================================================
# 鲸坞（WhaleDock）· DSH 插件管理
#
# 用法（在 Ubuntu 容器内）：
#   bash /app-lua-runtime/plugins.sh list        # 输出 名称<TAB>版本<TAB>是否启用
#   bash /app-lua-runtime/plugins.sh add <pkg>   # 安装
#   bash /app-lua-runtime/plugins.sh remove <pkg>
#
# 设计：结果一律打到 stdout，交给调用方重定向成文件，
#       界面只读文件，不依赖 exec 的回调是否回来
# ============================================================
set -u

RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
FILES="${WHALE_FILES:-${FILES_DIR:-$(cd "$RUNTIME_DIR/.." && pwd)}}"
PROFILE="${WHALEDOCK_PROFILE_DIR:-$HOME/.dsh/profiles/web}"
RT=""
for d in "$FILES"/rt/*; do
  [ -x "$d/node_modules/.bin/dsh" ] && RT="$d" && break
done
export PATH="$PREFIX/bin:${RT:+$RT/node_modules/.bin:}$PATH"
CMD="${1:-list}"

# 插件依赖由 pnpm 安装；运行环境可能只带了 node/npm，先补齐
if ! command -v pnpm >/dev/null 2>&1; then
  if [ -f "$FILES/app-runtime/pnpm_ensure.sh" ]; then
    # shellcheck disable=SC1090
    . "$FILES/app-runtime/pnpm_ensure.sh"
    ensure_pnpm >/dev/null 2>&1 || true
  fi
fi
if [ -f "$FILES/app-runtime/pnpm_ensure.sh" ]; then
  # shellcheck disable=SC1090
  . "$FILES/app-runtime/pnpm_ensure.sh"
  ensure_pnpm_policy >/dev/null 2>&1 || true
fi

say() { printf '>>> %s\n' "$*" >&2; }

pkg_json="$PROFILE/package.json"

case "$CMD" in
  list)
    [ -f "$pkg_json" ] || { echo "__ERROR__ 未找到 $pkg_json"; exit 1; }
    python3 - "$pkg_json" "$PROFILE" <<'PY'
import json, os, sys

pkg_path, profile = sys.argv[1], sys.argv[2]
try:
    d = json.load(open(pkg_path, encoding='utf-8'))
except Exception as e:
    print('__ERROR__ 读取 package.json 失败：%s' % e)
    sys.exit(1)

deps = d.get('dependencies') or {}
bundles = ((d.get('dsh') or {}).get('profile') or {}).get('bundles') or []

for name in sorted(deps):
    if name.startswith('@deepseek-ai/'):
        continue
    ver = str(deps[name]).lstrip('^~')
    enabled = '1' if name in bundles else '0'
    desc = ''
    pj = os.path.join(profile, 'node_modules', name, 'package.json')
    try:
        desc = (json.load(open(pj, encoding='utf-8')).get('description') or '')
    except Exception:
        desc = ''
    desc = desc.replace('\t', ' ').replace('\n', ' ')[:80]
    print('%s\t%s\t%s\t%s' % (name, ver, enabled, desc))
PY
    ;;

  add)
    pkg="${2:-}"
    [ -n "$pkg" ] || { say "未指定包名"; exit 1; }
    case "$pkg" in -*) say "包名不合法"; exit 1 ;; esac
    echo "PROGRESS 5"
    say "正在安装 $pkg"
    _install_once() { dsh plugin --profile web add "$pkg" 2>&1 | tail -40; return ${PIPESTATUS[0]}; }
    _out="$(_install_once)"; rc=$?
    if [ "$rc" != "0" ] && printf '%s' "$_out" | grep -q 'allowBuilds'; then
      # pnpm 默认拦 git 插件的 prepare；把本次目标加入 allowBuilds 后自动重试一次
      say "检测到构建拦截，写入 allowBuilds 后重试"
      mkdir -p "$PROFILE"
      _ws="$PROFILE/pnpm-workspace.yaml"
      python3 - "$_ws" "$pkg" <<'PYEOF' 2>/dev/null || true
import sys, pathlib
p = pathlib.Path(sys.argv[1]); key = sys.argv[2]
text = p.read_text() if p.exists() else ''
if 'allowBuilds:' not in text:
    text += ('\n' if text and not text.endswith('\n') else '') + 'allowBuilds:\n  - ' + key + '\n'
elif ('  - ' + key) not in text:
    text = text.replace('allowBuilds:', 'allowBuilds:\n  - ' + key, 1)
p.write_text(text)
PYEOF
      _out="$(_install_once)"; rc=$?
    fi
    printf '%s\n' "$_out"
    if [ "$rc" != "0" ]; then
      say "[失败] $pkg 安装失败，详见上方输出"
      exit "$rc"
    fi
    echo "PROGRESS 85"
    # 装完回读一遍，确认真的进了 dependencies
    if python3 - "$pkg_json" "$pkg" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding='utf-8'))
sys.exit(0 if sys.argv[2] in (d.get('dependencies') or {}) else 1)
PY
    then
      echo "PROGRESS 100"
      say "已安装 $pkg"
      exit 0
    fi
    say "[失败] $pkg 未写入依赖，安装可能未成功"
    exit 1
    ;;

  remove)
    pkg="${2:-}"
    [ -n "$pkg" ] || { say "未指定包名"; exit 1; }
    say "正在卸载 $pkg"
    dsh plugin --profile web remove "$pkg" 2>&1 | tail -20
    rc=${PIPESTATUS[0]}
    [ "$rc" = "0" ] || { say "[失败] 卸载失败，详见上方输出"; exit "$rc"; }
    say "已卸载 $pkg"
    ;;

  *)
    echo "用法：plugins.sh list|add|remove"
    exit 1
    ;;
esac
