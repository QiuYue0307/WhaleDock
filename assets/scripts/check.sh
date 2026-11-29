#!/bin/bash
# ============================================================
# 鲸坞（WhaleDock）· 环境与组件检测
#
# 用法
#   bash check.sh          完整检测（含 dsh --version，较慢，约 1-2 秒）
#   bash check.sh quick    快速检测（只做文件与进程检查，几十毫秒）
#
# 输出一行结果，供界面解析：
#   RESULT dsh=1 nap=1 ast=0 nrun=0 arun=0 env=1 jemalloc=yes ver=0.1.0-rc.7
#
# 判定口径
#   dsh  引擎二进制存在
#   nap  NapCat 已安装（launcher.sh + napcat 目录）
#   ast  AstrBot 已安装（main.py）
#   nrun NapCat 进程运行中
#   arun AstrBot 进程运行中
# ============================================================
FILES="${WHALE_FILES:-${FILES_DIR:-$(cd "$(dirname "$0")/.." && pwd)}}"
RT=""
for d in "$FILES"/rt/*; do
  [ -x "$d/node_modules/.bin/dsh" ] && RT="$d" && break
done
DSH_VERSION="${WHALEDOCK_DSH_VERSION:-$(basename "${RT:-unknown}")}"
MODE="${1:-full}"

# 用 ps + 方括号写法，避免把检测命令自身算进结果
proc_running() {
  ps aux 2>/dev/null | grep -q "$1"
}

ENV_OK=0
[ -x "$NODE_ROOT/bin/node" ] && ENV_OK=1

DSH_OK=0
VER="none"
if [ -n "$RT" ]; then
  DSH_OK=1
  VER="$DSH_VERSION"
  if [ "$MODE" != "quick" ]; then
    V="$(PATH="$PREFIX/bin:$PATH" "$PREFIX/bin/node" "$RT/node_modules/.bin/dsh" --version 2>/dev/null | head -1)"
    [ -n "$V" ] && VER="$V"
  fi
fi

JL="no"
for p in /usr/lib/aarch64-linux-gnu/libjemalloc.so.2 /usr/lib/libjemalloc.so.2; do
  [ -f "$p" ] && JL="yes"
done

UV_OK=0
[ -x "$HOME/.local/bin/uv" ] && UV_OK=1

ASTRBOT_OK=0
[ -f "$HOME/AstrBot/main.py" ] && ASTRBOT_OK=1

NAPCAT_OK=0
if [ -f "$HOME/launcher.sh" ] && [ -d "$HOME/napcat" ]; then
  NAPCAT_OK=1
fi

DSH_RUN=0
proc_running '[d]sh web' && DSH_RUN=1

ASTRBOT_RUN=0
proc_running '[A]strBot/main.py' && ASTRBOT_RUN=1

NAPCAT_RUN=0
proc_running '[q]q --no-sandbox' && NAPCAT_RUN=1

echo "RESULT drun=$DSH_RUN dsh=$DSH_OK nap=$NAPCAT_OK ast=$ASTRBOT_OK nrun=$NAPCAT_RUN arun=$ASTRBOT_RUN env=$ENV_OK uv=$UV_OK jemalloc=$JL ver=$VER"
