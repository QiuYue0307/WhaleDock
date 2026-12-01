#!/data/data/com.termux/files/usr/bin/bash
# 启动 DSH（0.2.x）：直接跑前缀里的 node
#
# 设计要点（v0.60.0 起）：
#   - 最后一步用 exec 把本进程替换成引擎本体，PID 不变：
#     应用侧拿到的句柄就是引擎，能直连 stdout（token 地址/日志）与 exitCode
#     （退出码事件），不再需要轮询进程活着没有
#   - 引擎退出 = 应用立刻收到退出码；应用退出时 stdin 管道关闭，引擎里的
#     engine_guard.js 读到 EOF 自己收掉，不会留下占端口的孤儿
#   - 状态文件由应用侧写（dsh_state / webui_url / webui_port），脚本只负责
#     起引擎：单一写入者，状态不会被脚本与应用各写一遍互相覆盖
set -u

HOME_DIR="${HOME:-$PWD}"
FILES="${WHALE_FILES:-$(cd "$(dirname "$0")/.." && pwd)}"
STATE_DIR="$HOME_DIR/.whaledock"
LOG_DIR="$HOME_DIR/.dsh"
mkdir -p "$STATE_DIR" "$LOG_DIR" "$HOME_DIR/tmp"
# 附件存储（图片/文件上传）必须由当前 App uid 可写；旧版本目录可能残留错误权限
mkdir -p "$LOG_DIR/attachments/v1/tmp" "$LOG_DIR/attachments/v1/objects"   "$LOG_DIR/attachments/v1/file-objects" "$LOG_DIR/attachments/v1/files"   "$HOME_DIR/.dsh/cache"
chmod -R u+rwX "$LOG_DIR/attachments" 2>/dev/null || true

say() { echo "[$(date +%H:%M:%S)] $*"; }
fail() { echo "[失败] $*"; exit 1; }

RT=""
for d in "$FILES"/rt/*; do
  [ -x "$d/node_modules/.bin/dsh" ] && RT="$d" && break
done
[ -n "$RT" ] || fail "运行时缺失：请先在首页重新展开运行环境"

PIDFILE="$STATE_DIR/dsh.pid"

# pid 是否真的对应一个活着的引擎
#
# 只判断 /proc/<pid> 存不存在是不够的：
#   - 僵尸进程（Z）也有 /proc 目录，但内核已经回收它，端口早就释放了
#   - pid 可能被系统复用给别的进程
# 两个都判错的话，应用侧认为「可以启动」、脚本认为「已在运行」，
# 用户看到的就是「启动失败 + DSH 已在运行」这种自相矛盾的结果
alive_engine() {
  local pid="$1" line state cmd
  [ -n "${pid:-}" ] && [ -d "/proc/$pid" ] || return 1
  IFS= read -r line < "/proc/$pid/stat" 2>/dev/null || return 1
  line="${line#*(}"
  line="${line#*)}"
  set -- $line
  state="${1:-}"
  [ "$state" = "Z" ] && return 1
  cmd="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
  case "$cmd" in
    *node*|*dsh*) return 0 ;;
  esac
  return 1
}

# 已经有引擎在跑：告诉应用「可复用」，由应用读记号拿地址
# 退出码 3 是约定值：已在运行（应用侧据此区分「启动失败」与「已经在跑」）
if [ -f "$PIDFILE" ]; then
  OLD="$(cat "$PIDFILE" 2>/dev/null || true)"
  if alive_engine "${OLD:-}"; then
    say "DSH 已在运行（pid $OLD）"
    exit 3
  fi
fi
rm -f "$PIDFILE"

PORTFILE="$STATE_DIR/port"
PORT="$(cat "$PORTFILE" 2>/dev/null || echo 3081)"
case "$PORT" in ''|*[!0-9]*) PORT=3081 ;; esac

# 端口被占就顺延，最多试 8 个：连续 8 个都占着基本说明不是偶然占用
BASE="$PORT"
for i in $(seq 0 8); do
  p=$((BASE + i))
  if (exec 3<>/dev/tcp/127.0.0.1/"$p") 2>/dev/null; then
    continue
  fi
  PORT="$p"
  break
done

# 凭证兜底：设置页保存 Key 时已写凭证文件；这里再导一次环境变量，
# 保证「先启动、后填 Key」或凭证文件被清掉时引擎仍有 Key 可用
KEYFILE="$STATE_DIR/api_key"
if [ -s "$KEYFILE" ]; then
  DEEPSEEK_API_KEY="$(cat "$KEYFILE")"
  export DEEPSEEK_API_KEY
fi

say "启动 DSH（端口 $PORT）"
cd "$RT" || fail "进不去运行时目录"
# 不回写基础端口文件：port 是用户设的「下次从哪起」，真实端口落在 webui_port

# 先写 pid 再 exec：exec 后 PID 不变，pid 文件记的就是引擎本体的 pid
echo "$$" > "$PIDFILE"

GUARD="$FILES/app-runtime/engine_guard.js"
LINKGUARD="$FILES/app-runtime/link_guard.js"
PRELOADS=""
[ -f "$GUARD" ] && PRELOADS="-r $GUARD"
[ -f "$LINKGUARD" ] && PRELOADS="$PRELOADS -r $LINKGUARD"
# 兼容层缺席就直接拒绝启动：Android 应用域禁止建硬链接，会话保存必失败。
# 与其让用户聊几轮后撞上 EACCES，不如当场停下并说清怎么修
if [ ! -f "$LINKGUARD" ]; then
  fail "兼容层缺失（link_guard.js），请重新展开运行环境"
fi

# shellcheck disable=SC2086
exec "$PREFIX/bin/node" $PRELOADS "$RT/node_modules/.bin/dsh" web \
  --host 127.0.0.1 --port "$PORT"
