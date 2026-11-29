#!/bin/bash
# ============================================================
# 鲸坞（WhaleDock）· NapCat 管理脚本
#
# 用法（在 Ubuntu 容器内）：
#   bash /app-lua-runtime/napcat.sh install|start|stop
#
# 说明
#   安装器来自 towjf/napcat-linux-installer（原 NapNeko 那个仓库已失效）
#   安装器会把 NapCat 解压到 $HOME/napcat，生成 $HOME/launcher.sh
#   QQ 客户端由安装器自己装（arm64 deb）
#
# 环境变量
#   WHALEDOCK_GH_PROXY    GitHub 代理前缀（可空，安装器本身也会自动测代理）
#   WHALEDOCK_NAPCAT_QQ   机器人 QQ 号，写入快速登录配置
# ============================================================
set -u

RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="$RUNTIME_DIR/.napcat.log"
STATE="$RUNTIME_DIR/.napcat_state"
TOKEN_FILE="$RUNTIME_DIR/.napcat_token"
INSTALLER="$RUNTIME_DIR/.napcat_installer.sh"
GH="${WHALEDOCK_GH_PROXY:-}"
WEBUI_PORT="${WHALEDOCK_NAPCAT_WEBUI_PORT:-6099}"
CMD="${1:-}"

case "$CMD" in
  install|start|stop) ;;
  *) echo "用法：napcat.sh install|start|stop"; exit 1 ;;
esac

# 启动时清空历史日志（安装日志保留价值有限，主页可复制）
[ "$CMD" = "start" ] && : > "$LOG"
exec > >(tee -a "$LOG") 2>&1

say() { printf '>>> %s\n' "$*"; }
fail() {
  printf '>>> [失败] %s\n' "$*" >&2
  err_hint
  echo "failed" > "$STATE"
  rm -f "$TOKEN_FILE"
  exit 1
}

# 将常见报错映射为一条可操作的提示，避免通读完整日志
err_hint() {
  local t
  t="$(tail -n 40 "$LOG" 2>/dev/null)"
  case "$t" in
    *404*|*"Not Found"*) say "提示：下载地址返回 404，多为安装器或镜像地址失效，请更换 GitHub 镜像后重试" ;;
    *"Connection reset"*|*"timed out"*|*timeout*|*"SSL"*) say "提示：网络连接中断，请更换 GitHub 镜像或稍后重试" ;;
    *"No space left"*) say "提示：容器磁盘空间不足，请清理后重试" ;;
    *"Permission denied"*|*"not root"*|*sudo*) say "提示：容器内权限不足，请确认在 Ubuntu 容器内以 root 身份运行" ;;
    *Killed*|*"Out of memory"*) say "提示：内存不足导致进程被结束，请关闭其他应用后重试" ;;
    *) say "提示：详细原因见上方输出，可通过主页的「复制日志」导出日志" ;;
  esac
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

# 依次尝试多个地址下载同一文件，下载完成后用 VERIFY 指定的命令校验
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
  local dest="$1"
  local label="$2"
  shift 2
  local u ok
  for u in "$@"; do
    say "[NapCat] 正在下载 $label：$u"
    rm -f "$dest"
    if dl "$u" "$dest"; then
      if "$VERIFY" "$dest"; then
        say "[NapCat] $label 校验通过（$(du -h "$dest" 2>/dev/null | cut -f1)）"
        return 0
      fi
      say "[NapCat] 该地址返回的文件无效，正在切换下一个地址"
    else
      say "[NapCat] 该地址下载失败，正在切换下一个地址"
    fi
    rm -f "$dest"
  done
  return 1
}

verify_zip() {
  [ -s "$1" ] && unzip -t "$1" >/dev/null 2>&1
}

verify_src() {
  [ -s "$1" ] && grep -q "napcat" "$1" 2>/dev/null
}

verify_deb() {
  [ -s "$1" ] && (dpkg-deb -I "$1" >/dev/null 2>&1 || ar t "$1" >/dev/null 2>&1)
}

# NapCat 官方仓库已在 2026-11 停更（仓库只剩 README，releases 全部删除），
# 这里改从社区存档取同版本的 NapCat.Shell.zip
download_napcat_zip() {
  local f="$HOME/NapCat.Shell.zip"
  rm -f "$f"
  local urls=()
  local m
  for m in "$GH" "https://ghfast.top" "https://gh-proxy.com" "https://ghproxy.net"; do
    [ -n "$m" ] && urls+=("$m/https://github.com/Archived-repository/NapCatQQ/releases/download/v4.18.42/NapCat.Shell.zip")
  done
  urls+=("https://github.com/Archived-repository/NapCatQQ/releases/download/v4.18.42/NapCat.Shell.zip")

  if [ -f "$RUNTIME_DIR/NapCat.Shell.zip" ]; then
    say "[NapCat] 正在使用脚本目录中已有的安装包"
    cp "$RUNTIME_DIR/NapCat.Shell.zip" "$f" && verify_zip "$f" && return 0
    rm -f "$f"
  fi
  VERIFY=verify_zip fetch_first "$f" "NapCat 安装包" "${urls[@]}" || return 1
  return 0
}

# Linux 版启动器源码：原仓库 napcat-linux-launcher 已删除，改用社区保留的分支
download_launcher_src() {
  local f="$HOME/launcher.cpp"
  local urls=()
  local m
  for m in "$GH" "https://ghfast.top" "https://gh-proxy.com"; do
    [ -n "$m" ] && urls+=("$m/https://raw.githubusercontent.com/bianyuan456/napcat-linux-launcher/main/launcher.cpp")
  done
  urls+=("https://raw.githubusercontent.com/bianyuan456/napcat-linux-launcher/main/launcher.cpp")
  VERIFY=verify_src fetch_first "$f" "启动器源码" "${urls[@]}" || return 1
  return 0
}

write_launcher() {
  cat > "$HOME/launcher.sh" <<'EOS'
#!/bin/bash
# 鲸坞生成的 NapCat 启动脚本
cd "$HOME" || exit 1
pgrep -x Xvfb >/dev/null 2>&1 || Xvfb :1 -screen 0 1x1x8 +extension GLX +render >/dev/null 2>&1 &
export DISPLAY=:1
sleep 1
exec env LD_PRELOAD="$HOME/libnapcat_launcher.so" qq --no-sandbox
EOS
  chmod +x "$HOME/launcher.sh"
}

# Linux QQ 官方直链经常轮换，优先使用预先放入的 QQ.deb
install_qq() {
  local deb=""
  if [ -f "$RUNTIME_DIR/QQ.deb" ]; then
    deb="$RUNTIME_DIR/QQ.deb"
  elif [ -f "$HOME/QQ.deb" ]; then
    deb="$HOME/QQ.deb"
  fi

  if [ -z "$deb" ]; then
    local f="$HOME/QQ.deb"
    local urls=(
      "https://dldir1.qq.com/qqfile/qq/QQNT/c773cdf7/linuxqq_3.2.19-39038_arm64.deb"
    )
    VERIFY=verify_deb fetch_first "$f" "LinuxQQ 安装包" "${urls[@]}" || return 1
    deb="$f"
  fi

echo "PROGRESS 20"
  say "[NapCat] 正在安装 LinuxQQ"
  export DEBIAN_FRONTEND=noninteractive
  apt-get install -y --allow-downgrades -qq "$deb" >/dev/null 2>&1 \
    || dpkg -i "$deb" >/dev/null 2>&1 \
    || return 1
  apt-get install -y --allow-downgrades -qq libnss3 libgbm1 libasound2t64 libxss1 libxtst6 >/dev/null 2>&1 || true
  rm -f "$HOME/QQ.deb"
  return 0
}

install_napcat() {
  echo "partial" > "$STATE"
echo "PROGRESS 30"
  say "[NapCat] 开始安装"
  install_base

  cd "$HOME" || fail "无法进入容器主目录"
  # 重装不能把用户的 OneBot 配置与 WebUI token 一起删掉：先整个挪走，
  # 解压完再按需合回（以前 rm -rf 直接删，重装一次配置全没、token 全失效）
  if [ -d "$HOME/napcat/config" ]; then
    rm -rf "$HOME/napcat.config.bak" 2>/dev/null || true
    cp -a "$HOME/napcat/config" "$HOME/napcat.config.bak" 2>/dev/null || true
  fi
  rm -rf "$HOME/napcat" "$HOME/NapCat.Shell.zip" "$HOME/launcher.sh" "$HOME/libnapcat_launcher.so" 2>/dev/null || true

echo "PROGRESS 40"
  say "[NapCat] 正在准备 NapCat 安装包"
  download_napcat_zip || fail "NapCat 安装包下载失败，所有地址均未取得完整文件"

echo "PROGRESS 55"
  say "[NapCat] 正在解压 NapCat"
  mkdir -p "$HOME/napcat"
  unzip -q -o "$HOME/NapCat.Shell.zip" -d "$HOME/napcat" || fail "解压 NapCat 失败，安装包可能不完整"
  # 旧配置合回：包内没带 config 就把重装前挪走的那份恢复
  if [ ! -d "$HOME/napcat/config" ] && [ -d "$HOME/napcat.config.bak" ]; then
    cp -a "$HOME/napcat.config.bak" "$HOME/napcat/config" 2>/dev/null || true
    say "[NapCat] 已保留原有配置"
  fi
  rm -rf "$HOME/napcat.config.bak" 2>/dev/null || true
  [ -f "$HOME/napcat/napcat.mjs" ] || fail "安装包中缺少 napcat.mjs，安装包可能不正确"

echo "PROGRESS 75"
  say "[NapCat] 正在编译启动器"
  download_launcher_src || fail "启动器源码下载失败，原仓库已删除且社区镜像不可达"
  g++ -shared -fPIC "$HOME/launcher.cpp" -o "$HOME/libnapcat_launcher.so" -ldl || fail "启动器编译失败，可能缺少 g++ 或源码损坏"
  say "[NapCat] 启动器编译完成"

  say "[NapCat] 正在安装 LinuxQQ（arm64 deb，约 100MB）"
  install_qq || fail "LinuxQQ 安装包下载失败：官方直链已失效，请从 QQ 官网下载 Linux arm64 deb，重命名为 QQ.deb 放入容器 /root 后再次安装"

  write_launcher

  say "[NapCat] 正在写入 OneBot 配置"
  mkdir -p "$HOME/napcat/config"
  if [ ! -f "$HOME/napcat/config/onebot11.json" ]; then
    cat > "$HOME/napcat/config/onebot11.json" <<EOF
{
  "network": {
    "httpServers": [],
    "httpClients": [],
    "websocketServers": [],
    "websocketClients": [
      {
        "name": "WsClient",
        "enable": true,
        "url": "ws://localhost:6199/ws",
        "messagePostFormat": "array",
        "reportSelfMessage": false,
        "reconnectInterval": 5000,
        "token": "kasdkfljsadhlskdjhasdlkfshdlafksjdhf",
        "debug": false,
        "heartInterval": 30000
      }
    ]
  },
  "musicSignUrl": "",
  "enableLocalFile2Url": false,
  "parseMultMsg": false
}
EOF
  fi

  if [ -f "$HOME/napcat/napcat.mjs" ]; then
    sed -i -E "s#static MAX_CREDENTIAL_VALID_SECONDS = [0-9]+#static MAX_CREDENTIAL_VALID_SECONDS = 604800#g" "$HOME/napcat/napcat.mjs" 2>/dev/null || true
    sed -i -E 's#Rp\.set\(`revoked:\$\{r\}`, !0, [0-9]+\)#Rp.set(`revoked:${r}`, !0, 604800)#g' "$HOME/napcat/napcat.mjs" 2>/dev/null || true
  fi

  echo "done" > "$STATE"
echo "PROGRESS 100"
  say "[NapCat] 安装完成，下一步点击「启动」"
  say "[NapCat] WebUI 端口 $WEBUI_PORT"
}

proc_running() {
  ps aux 2>/dev/null | grep -q '[q]q --no-sandbox'
}

# 从 webui.json 或启动日志里取登录密钥，写进 .napcat_token 供主页复制
save_token() {
  local t=""
  if [ -f "$HOME/napcat/config/webui.json" ]; then
    t="$(sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$HOME/napcat/config/webui.json" 2>/dev/null | head -1)"
  fi
  if [ -z "$t" ] && [ -f "$LOG" ]; then
    t="$(grep -iE '令牌|密钥|token' "$LOG" 2>/dev/null | grep -oE '[A-Za-z0-9_-]{12,}' | tail -1)"
  fi
  if [ -n "$t" ]; then
    printf '%s' "$t" > "$TOKEN_FILE"
    say "登录密钥：$t"
    say "（可在主页 NapCat 模块直接复制，无需查看终端）"
  else
    rm -f "$TOKEN_FILE"
    say "暂未获取登录密钥，可在 NapCat WebUI 中查看"
  fi
}

# 生成随机 token：避免 WebUI 使用默认弱口令被扫描利用
rand_token() {
  python3 -c "import secrets;print(secrets.token_urlsafe(24))" 2>/dev/null \
    || head -c 32 /dev/urandom | base64 | tr -d '=+/' | head -c 32
}

write_webui_config() {
  local QQ="${WHALEDOCK_NAPCAT_QQ:-}"
  local TOK
  TOK="$(rand_token)"
  mkdir -p "$HOME/napcat/config"
  # 只监听本机，不对外暴露
  cat > "$HOME/napcat/config/webui.json" <<EOF
{"host":"127.0.0.1","port":${WEBUI_PORT},"prefix":"","token":"${TOK}","loginRate":3,"autoLoginAccount":"${QQ}"}
EOF
  printf '%s' "$TOK" > "$TOKEN_FILE"
}

start_napcat() {
  [ -f "$HOME/launcher.sh" ] || fail "未检测到 NapCat，请先安装"
  [ -d "$HOME/napcat" ] || fail "未检测到 NapCat，请先安装"
  if proc_running; then
    echo "running" > "$STATE"
    say "NapCat 已在运行"
    save_token
    exit 0
  fi

  write_webui_config
  local QQ="${WHALEDOCK_NAPCAT_QQ:-}"
  if [ -n "$QQ" ]; then
    say "[NapCat] 正在启动（WebUI 端口 $WEBUI_PORT，快速登录 $QQ）"
  else
    say "[NapCat] 正在启动（WebUI 端口 $WEBUI_PORT）"
  fi

  cd "$HOME" || fail "无法进入容器主目录"
  local DETACH=""
  command -v setsid >/dev/null 2>&1 && DETACH="setsid"
  # launcher.sh 内部先启动 Xvfb，再以前台方式运行 qq
  $DETACH nohup bash "$HOME/launcher.sh" >> "$LOG" 2>&1 < /dev/null &
  disown 2>/dev/null || true

  local t=0
  while [ "$t" -lt 120 ]; do
    if proc_running; then
      echo "running" > "$STATE"
      say "[NapCat] 已启动，WebUI 地址：http://127.0.0.1:$WEBUI_PORT/"
      save_token
      say "---- 最近启动日志 ----"
      tail -n 15 "$LOG" 2>/dev/null
      exit 0
    fi
    sleep 2
    t=$((t + 2))
    [ $((t % 20)) -eq 0 ] && say "[NapCat] 正在等待进程启动（已用 $t 秒）"
  done

  say "NapCat 启动超时，最后 20 行日志如下："
  tail -20 "$LOG" 2>/dev/null
  echo "done" > "$STATE"
  fail "NapCat 启动失败，多数因 QQ 依赖缺失或 Xvfb 无法启动"
}

stop_napcat() {
  pkill -f 'qq --no-sandbox' 2>/dev/null || true
  pkill -f 'Xvfb' 2>/dev/null || true
  rm -f "$TOKEN_FILE"
  echo "done" > "$STATE"
  say "NapCat 已停止"
}

case "$CMD" in
  install) install_napcat ;;
  start) start_napcat ;;
  stop) stop_napcat ;;
esac
