#!/bin/bash
# ============================================================
# 鲸坞（WhaleDock）· QQ 接入（多协议端）
#
# 用法（在 Ubuntu 容器内）：
#   WHALEDOCK_QQ_PROVIDER=lagrange bash /app-lua-runtime/qqbot.sh install|start|stop
#
# 协议端（WHALEDOCK_QQ_PROVIDER）
#   lagrange  纯协议实现，不需要 QQ 客户端与图形环境（推荐）
#   llbot     NTQQ + LiteLoaderQQNT 注入，需要 QQ 客户端（半自动）
#   napcat    原 NapCat，上游已停止维护，走社区存档
#
# 环境变量
#   WHALEDOCK_ONEBOT_PORT   反向 WS 目标端口（默认 6199，AstrBot 侧）
#   WHALEDOCK_NAPCAT_QQ     机器人 QQ 号
#   WHALEDOCK_GH_PROXY      GitHub 代理前缀
# ============================================================
set -u

RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="$RUNTIME_DIR/.qq.log"
STATE="$RUNTIME_DIR/.qq_state"
TOKEN_FILE="$RUNTIME_DIR/.qq_token"
PROVIDER_FILE="$RUNTIME_DIR/.qq_provider"
SS="$RUNTIME_DIR/.qq_screenshot_qr"
GH="${WHALEDOCK_GH_PROXY:-}"
ONEBOT_PORT="${WHALEDOCK_ONEBOT_PORT:-6199}"
QQ="${WHALEDOCK_NAPCAT_QQ:-}"
PROVIDER="${WHALEDOCK_QQ_PROVIDER:-lagrange}"
CMD="${1:-}"

case "$CMD" in
  install|start|stop) ;;
  *) echo "用法：qqbot.sh install|start|stop"; exit 1 ;;
esac
case "$PROVIDER" in
  lagrange|llbot|napcat|snowluma) ;;
  *) echo "未知协议端：$PROVIDER"; exit 1 ;;
esac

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
    *"Permission denied"*) say "提示：容器内权限不足，请确认以 root 身份运行" ;;
    *Killed*|*"Out of memory"*) say "提示：内存不足，进程已被结束，请关闭其他应用后重试" ;;
    *) say "提示：详细原因见上方输出，可通过主页的「复制日志」导出日志" ;;
  esac
}

fail() {
  printf '>>> [失败] %s\n' "$*" >&2
  err_hint
  echo "failed" > "$STATE"
  exit 1
}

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

# 基础镜像通常不包含 curl，因此保留 python3 作为兜底实现
dl_py() {
  python3 - "$1" "$2" <<'PYDL'
import sys, urllib.request
url, dest = sys.argv[1], sys.argv[2]
req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0'})
with urllib.request.urlopen(req, timeout=120) as r, open(dest, 'wb') as f:
    while True:
        b = r.read(1 << 20)
        if not b:
            break
        f.write(b)
PYDL
}

# 统一下载：优先使用 curl，不可用时回退 python3
dl() {
  local url="$1" dest="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fLk --connect-timeout 15 --max-time 900 "$url" -o "$dest" 2>/dev/null && return 0
  fi
  dl_py "$url" "$dest" 2>/dev/null
}

fetch_first() {
  local dest="$1" label="$2" verify="$3"
  shift 3
  local u
  for u in "$@"; do
    say "正在下载 $label：$u"
    rm -f "$dest"
    if dl "$u" "$dest"; then
      if "$verify" "$dest"; then
        say "$label 就绪（$(du -h "$dest" 2>/dev/null | cut -f1)）"
        return 0
      fi
      say "该地址返回的文件无效，正在切换下一个地址"
    else
      say "该地址下载失败，正在切换下一个地址"
    fi
    rm -f "$dest"
  done
  return 1
}

v_tar() { tar -tzf "$1" >/dev/null 2>&1; }
v_zip() { unzip -t "$1" >/dev/null 2>&1; }

mirrors() {
  local url="$1"
  local m
  for m in "$GH" "https://ghfast.top" "https://gh-proxy.com" "https://ghproxy.net"; do
    [ -n "$m" ] && echo "$m/$url"
  done
  echo "$url"
}

# ---------------- 公共：LinuxQQ ----------------
verify_deb() { [ -s "$1" ] && (dpkg-deb -I "$1" >/dev/null 2>&1 || ar t "$1" >/dev/null 2>&1); }

qq_installed() { [ -x /opt/QQ/qq ] || command -v qq >/dev/null 2>&1; }

install_qq() {
  qq_installed && { say "LinuxQQ 已安装"; return 0; }
  local deb=""
  [ -f "$RUNTIME_DIR/QQ.deb" ] && deb="$RUNTIME_DIR/QQ.deb"
  [ -z "$deb" ] && [ -f "$HOME/QQ.deb" ] && deb="$HOME/QQ.deb"

  if [ -z "$deb" ]; then
    say "容器内没有 QQ 安装包"
    say "请从 QQ 官网下载 Linux arm64 deb，重命名为 QQ.deb 放入容器 /root 后重试"
    return 1
  fi
  export DEBIAN_FRONTEND=noninteractive
echo "PROGRESS 20"
  say "正在安装 LinuxQQ"
  apt-get install -y --allow-downgrades -qq "$deb" >/dev/null 2>&1 \
    || dpkg -i "$deb" >/dev/null 2>&1 \
    || return 1
  qq_installed
}

# ---------------- 协议端一：Lagrange.OneBot ----------------
LG_DIR="$HOME/lagrange"
LAGRANGE_URL="https://github.com/LagrangeDev/Lagrange.Core/releases/download/nightly/Lagrange.OneBot_linux-arm64_net9.0_SelfContained.tar.gz"

install_lagrange() {
  echo "running" > /dev/null 2>&1 || true
  echo "partial" > "$STATE"
echo "PROGRESS 25"
  say "[Lagrange] 开始安装"
  apt-get -o Acquire::ForceIPv4=true update >/dev/null 2>&1 || true
  run_hb "正在安装基础依赖" apt-get -o Acquire::ForceIPv4=true install -y curl tar xz-utils >/dev/null 2>&1 || true

  mkdir -p "$LG_DIR"
  local tgz="$HOME/lagrange.tar.gz"
  local urls=()
  local u
  while IFS= read -r u; do urls+=("$u"); done < <(mirrors "$LAGRANGE_URL")
  fetch_first "$tgz" "Lagrange.OneBot" v_tar "${urls[@]}" || fail "Lagrange.OneBot 下载失败，所有地址均不可用"

echo "PROGRESS 40"
  say "[Lagrange] 正在解压"
  tar -xzf "$tgz" -C "$LG_DIR" || fail "解压 Lagrange.OneBot 失败，压缩包可能不完整"
  rm -f "$tgz"
  [ -x "$LG_DIR/Lagrange.OneBot" ] || chmod +x "$LG_DIR/Lagrange.OneBot" 2>/dev/null
  [ -x "$LG_DIR/Lagrange.OneBot" ] || fail "解压后未找到可执行文件 Lagrange.OneBot"

echo "PROGRESS 70"
  say "[Lagrange] 正在写入 OneBot 配置（反向 WS 指向 127.0.0.1:$ONEBOT_PORT）"
  local TOK
  TOK="$(python3 -c "import secrets;print(secrets.token_urlsafe(24))" 2>/dev/null || echo "ohwhale-$(date +%s)")"
  cat > "$LG_DIR/appsettings.json" <<EOF
{
  "Logging": { "LogLevel": { "Default": "Information" } },
  "Account": {
    "Uin": ${QQ:-0},
    "Password": "",
    "Protocol": "Linux"
  },
  "QrCode": { "UseQrCode": true },
  "Message": { "IgnoreSelf": true },
  "Implementations": [
    {
      "Type": "ReverseWebSocket",
      "Host": "127.0.0.1",
      "Port": ${ONEBOT_PORT},
      "Suffix": "/ws",
      "ReconnectInterval": 5000,
      "HeartBeatInterval": 5000,
      "AccessToken": "${TOK}"
    }
  ]
}
EOF
  printf '%s' "$TOK" > "$TOKEN_FILE"
  echo "done" > "$STATE"
  echo "lagrange" > "$PROVIDER_FILE"
echo "PROGRESS 100"
  say "[Lagrange] 安装完成，下一步点击「启动」"
  say "[Lagrange] 首次启动会在终端输出登录二维码，请使用手机 QQ 扫码登录"
}

lagrange_running() {
  ps -eo args 2>/dev/null | grep -q '[L]agrange.OneBot'
}

start_lagrange() {
  [ -x "$LG_DIR/Lagrange.OneBot" ] || fail "未检测到 Lagrange，请先安装"
  if lagrange_running; then
    echo "running" > "$STATE"
    say "Lagrange 已在运行"
    exit 0
  fi
  cd "$LG_DIR" || fail "无法进入目录 $LG_DIR"
  local DETACH=""
  command -v setsid >/dev/null 2>&1 && DETACH="setsid"
  say "[Lagrange] 正在启动"
  $DETACH nohup ./Lagrange.OneBot >> "$LOG" 2>&1 < /dev/null &
  disown 2>/dev/null || true

  local t=0
  while [ "$t" -lt 60 ]; do
    if lagrange_running; then
      echo "running" > "$STATE"
      say "[Lagrange] 已启动"
      say "---- 登录区（可能包含二维码）----"
      tail -n 40 "$LOG" 2>/dev/null
      say "提示：终端中的二维码可使用手机 QQ 扫描；控制台标签可随时查看"
      exit 0
    fi
    sleep 2
    t=$((t + 2))
    [ $((t % 20)) -eq 0 ] && say "[Lagrange] 正在等待进程启动（已用 $t 秒）"
  done
  say "最后 30 行日志如下："
  tail -30 "$LOG" 2>/dev/null
  echo "done" > "$STATE"
  fail "Lagrange 启动失败，详细原因见上方日志"
}

stop_lagrange() {
  local pids
  pids="$(ps -eo pid,args 2>/dev/null | grep '[L]agrange.OneBot' | awk '{print $1}')"
  [ -n "$pids" ] && kill $pids 2>/dev/null
  sleep 1
  pids="$(ps -eo pid,args 2>/dev/null | grep '[L]agrange.OneBot' | awk '{print $1}')"
  [ -n "$pids" ] && kill -9 $pids 2>/dev/null
  echo "done" > "$STATE"
  say "Lagrange 已停止"
}

# ---------------- 协议端二：LLBot（NTQQ + LiteLoader） ----------------
LL_DIR="$HOME/LLBot"
LL_URL="https://github.com/LuckyLilliaDev/LuckyLilliaBot/releases/latest/download/LuckyLilliaBot.zip"
LITELOADER_URL="https://github.com/LiteLoaderQQNT/LiteLoaderQQNT/releases/latest/download/LiteLoaderQQNT.zip"

install_llbot() {
  echo "partial" > "$STATE"
echo "PROGRESS 20"
  say "[LLBot] 开始安装（需要 QQ 客户端）"
  apt-get -o Acquire::ForceIPv4=true update >/dev/null 2>&1 || true
  run_hb "正在安装基础依赖" apt-get -o Acquire::ForceIPv4=true install -y curl unzip xvfb procps zip >/dev/null 2>&1 || true

  install_qq || fail "LLBot 依赖 QQ 客户端：官方直链已失效，请将 arm64 deb 重命名为 QQ.deb 放入容器 /root 后重试"

  # LiteLoaderQQNT：放进 QQ 的 resources/app，并改写 package.json 的 main
  local qapp=""
  for cand in ${WHALEDOCK_QQ_APP_DIR:-} /opt/QQ/resources/app /usr/share/QQ/resources/app; do
    [ -n "$cand" ] && [ -d "$cand" ] && qapp="$cand" && break
  done
  [ -n "$qapp" ] || fail "未找到 QQ 的 resources/app 目录"

  mkdir -p "$LL_DIR"
  local z="$HOME/liteloader.zip"
  local urls=()
  local u
  while IFS= read -r u; do urls+=("$u"); done < <(mirrors "$LITELOADER_URL")
  fetch_first "$z" "LiteLoaderQQNT" v_zip "${urls[@]}" || fail "LiteLoaderQQNT 下载失败，所有地址均不可用"
  rm -rf "$qapp/LiteLoader"
  mkdir -p "$qapp/LiteLoader"
  unzip -q -o "$z" -d "$qapp/LiteLoader" || fail "解压 LiteLoaderQQNT 失败，压缩包可能不完整"
  rm -f "$z"

  # LiteLoader 的入口目录结构兼容：解压后若是嵌套目录，取最外层 main 存在的那层
  if [ ! -f "$qapp/LiteLoader/main.js" ] && [ ! -d "$qapp/LiteLoader/dist" ]; then
    local inner
    inner="$(find "$qapp/LiteLoader" -maxdepth 2 -name 'manifest.json' -printf '%h\n' 2>/dev/null | head -1)"
    [ -n "$inner" ] && [ "$inner" != "$qapp/LiteLoader" ] && cp -a "$inner"/. "$qapp/LiteLoader"/ 2>/dev/null || true
  fi

  python3 - "$qapp" <<'PY' || fail "改写 QQ 入口配置失败"
import json, sys, os
app = sys.argv[1]
p = os.path.join(app, 'package.json')
if not os.path.exists(p):
    sys.exit(1)
d = json.load(open(p, encoding='utf-8'))
d['main'] = './LiteLoader'
json.dump(d, open(p, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print('已将 QQ 入口改为 LiteLoader')
PY

  # LLBot 插件
  local pz="$HOME/llbot.zip"
  urls=()
  while IFS= read -r u; do urls+=("$u"); done < <(mirrors "$LL_URL")
  if fetch_first "$pz" "LLBot 插件" v_zip "${urls[@]}"; then
    mkdir -p "$LL_DIR"
    unzip -q -o "$pz" -d "$LL_DIR" || true
    rm -f "$pz"
  else
    say "LLBot 插件自动下载失败"
    say "可从 https://github.com/LuckyLilliaDev/LuckyLilliaBot/releases 手动下载后解压到 $LL_DIR"
  fi

  echo "done" > "$STATE"
  echo "llbot" > "$PROVIDER_FILE"
echo "PROGRESS 100"
  say "[LLBot] 安装完成（LiteLoader 已接入 QQ）"
  say "[LLBot] 首次启动后按终端提示扫码登录；v8.0.9 及之后版本需向 LLBot 开发组申请 AUTH TOKEN"
}

llbot_running() { ps -eo args 2>/dev/null | grep -q '[q]q --no-sandbox'; }

start_llbot() {
  install_qq >/dev/null 2>&1 || true
  echo "running" > /dev/null 2>&1 || true
  local launcher="$HOME/llbot_launcher.sh"
  cat > "$launcher" <<'EOS'
#!/bin/bash
cd "$HOME" || exit 1
pgrep -x Xvfb >/dev/null 2>&1 || Xvfb :1 -screen 0 1280x800x24 +extension GLX +render >/dev/null 2>&1 &
export DISPLAY=:1
sleep 1
exec qq --no-sandbox
EOS
  chmod +x "$launcher"
  cd "$HOME" || fail "无法进入容器主目录"
  local DETACH=""
  command -v setsid >/dev/null 2>&1 && DETACH="setsid"
  say "[LLBot] 正在启动 QQ（带 LiteLoader）"
  $DETACH nohup bash "$launcher" >> "$LOG" 2>&1 < /dev/null &
  disown 2>/dev/null || true

  local t=0
  while [ "$t" -lt 120 ]; do
    if llbot_running; then
      echo "running" > "$STATE"
      say "[LLBot] 已启动"
      say "提示：LLBot 的 WebUI 端口见日志，扫码登录后即可使用"
      tail -n 20 "$LOG" 2>/dev/null
      exit 0
    fi
    sleep 2
    t=$((t + 2))
    [ $((t % 20)) -eq 0 ] && say "[LLBot] 正在等待 QQ 启动（已用 $t 秒）"
  done
  tail -30 "$LOG" 2>/dev/null
  echo "done" > "$STATE"
  fail "LLBot 启动失败，多数因 QQ 依赖缺失"
}

stop_llbot() {
  local pids
  pids="$(ps -eo pid,args 2>/dev/null | grep -E '[q]q --no-sandbox|[X]vfb :1' | awk '{print $1}')"
  [ -n "$pids" ] && kill $pids 2>/dev/null
  sleep 1
  pids="$(ps -eo pid,args 2>/dev/null | grep -E '[q]q --no-sandbox|[X]vfb :1' | awk '{print $1}')"
  [ -n "$pids" ] && kill -9 $pids 2>/dev/null
  echo "done" > "$STATE"
  say "LLBot 已停止"
}

# ---------------- 协议端四：SnowLuma（社区存档） ----------------
SL_DIR="$HOME/snowluma"
SL_URL="https://github.com/XingYunStar/snowluma/releases/download/v2.4.2/SnowLuma-v2.4.2-linux-arm64.tar.gz"

install_snowluma() {
  echo "partial" > "$STATE"
echo "PROGRESS 20"
  say "[SnowLuma] 开始安装（需要 QQ 客户端）"
  apt-get -o Acquire::ForceIPv4=true update >/dev/null 2>&1 || true

  install_qq || fail "SnowLuma 依赖 QQ 客户端：请将 arm64 deb 重命名为 QQ.deb 放入容器 /root 后重试"

  mkdir -p "$SL_DIR"
  local tgz="$HOME/snowluma.tar.gz"
  local urls=()
  local u
  while IFS= read -r u; do urls+=("$u"); done < <(mirrors "$SL_URL")
  fetch_first "$tgz" "SnowLuma" v_tar "${urls[@]}" || fail "SnowLuma 下载失败，社区存档地址可能已失效"

  tar -xzf "$tgz" -C "$SL_DIR" --strip-components=1 2>/dev/null || tar -xzf "$tgz" -C "$SL_DIR"
  rm -f "$tgz"
  chmod +x "$SL_DIR"/*.sh 2>/dev/null || true

  echo "done" > "$STATE"
  echo "snowluma" > "$PROVIDER_FILE"
echo "PROGRESS 100"
  say "[SnowLuma] 安装完成，下一步点击「启动」"
  say "[SnowLuma] 首次启动后打开 WebUI（端口 5099），初始密码见启动日志"
  say "[SnowLuma] 注意：上游仓库已转私有，此版本来自社区存档"
}

snowluma_running() { ps -eo args 2>/dev/null | grep -q '[s]nowluma\|SnowLuma'; }

start_snowluma() {
  [ -x "$SL_DIR/launcher.sh" ] || fail "未检测到 SnowLuma，请先安装"
  if snowluma_running; then
    echo "running" > "$STATE"
    say "SnowLuma 已在运行"
    exit 0
  fi
  cd "$SL_DIR" || fail "无法进入目录 $SL_DIR"
  local DETACH=""
  command -v setsid >/dev/null 2>&1 && DETACH="setsid"
  say "[SnowLuma] 正在启动"
  $DETACH nohup ./launcher.sh >> "$LOG" 2>&1 < /dev/null &
  disown 2>/dev/null || true

  local t=0
  while [ "$t" -lt 120 ]; do
    if python3 -c "import urllib.request;urllib.request.urlopen('http://127.0.0.1:5099/',timeout=2)" >/dev/null 2>&1; then
      echo "running" > "$STATE"
      say "[SnowLuma] 已启动，WebUI 地址：http://127.0.0.1:5099/"
      say "---- 初始密码见下方日志 ----"
      tail -n 30 "$LOG" 2>/dev/null
      exit 0
    fi
    sleep 2
    t=$((t + 2))
    [ $((t % 20)) -eq 0 ] && say "[SnowLuma] 正在等待就绪（已用 $t 秒）"
  done
  tail -20 "$LOG" 2>/dev/null
  echo "done" > "$STATE"
  fail "SnowLuma 启动失败，详细原因见上方日志"
}

stop_snowluma() {
  local pids
  pids="$(ps -eo pid,args 2>/dev/null | grep -E '[S]nowLuma|[s]nowluma' | awk '{print $1}')"
  [ -n "$pids" ] && kill $pids 2>/dev/null
  sleep 1
  pids="$(ps -eo pid,args 2>/dev/null | grep -E '[S]nowLuma|[s]nowluma' | awk '{print $1}')"
  [ -n "$pids" ] && kill -9 $pids 2>/dev/null
  echo "done" > "$STATE"
  say "SnowLuma 已停止"
}

# ---------------- 协议端三：NapCat（社区存档） ----------------
install_napcat() {
  WHALEDOCK_QQ_PROVIDER=napcat bash "$RUNTIME_DIR/napcat.sh" install
  local rc=$?
  if [ "$rc" != "0" ]; then
    echo "failed" > "$STATE"
    fail "NapCat 安装失败：上游已停止维护，详细原因见上方日志"
  fi
  echo "done" > "$STATE"
  echo "napcat" > "$PROVIDER_FILE"
  cp -f "$RUNTIME_DIR/.napcat_token" "$TOKEN_FILE" 2>/dev/null || true
}

start_napcat() {
  WHALEDOCK_QQ_PROVIDER=napcat bash "$RUNTIME_DIR/napcat.sh" start
  local rc=$?
  if [ "$rc" != "0" ]; then
    echo "done" > "$STATE"
    fail "NapCat 启动失败，详细原因见上方日志"
  fi
  echo "running" > "$STATE"
  echo "napcat" > "$PROVIDER_FILE"
  cp -f "$RUNTIME_DIR/.napcat_token" "$TOKEN_FILE" 2>/dev/null || true
  say "NapCat WebUI 地址：http://127.0.0.1:6099/"
}

stop_napcat() {
  WHALEDOCK_QQ_PROVIDER=napcat bash "$RUNTIME_DIR/napcat.sh" stop
  echo "done" > "$STATE"
}

# ---------------- 分发 ----------------
say "QQ 接入 · 协议端 $PROVIDER"
echo "$PROVIDER" > "$PROVIDER_FILE"

case "$PROVIDER:$CMD" in
  lagrange:install) install_lagrange ;;
  lagrange:start) start_lagrange ;;
  lagrange:stop) stop_lagrange ;;
  llbot:install) install_llbot ;;
  llbot:start) start_llbot ;;
  llbot:stop) stop_llbot ;;
  snowluma:install) install_snowluma ;;
  snowluma:start) start_snowluma ;;
  snowluma:stop) stop_snowluma ;;
  napcat:install) install_napcat ;;
  napcat:start) start_napcat ;;
  napcat:stop) stop_napcat ;;
esac
