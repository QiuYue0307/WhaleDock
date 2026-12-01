#!/data/data/com.termux/files/usr/bin/bash
# ============================================================
# 鲸坞 · llama.cpp 附加内容（本地模型服务）
#
# 用法：llama.sh install|start|stop
#
# 设计：
#   - 二进制来自 Termux 官方仓库（aarch64/bionic 编的，应用目录可直接执行），
#     安装时解析 Packages 索引，连同依赖一起解包进前缀
#   - 模型是 GGUF，放 $HOME/ai/models；下载走 hf-mirror（可用 LLAMA_MODEL_URL 覆盖）
#   - 启动 llama-server：自带 WebUI + OpenAI 兼容 API，端口显示在鲸坞页的服务卡上
#   - 环境变量 HTTP(S)_PROXY 由应用注入（设置里的「代理地址」）
# ============================================================
set -u

RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
FILES="${WHALE_FILES:-$(cd "$RUNTIME_DIR/.." && pwd)}"
HOME_DIR="${HOME:-$PWD}"
AI_DIR="$HOME_DIR/ai"
STATE="$RUNTIME_DIR/.ai_llama_state"
PORT_FILE="$RUNTIME_DIR/.ai_llama_port"
PID_FILE="$RUNTIME_DIR/.ai_llama.pid"
URL_FILE="$RUNTIME_DIR/.ai_llama_url"
LOG="$RUNTIME_DIR/.llama.log"
MIRROR="${WHALE_TERMUX_MIRROR:-https://mirrors.ustc.edu.cn/termux/apt/termux-main}"
PORT="${WHALE_LLAMA_PORT:-31710}"
MODEL_NAME="qwen2.5-1.5b-instruct-q4_k_m.gguf"
MODEL_URL="${LLAMA_MODEL_URL:-https://hf-mirror.com/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/$MODEL_NAME}"

# 前缀里的 .so 在 $PREFIX/lib：llama-server 是包装器，运行时 dlopen 实现库
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-$PREFIX/lib}"

CMD="${1:-}"
case "$CMD" in
  install|start|stop) ;;
  *) echo "用法：llama.sh install|start|stop"; exit 1 ;;
esac

[ "$CMD" = "start" ] && : > "$LOG"
exec > >(tee -a "$LOG") 2>&1

say() { printf '>>> %s\n' "$*"; }
fail() { printf '>>> [失败] %s\n' "$*" >&2; echo failed > "$STATE"; exit 1; }

mkdir -p "$AI_DIR/bin" "$AI_DIR/models" "$PREFIX/tmp"

# ---------- 安装：解析 Termux 仓库，按依赖逐个解包 ----------
INDEX=""
load_index() {
  [ -n "$INDEX" ] && return 0
  mkdir -p "$PREFIX/tmp"
  INDEX="$(mktemp -u "$PREFIX/tmp/pkgs.XXXXXX")"
echo "PROGRESS 5"
  say "读取软件包索引"
  curl -fsSL --retry 3 --connect-timeout 20 "$MIRROR/dists/stable/main/binary-aarch64/Packages" \
    -o "$INDEX" || fail "读取软件包索引失败（网络/代理不通）"
}

# 打印某个包的 Filename（池内相对路径）
pkg_file() {
  awk -v want="$1" '
    BEGIN { RS=""; FS="\n" }
    {
      name=""
      for (i=1;i<=NF;i++) {
        if ($i ~ /^Package: /) name=substr($i,10)
        if ($i ~ /^Filename: / && name==want) { print substr($i,11); exit }
      }
    }' "$INDEX"
}

pkg_depends() {
  awk -v want="$1" '
    BEGIN { RS=""; FS="\n" }
    {
      name=""
      for (i=1;i<=NF;i++) {
        if ($i ~ /^Package: /) name=substr($i,10)
        if ($i ~ /^Depends: / && name==want) { print substr($i,10); exit }
      }
    }' "$INDEX"
}

SEEN_PKGS=" "
install_pkg() {
  local name="$1" depth="${2:-0}"
  [ "$depth" -gt 6 ] && return 0
  case "$SEEN_PKGS" in *" $name "*) return 0 ;; esac
  SEEN_PKGS="$SEEN_PKGS$name "
  local rel
  rel="$(pkg_file "$name")"
  [ -n "$rel" ] || { say "跳过未知依赖：$name"; return 0; }
  case "$name" in *[!A-Za-z0-9+.-]*) say "依赖名异常：$name"; return 1 ;; esac
  local deb="$PREFIX/tmp/$name.deb"
  say "下载 $name"
  curl -fsSL --retry 3 --connect-timeout 20 "$MIRROR/$rel" -o "$deb" || { say "下载 $name 失败"; return 1; }
  if ! command -v dpkg-deb >/dev/null 2>&1; then
    say "缺少 dpkg-deb，无法解包"
    return 1
  fi
  # Termux 的 deb 内部路径是 data/data/com.termux/files/usr/...（6 层前缀），
  # 直接解到 $PREFIX 会多出一层 data/，要先把 usr 子树挪进前缀
  local tmpd="$PREFIX/tmp/deb-$name"
  rm -rf "$tmpd"; mkdir -p "$tmpd"
  dpkg-deb -x "$deb" "$tmpd" >/dev/null 2>&1 || { say "解包 $name 失败"; rm -rf "$tmpd"; return 1; }
  local base="$tmpd/data/data/com.termux/files/usr"
  if [ -d "$base" ]; then
    cp -a "$base/." "$PREFIX/" >/dev/null 2>&1 || { say "安装 $name 文件失败"; rm -rf "$tmpd"; return 1; }
  else
    cp -a "$tmpd/." "$PREFIX/" >/dev/null 2>&1 || { say "安装 $name 文件失败"; rm -rf "$tmpd"; return 1; }
  fi
  rm -rf "$tmpd"
  rm -f "$deb"
  # 依赖：Depends 形如 "libc++ (>= 27), libandroid-support, ..."
  local deps dep
  deps="$(pkg_depends "$name")"
  IFS=',' read -ra ARR <<< "$deps"
  for dep in "${ARR[@]:-}"; do
    dep="$(echo "$dep" | sed -E 's/\(.*\)//; s/^[[:space:]]+//; s/[[:space:]]+$//')"
    [ -z "$dep" ] && continue
    case "$dep" in libgcc|base|termux-am|*:*) continue ;; esac
    install_pkg "$dep" $((depth + 1))
  done
  return 0
}

install_impl() {
  if [ -x "$PREFIX/bin/llama-server" ]; then
echo "PROGRESS 35"
    say "llama-server 已存在，跳过二进制安装"
  else
    load_index
    install_pkg llama-cpp || fail "llama-cpp 安装失败（见日志）"
    [ -x "$PREFIX/bin/llama-server" ] || fail "安装后仍找不到 llama-server"
echo "PROGRESS 40"
    say "llama-server 已安装"
  fi
  local model="$AI_DIR/models/$MODEL_NAME"
  local have=0
  [ -s "$model" ] && have=$(( $(wc -c < "$model" 2>/dev/null || echo 0) ))
  if [ "$have" -lt $((50 * 1024 * 1024)) ]; then
  echo "PROGRESS 45"
  say "下载模型 $MODEL_NAME（约 1GB，首次较慢）"
    rm -f "$model" "$model.part"
    curl -fL --retry 3 -C - --connect-timeout 20 -o "$model.part" "$MODEL_URL" \
      || { rm -f "$model.part"; fail "模型下载失败（网络/代理不通）"; }
    [ -s "$model.part" ] || fail "模型下载后为空"
    mv -f "$model.part" "$model" || fail "模型落盘失败（空间不足？）"
  fi
  local got
  got="$(wc -c < "$model" 2>/dev/null || echo 0)"
  [ "$got" -gt $((50 * 1024 * 1024)) ] || fail "模型文件不完整（$got 字节）"
echo "PROGRESS 95"
  say "模型就绪：$model"
  echo installed > "$STATE"
echo "PROGRESS 100"
  say "安装完成：可在鲸坞页启动 llama.cpp，WebUI 端口显示在服务卡上"
}

start_impl() {
  [ -x "$PREFIX/bin/llama-server" ] || fail "还没安装 llama.cpp，请先点安装"
  local model="$AI_DIR/models/$MODEL_NAME"
  [ -s "$model" ] || fail "模型文件缺失，请重新安装"
  [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE" 2>/dev/null)" 2>/dev/null && { say "已在运行"; exit 0; }
  say "启动 llama-server（端口 $PORT）"
  nohup "$PREFIX/bin/llama-server" -m "$model" --host 127.0.0.1 --port "$PORT" \
    -c 4096 --no-warmup >"$LOG" 2>&1 &
  echo "$!" > "$PID_FILE"
  echo "$PORT" > "$PORT_FILE"
  echo "http://127.0.0.1:$PORT/" > "$URL_FILE"
  # 等它真正能应答
  for _ in $(seq 1 120); do
    (exec 3<>/dev/tcp/127.0.0.1/"$PORT") 2>/dev/null && { echo running > "$STATE"; say "就绪：http://127.0.0.1:$PORT/"; exit 0; }
    kill -0 "$(cat "$PID_FILE")" 2>/dev/null || fail "llama-server 启动后退出，详见日志"
    sleep 1
  done
  fail "等待 llama-server 就绪超时"
}

stop_impl() {
  if [ -f "$PID_FILE" ]; then
    local pid
    pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    if [ -n "${pid:-}" ] && kill -0 "$pid" 2>/dev/null; then
      say "停止 llama-server（pid $pid）"
      kill -TERM "$pid" 2>/dev/null || true
      for _ in $(seq 1 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
      kill -9 "$pid" 2>/dev/null || true
    fi
    rm -f "$PID_FILE"
  fi
  # 兜底：命令行里带本应用路径的 llama-server
  for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    c="$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null || true)"
    case "$c" in *"$AI_DIR"*llama-server*|*"$PREFIX/bin/llama-server"*) kill -9 "$(basename "$p")" 2>/dev/null || true ;; esac
  done
  echo stopped > "$STATE"
  say "已停止"
}

case "$CMD" in
  install) install_impl ;;
  start) start_impl ;;
  stop) stop_impl ;;
esac
