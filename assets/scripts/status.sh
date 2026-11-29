#!/data/data/com.termux/files/usr/bin/bash
# 状态契约：向 stdout 打一行 JSON
#
# 迁移后判据都落在宿主可见的文件与进程上，不再进容器查询：
# - 已部署：运行时树里的 dsh 入口存在
# - 运行中：pid 文件里的进程还活着，且端口能连上
# 这样即使 dsh 崩了、pid 文件残留，也不会误报「运行中」
set -u

FILES="${WHALE_FILES:-$(cd "$(dirname "$0")/.." && pwd)}"
HOME_DIR="${HOME:-$PWD}"
RT_ROOT="$FILES/rt"
RT=""
for d in "$RT_ROOT"/*; do
  [ -d "$d/node_modules" ] && RT="$d" && break
done
VER=""
[ -n "$RT" ] && VER="$(basename "$RT")"

INSTALLED=false
[ -n "$RT" ] && [ -x "$RT/node_modules/.bin/dsh" ] && INSTALLED=true

PORTFILE="$HOME_DIR/.whaledock/port"
PIDFILE="$HOME_DIR/.whaledock/dsh.pid"
PORT=3081
# 优先用运行中写入的真实端口；基础端口只在没有运行记录时兜底
REAL_PORT_FILE="$HOME_DIR/.whaledock/webui_port"
[ -s "$REAL_PORT_FILE" ] && PORTFILE="$REAL_PORT_FILE"
if [ -f "$PORTFILE" ]; then
  P="$(cat "$PORTFILE" 2>/dev/null || true)"
  # 端口文件可能为空或脏：非法值会产出坏 JSON，界面解码失败就显示「未运行」
  case "$P" in
    ''|*[!0-9]*) PORT=3081 ;;
    *) PORT="$P" ;;
  esac
fi

RUNNING=false
PID=""
if [ -f "$PIDFILE" ]; then
  PID="$(cat "$PIDFILE" 2>/dev/null || true)"
  if [ -n "$PID" ] && [ -d "/proc/$PID" ]; then
    RUNNING=true
  fi
fi
# pid 活着还不够：dsh 可能起来了又崩，端口才是真的
if $RUNNING; then
  if ! (exec 3<>/dev/tcp/127.0.0.1/$PORT) 2>/dev/null; then
    RUNNING=false
  fi
fi

STATE=stopped
$RUNNING && STATE=running

printf '{"provider":"lagrange","services":[{"id":"dsh","name":"DSH","installed":%s,"running":%s,"port":%s,"version":"%s"}]}\n' \
  "$INSTALLED" "$RUNNING" "$PORT" "$VER"
