#!/bin/bash
# ============================================================
# 鲸坞（WhaleDock）· 存储与状态总览
#
# 用法：bash sysinfo.sh                    # 输出给存储页解析
#       bash sysinfo.sh clean logs|cache|packages|exports
#
# 输出格式（一行一条）
#   DISK total=... used=... avail=... pct=...
#   CAT  key=... label=... path=... bytes=...
#   BIG  path=... bytes=...
#   PKG  key=... label=... bytes=... path=...
#   SVC  id=... label=... state=... port=... detail=...
# ============================================================
set -u

RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
FILES="${WHALE_FILES:-${FILES_DIR:-$(cd "$RUNTIME_DIR/.." && pwd)}}"
LOGS="$HOME/.whaledock/logs"
ACTION="${1:-report}"

say() { printf '>>> %s\n' "$*" >&2; }

du_bytes() {
  local p="$1"
  if [ -e "$p" ]; then
    du -sb "$p" 2>/dev/null | awk '{print $1}'
  else
    echo 0
  fi
}

if [ "$ACTION" = "clean" ]; then
  WHAT="${2:-}"
  case "$WHAT" in
    logs)
      say "正在清空日志归档（保留目录，历史日志删除）"
      rm -rf "$LOGS" 2>/dev/null || true
      mkdir -p "$LOGS" 2>/dev/null || true
      ;;
    cache)
      say "正在清理网络缓存与安装残留"
      rm -rf "$HOME/.npm/_cacache" "$HOME/.cache/uv" \
             "$HOME/.local/share/pnpm/store" 2>/dev/null || true
      rm -f "$FILES/init.log" 2>/dev/null || true
      ;;
    packages)
      say "正在删除安装包残留"
      rm -f "$HOME/NapCat.Shell.zip" "$HOME/QQ.deb" "$HOME/launcher.cpp" \
            "$HOME/lagrange.tar.gz" "$HOME/liteloader.zip" "$HOME/llbot.zip" \
            "$HOME/napcat_installer.sh" "$RUNTIME_DIR/.napcat_installer.sh" \
            2>/dev/null || true
      ;;
    exports)
      say "正在清空导出目录"
      EX="${WHALE_EXPORT:-}"
      case "$EX" in
        ''|/|"$HOME"|"$FILES"|*..*)
          say "拒绝清理：导出目录路径异常（$EX）"
          ;;
        *)
          if [ -d "$EX" ]; then
            # 含隐藏文件一起清，否则「已清空」了占用却没变
            find "$EX" -mindepth 1 -delete 2>/dev/null || true
          fi
          ;;
      esac
      ;;
    *)
      say "用法：sysinfo.sh clean logs|cache|packages|exports"
      exit 1
      ;;
  esac
  say "已清理：$WHAT"
  exit 0
fi

# ---------- 磁盘 ----------
df -kP / 2>/dev/null | awk 'NR==2 {
  printf "DISK total=%d used=%d avail=%d pct=%d\n", $2*1024, $3*1024, $4*1024, $5+0
}'

# ---------- 应用数据总占用（整个应用私有目录） ----------
echo "CAT key=total label=应用数据总占用 path=$FILES bytes=$(du_bytes "$FILES")"

# ---------- 分类占用 ----------
# du 在运行时树数万个文件上逐个 stat，串行会转圈；这里并行统计再按固定顺序输出
# 附加内容只在「真的装了」时才列：状态标记 + 目录同时存在
QQ_INSTALLED=0
[ -f "$RUNTIME_DIR/.qq_state" ] && { [ -d "$HOME/napcat" ] || [ -d "$HOME/lagrange" ] || [ -d "$HOME/LLBot" ]; } && QQ_INSTALLED=1
ASTR_INSTALLED=0
[ -f "$RUNTIME_DIR/.astrbot_state" ] && [ -f "$HOME/AstrBot/main.py" ] && ASTR_INSTALLED=1

CATS="runtime|运行环境（DSH 运行时树）|$FILES/rt
prefix|Termux 前缀（bash / node / 依赖库）|$FILES/usr
scripts|随包脚本|$RUNTIME_DIR
config|DSH 配置与数据|$HOME/.dsh
logs|日志归档|$LOGS
cache|网络缓存与安装残留|$HOME/.npm/_cacache"
[ "$QQ_INSTALLED" = 1 ] && CATS="$CATS
qq|QQ 协议端数据|$HOME/napcat"
[ "$ASTR_INSTALLED" = 1 ] && CATS="$CATS
astrbot|AstrBot 数据|$HOME/AstrBot"
# 模型目录统一在 $HOME/ai/models：llama / Ollama / 以后的前端都往这儿放
[ -d "$HOME/ai" ] && CATS="$CATS
ai|本地模型|$HOME/ai"
[ -d "$HOME/ai/models" ] && CATS="$CATS
models|模型文件（按需下载，可清理）|$HOME/ai/models"

TMPD="$(mktemp -d 2>/dev/null || echo /tmp/sysinfo.$$)"
mkdir -p "$TMPD" 2>/dev/null || true
while IFS='|' read -r key label path; do
  [ -n "${key:-}" ] || continue
  ( du_bytes "$path" > "$TMPD/$key" 2>/dev/null ) &
done <<< "$CATS"
wait 2>/dev/null || true
while IFS='|' read -r key label path; do
  [ -n "${key:-}" ] || continue
  b="$(cat "$TMPD/$key" 2>/dev/null || echo 0)"
  echo "CAT key=$key label=$label path=$path bytes=$b"
done <<< "$CATS"

# 其他家目录内容（不含上面列过的子目录）
OTHERS="0"
for f in "$HOME"/.dsh "$HOME"/napcat "$HOME"/AstrBot "$HOME"/.whaledock \
         "$HOME"/.npm "$HOME"/.cache; do
  [ -e "$f" ] || continue
  OTHERS=$((OTHERS + $(du_bytes "$f")))
done
HOME_TOTAL="$(du_bytes "$HOME")"
if [ "$HOME_TOTAL" -gt "$OTHERS" ] 2>/dev/null; then
  echo "CAT key=other label=家目录其他内容 path=$HOME bytes=$((HOME_TOTAL - OTHERS))"
fi
rm -rf "$TMPD" 2>/dev/null || true

# ---------- 大文件（>10MB） ----------
# 按体积从大到小取前 30 个：以前是遍历顺序取前 30，最大的模型反而常被截掉
find "$HOME" "$FILES/rt" "$FILES/usr" -xdev -type f -size +10M -printf '%s\t%p\n' 2>/dev/null \
  | sort -rn | head -30 | cut -f2- | while read -r f; do
  b="$(du_bytes "$f")"
  echo "BIG path=$f bytes=$b"
done

# ---------- 残留安装包 ----------
for f in "$HOME/NapCat.Shell.zip" "$HOME/QQ.deb" "$HOME/launcher.cpp" "$HOME/lagrange.tar.gz" \
         "$HOME/liteloader.zip" "$HOME/llbot.zip" "$RUNTIME_DIR/.napcat_installer.sh"; do
  [ -f "$f" ] && echo "PKG key=$(basename "$f") label=$(basename "$f") bytes=$(du_bytes "$f") path=$f"
done

# ---------- 服务 ----------
SVD="$HOME/.whaledock"
RT=""
for d in "$FILES"/rt/*; do [ -x "$d/node_modules/.bin/dsh" ] && RT="$d" && break; done
ENGINE_STATE="$(cat "$SVD/dsh_state" 2>/dev/null || echo stopped)"
case "$ENGINE_STATE" in
  running)
    # pid 文件缺失时 $(cat) 为空会变成判断 /proc/ 是否存在（恒真）→ 死了也报运行中
    _pid="$(cat "$SVD/dsh.pid" 2>/dev/null || true)"
    [ -n "$_pid" ] && [ -d "/proc/$_pid" ] || ENGINE_STATE=stopped
    ;;
  starting) ENGINE_STATE=stopped ;;
esac
ENGINE_PORT="$(cat "$SVD/webui_port" 2>/dev/null || echo '')"
if [ -n "${RT:-}" ]; then
  echo "SVC id=engine label=DSH 引擎 state=$ENGINE_STATE port=$ENGINE_PORT detail=${RT}"
fi
# 只显示「已安装」的服务：判据用安装时写下的状态标记，目录残留不算
if [ "$QQ_INSTALLED" = 1 ]; then
  QQ="$(cat "$RUNTIME_DIR/.qq_state" 2>/dev/null || echo stopped)"
  QQ_PORT="$(cat "$RUNTIME_DIR/.qq_port" 2>/dev/null || echo '')"
  echo "SVC id=qq label=QQ 协议端 state=$QQ port=$QQ_PORT detail=$HOME/napcat"
fi
if [ -f "$RUNTIME_DIR/.ai_llama_state" ]; then
  LS="$(cat "$RUNTIME_DIR/.ai_llama_state" 2>/dev/null || echo stopped)"
  [ "$LS" = "installed" ] && LS=stopped
  LP="$(cat "$RUNTIME_DIR/.ai_llama_port" 2>/dev/null || echo '')"
  echo "SVC id=llama label=llama.cpp state=$LS port=$LP detail=$HOME/ai"
fi
if [ "$ASTR_INSTALLED" = 1 ]; then
  AS="$(cat "$RUNTIME_DIR/.astrbot_state" 2>/dev/null || echo stopped)"
  echo "SVC id=astrbot label=AstrBot state=${AS:-stopped} port=6185 detail=$HOME/AstrBot"
fi
