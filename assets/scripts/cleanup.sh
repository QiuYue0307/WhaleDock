#!/bin/bash
# ============================================================
# 鲸坞（WhaleDock）· 清理遗留引擎进程
#
# 应用被杀后 setsid 起的引擎会残留（旧版本才有 setsid，新版已跟随应用进程组，
# 这里作为兜底），历次会话会攒出多个实例占住 3081 起的端口。
# 判据只用本应用自己的运行时路径（$FILES/rt/）；当前 pid 所在会话（引擎与
# 它的子进程）保留，其余同路径进程一律结束——绝不碰宿主上的 dsh（路径不同）
#
# 用法：bash cleanup.sh         清理并在 stdout 打印每个被结束的 pid
# 输出：CLEAN pid=<n> 逐条；没有清理时打印 CLEAN none
# ============================================================
set -u

FILES="${WHALE_FILES:-${FILES_DIR:-$(cd "$(dirname "$0")/.." && pwd)}}"
HOME_DIR="${HOME:-$PWD}"
PIDFILE="$HOME_DIR/.whaledock/dsh.pid"

CURRENT=""
[ -f "$PIDFILE" ] && CURRENT="$(cat "$PIDFILE" 2>/dev/null || true)"
CUR_SESSION=""
if [ -n "${CURRENT:-}" ] && [ -d "/proc/$CURRENT" ]; then
  CUR_SESSION="$(awk '{print $6}' "/proc/$CURRENT/stat" 2>/dev/null || true)"
fi

killed=0
for p in /proc/[0-9]*; do
  [ -r "$p/cmdline" ] || continue
  pid="$(basename "$p")"
  [ "$pid" = "${CURRENT:-x}" ] && continue
  c="$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null || true)"
  case "$c" in
    *"$FILES/rt/"*) ;;
    *) continue ;;
  esac
  if [ -n "${CUR_SESSION:-}" ]; then
    sess="$(awk '{print $6}' "/proc/$pid/stat" 2>/dev/null || true)"
    [ "$sess" = "$CUR_SESSION" ] && continue
  fi
  printf 'CLEAN pid=%s\n' "$pid"
  kill -KILL "$pid" 2>/dev/null || true
  killed=$((killed + 1))
done

if [ "$killed" -eq 0 ]; then
  printf 'CLEAN none\n'
fi
exit 0
