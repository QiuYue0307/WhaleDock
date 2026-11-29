#!/bin/bash
# ============================================================
# 鲸坞（WhaleDock）· AstrBot 管理脚本
#
# 用法（在 Ubuntu 容器内）：
#   bash /app-lua-runtime/astrbot.sh install|start|stop
#
# 环境变量：
#   WHALEDOCK_GH_PROXY        GitHub 代理前缀（可空）
#   WHALEDOCK_ASTRBOT_PORT    AstrBot WebUI 端口（默认 6185）
# ============================================================
set -u

RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="$RUNTIME_DIR/.astrbot.log"
STATE="$RUNTIME_DIR/.astrbot_state"
GH="${WHALEDOCK_GH_PROXY:-}"
DASH_PORT="${WHALEDOCK_ASTRBOT_PORT:-6185}"
CMD="${1:-}"

case "$CMD" in
  install|start|stop) ;;
  *) echo "用法：astrbot.sh install|start|stop"; exit 1 ;;
esac

# 启动时清空历史日志（安装日志保留价值有限，主页可复制）
[ "$CMD" = "start" ] && : > "$LOG"
exec > >(tee -a "$LOG") 2>&1

say() { printf '>>> %s\n' "$*"; }

err_hint() {
  local t
  t="$(tail -n 40 "$LOG" 2>/dev/null)"
  case "$t" in
    *404*|*"Not Found"*) say "提示：下载地址返回 404，多为上游地址失效，请更换 GitHub 镜像后重试" ;;
    *"Connection reset"*|*"timed out"*|*timeout*|*"SSL"*) say "提示：网络连接中断，请更换 GitHub 镜像或稍后重试" ;;
    *"No space left"*) say "提示：容器磁盘空间不足，请清理后重试" ;;
    *"Permission denied"*) say "提示：容器内权限不足，请确认以 root 身份在容器内运行" ;;
    *Killed*|*"Out of memory"*) say "提示：内存不足导致进程被结束，请关闭其他应用后重试" ;;
    *"No solution found"*|*"failed to solve"*) say "提示：依赖解析失败，多为 Python 依赖与运行环境不匹配，请重试或更换下载源" ;;
    *) say "提示：详细原因见上方输出，可通过主页的「复制日志」导出日志" ;;
  esac
}

die() {
  printf '>>> [失败] %s\n' "$*" >&2
  err_hint
  echo "failed" > "$STATE"
  exit 1
}

# 长步骤输出心跳，避免界面长时间无输出被误判为卡死
run_hb() {
  local label="$1"
  shift
  "$@" &
  local pid=$!
  local t=0
  while kill -0 "$pid" 2>/dev/null; do
    sleep 5
    t=$((t + 5))
    kill -0 "$pid" 2>/dev/null && printf '>>> %s（已用 %s 秒）\n' "$label" "$t"
  done
  wait "$pid"
  return $?
}

gh_url() {
  if [ -n "$GH" ]; then
    echo "$GH/$1"
  else
    echo "$1"
  fi
}

install_base() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get -o Acquire::ForceIPv4=true update >/dev/null 2>&1 || true
  apt-get -o Acquire::ForceIPv4=true install -y curl git sudo >/dev/null 2>&1 || true
}

install_uv() {
  local INSTALL_DIR="$HOME/.local/bin"
  mkdir -p "$INSTALL_DIR"
  if [ -x "$INSTALL_DIR/uv" ]; then
    say "uv 已安装：$("$INSTALL_DIR/uv" --version 2>/dev/null)"
    return 0
  fi
echo "PROGRESS 10"
  say "正在安装 uv（Python 包管理器）"
  local LATEST
  LATEST=$(curl -fsSL -o /dev/null -w '%{url_effective}' "$(gh_url https://github.com/astral-sh/uv/releases/latest)" 2>/dev/null)
  local VERSION="${LATEST##*/}"
  case "$VERSION" in
    ""|*latest*) VERSION="0.9.9" ;;
  esac
  say "uv 版本：$VERSION"
  local TMP
  TMP=$(mktemp -d)
  local URL
  URL="$(gh_url "https://github.com/astral-sh/uv/releases/download/${VERSION}/uv-aarch64-unknown-linux-gnu.tar.gz")"
  if ! curl -fL "$URL" -o "$TMP/uv.tar.gz" 2>/dev/null; then
    python3 - "$URL" "$TMP/uv.tar.gz" <<'PY'
import sys, urllib.request
url, dest = sys.argv[1], sys.argv[2]
req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0'})
with urllib.request.urlopen(req, timeout=120) as r, open(dest, 'wb') as f:
    f.write(r.read())
PY
  fi
  [ -f "$TMP/uv.tar.gz" ] || die "下载 uv 失败，请检查网络或更换下载源"
  tar -C "$TMP" -xf "$TMP/uv.tar.gz" --strip-components 1 || die "解压 uv 失败，安装包可能不完整"
  cp "$TMP/uv" "$TMP/uvx" "$INSTALL_DIR/" 2>/dev/null
  chmod +x "$INSTALL_DIR/uv" "$INSTALL_DIR/uvx" 2>/dev/null
  rm -rf "$TMP"
  [ -x "$INSTALL_DIR/uv" ] || die "uv 安装失败，可执行文件未生成"
echo "PROGRESS 20"
  say "uv 安装完成"
}

install_astrbot() {
  echo "partial" > "$STATE"
echo "PROGRESS 30"
  say "[AstrBot] 正在安装基础依赖"
  install_base
  install_uv

  local INSTALL_DIR="$HOME/AstrBot"
  if [ ! -f "$INSTALL_DIR/main.py" ]; then
echo "PROGRESS 40"
    say "[AstrBot] 正在克隆仓库"
    cd "$HOME" || exit 1
    rm -rf "$HOME/AstrBot_tmp"
    local TAG=""
    if command -v git >/dev/null 2>&1; then
      TAG=$(git ls-remote --tags --sort='-v:refname' "$(gh_url https://github.com/AstrBotDevs/AstrBot.git)" 2>/dev/null \
        | awk -F'/' '{print $3}' | sed 's/\^{}//g' | grep -E '^v?[0-9]+(\.[0-9]+){1,2}$' | head -n 1)
    fi
    local BRANCH="${TAG:-master}"
    say "  分支或标签：$BRANCH"
    if ! git clone --depth=1 --branch "$BRANCH" "$(gh_url https://github.com/AstrBotDevs/AstrBot.git)" "$HOME/AstrBot_tmp" 2>/dev/null; then
      rm -rf "$HOME/AstrBot_tmp"
      git clone --depth=1 "$(gh_url https://github.com/AstrBotDevs/AstrBot.git)" "$HOME/AstrBot_tmp" || die "克隆 AstrBot 仓库失败，请检查网络连接"
    fi
    mv "$HOME/AstrBot_tmp" "$INSTALL_DIR"
  else
    say "[AstrBot] 已存在，跳过克隆"
  fi

  cd "$INSTALL_DIR" || exit 1
  export PATH="$HOME/.local/bin:$PATH"
echo "PROGRESS 60"
  say "[AstrBot] 正在同步依赖（uv sync，首次耗时较长）"
  run_hb "[AstrBot] 正在同步依赖" uv sync || die "AstrBot 依赖同步失败，详见上方输出"
  echo "done" > "$STATE"
echo "PROGRESS 100"
  say "[AstrBot] 安装完成"
}

start_astrbot() {
  [ -f "$HOME/AstrBot/main.py" ] || die "未检测到 AstrBot，请先安装"
  if pgrep -f 'AstrBot/main.py' >/dev/null 2>&1; then
    echo "running" > "$STATE"
    say "AstrBot 已在运行"
    exit 0
  fi
  cd "$HOME/AstrBot" || exit 1
  export PATH="$HOME/.local/bin:$PATH"
  say "正在启动 AstrBot（WebUI 端口 $DASH_PORT）"
  DETACH=""
  command -v setsid >/dev/null 2>&1 && DETACH="setsid"
  $DETACH nohup uv run main.py > "$LOG" 2>&1 < /dev/null &
  disown 2>/dev/null || true

  astr_process() {
    ps -eo args 2>/dev/null | grep -q '[A]strBot/main.py'
  }

  ok=0
  miss=0
  # 最长等待 90 秒；进程连续消失时立即判定失败，避免长时间等待
  for i in $(seq 1 60); do
    if python3 -c "import urllib.request;urllib.request.urlopen('http://127.0.0.1:$DASH_PORT/',timeout=2)" >/dev/null 2>&1; then
      ok=1
      break
    fi
    if astr_process; then
      miss=0
    else
      miss=$((miss + 1))
    fi
    if [ "$miss" -ge 3 ] && [ "$i" -gt 5 ]; then
      say "进程已退出，正在收集诊断信息"
      say "  uv：$(command -v uv || echo 未找到)"
      say "  python：$(python3 --version 2>&1)"
      say "  目录：$(ls "$HOME/AstrBot" 2>/dev/null | tr '\n' ' ')"
      say "---- 启动输出 ----"
      tail -30 "$LOG" 2>/dev/null
      local applog
      applog="$(ls -t "$HOME/AstrBot"/data/logs/*.log 2>/dev/null | head -1)"
      if [ -n "$applog" ]; then
        say "---- AstrBot 自身日志 $applog ----"
        tail -30 "$applog" 2>/dev/null
      fi
      break
    fi
    if [ $((i % 5)) -eq 0 ]; then
      say "  正在等待 AstrBot 就绪（已用 $((i * 2)) 秒）"
    fi
    sleep 2
  done
  if [ "$ok" = "1" ]; then
    echo "running" > "$STATE"
    say "AstrBot 已启动，WebUI 地址：http://127.0.0.1:$DASH_PORT/"
  else
    say "AstrBot 启动超时（首次启动耗时较长），最后 20 行日志如下："
    tail -20 "$LOG" 2>/dev/null
    local applog2
    applog2="$(ls -t "$HOME/AstrBot"/data/logs/*.log 2>/dev/null | head -1)"
    if [ -n "$applog2" ]; then
      say "---- AstrBot 自身日志 ----"
      tail -20 "$applog2" 2>/dev/null
    fi
    die "AstrBot 启动超时，详见上方日志"
  fi
}

stop_astrbot() {
  pkill -f 'AstrBot/main.py' 2>/dev/null || true
  echo "done" > "$STATE"
  say "AstrBot 已停止"
}

case "$CMD" in
  install) install_astrbot ;;
  start) start_astrbot ;;
  stop) stop_astrbot ;;
esac
