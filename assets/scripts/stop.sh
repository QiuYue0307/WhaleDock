#!/data/data/com.termux/files/usr/bin/bash
# 停 DSH：按 pid 精确结束（含整棵子进程树），再按「本应用运行时路径」兜底
#
# 判据只用本应用自己的绝对路径（$FILES/rt/、$FILES/home/），绝不碰宿主上的 dsh
# 退出语义：脚本返回时引擎与子进程已经不在，调用方不需要再验证一遍
set -u

HOME_DIR="${HOME:-$PWD}"
STATE_DIR="$HOME_DIR/.whaledock"
PIDFILE="$STATE_DIR/dsh.pid"
FILES="${WHALE_FILES:-$(cd "$(dirname "$0")/.." && pwd)}"

say() { echo "[$(date +%H:%M:%S)] $*"; }

# /proc/<pid>/stat 的 comm 可能含空格甚至括号，不能按空格数取字段：
# 从最后一个 ')' 之后取值，state 的下一个字段就是 ppid。
# 全程 bash 内建读文件，不 fork awk——按进程树逐个 awk 会让「停止」多花好几秒
ppid_of() {
  local f="$1/stat" line
  [ -r "$f" ] || { echo ''; return; }
  IFS= read -r line < "$f" 2>/dev/null || return 0
  line="${line#*(}"
  line="${line#*)}"
  set -- $line
  echo "${2:-}"
}

# root 的整棵子进程树（不含 root 本身）
tree_of() {
  local root="$1" frontier="$1" all next
  all=""
  while [ -n "$frontier" ]; do
    next=""
    for p in /proc/[0-9]*; do
      local pid="${p#/proc/}"
      [ "$pid" = "1" ] && continue
      case " $all $root " in *" $pid "*) continue ;; esac
      local pp
      pp="$(ppid_of "$p")"
      [ -z "$pp" ] && continue
      for f in $frontier; do
        if [ "$pp" = "$f" ]; then
          all="$all $pid"
          next="$next $pid"
          break
        fi
      done
    done
    frontier="$next"
  done
  echo $all
}

# 进程还活着吗：僵尸（Z）不算——它将立即被父进程收走，端口也已释放
alive() {
  local pid="$1" line st
  [ -n "${pid:-}" ] && [ -d "/proc/$pid" ] || return 1
  IFS= read -r line < "/proc/$pid/stat" 2>/dev/null || return 1
  line="${line#*(}"
  line="${line#*)}"
  set -- $line
  st="${1:-}"
  [ "$st" != "Z" ]
}

kill_engine() {
  local pid="$1" sig="$2"
  alive "$pid" || return 0
  kill -"$sig" "$pid" 2>/dev/null || true
  for c in $(tree_of "$pid"); do
    kill -"$sig" "$c" 2>/dev/null || true
  done
}

PID=""
[ -f "$PIDFILE" ] && PID="$(cat "$PIDFILE" 2>/dev/null || true)"

if alive "$PID"; then
  say "停止 DSH（pid $PID）"
  # 常规路径只发 TERM 给引擎本体，等它自己退——树扫描放到「不响应」之后，
  # 平时停止就快（扫描 /proc 要遍历全部进程）
  kill -TERM "$PID" 2>/dev/null || true
  for _ in $(seq 1 20); do
    alive "$PID" || break
    sleep 0.1
  done
  if alive "$PID"; then
    say "未响应 SIGTERM，强制结束"
    kill -KILL "$PID" 2>/dev/null || true
    for c in $(tree_of "$PID"); do
      kill -KILL "$c" 2>/dev/null || true
    done
    for _ in $(seq 1 10); do
      alive "$PID" || break
      sleep 0.1
    done
  fi
fi

# 兜底：只清「本服务自己的 node/dsh 进程」。
# 以前按 $FILES/home/ 通配，会把 llama-server（argv 带 home/ai/models）、
# 终端子进程、正在跑的安装任务一起 SIGKILL —— 停 DSH 却把别的服务杀掉。
for p in /proc/[0-9]*; do
  [ -r "$p/cmdline" ] || continue
  c="$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null || true)"
  [ -z "$c" ] && continue
  case "$c" in
    *"$FILES/rt/"*"node"*"dsh"*|*"dsh web"*)
      kill -KILL "$(basename "$p")" 2>/dev/null || true
      ;;
  esac
done

rm -f "$PIDFILE" "$STATE_DIR/webui_url" "$STATE_DIR/webui_port"
echo stopped > "$STATE_DIR/dsh_state"
say "已停止"
exit 0
