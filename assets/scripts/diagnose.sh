#!/bin/bash
# ============================================================
# 鲸坞 · 一键体检
# 输出：CHECK key=... status=ok|warn|fail label=... detail=...
# ============================================================
set -u
RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"

# 每行同时进报告缓冲：界面上是给人看的摘要，排障时要能从文件里取原文
REPORT=""
row() {
  local line
  line="$(printf 'CHECK key=%s status=%s label=%s detail=%s' "$1" "$2" "$3" "$4")"
  printf '%s\n' "$line"
  REPORT="${REPORT}${line}"$'\n'
}

# 内存
MEM="$(awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{if(t>0) printf "%d %d", t/1024, a/1024}' /proc/meminfo 2>/dev/null)"
TOT="${MEM%% *}"; AVM="${MEM##* }"
if [ "${AVM:-0}" -lt 300 ]; then
  row mem fail "可用内存" "仅剩 ${AVM}MB，运行协议端可能被系统结束"
elif [ "${AVM:-0}" -lt 800 ]; then
  row mem warn "可用内存" "剩余 ${AVM}MB，余量偏紧"
else
  row mem ok "可用内存" "剩余 ${AVM}MB，总计 ${TOT}MB"
fi

# 引擎：迁移后运行时树在 $FILES/rt/<版本>，入口是 node_modules/.bin/dsh
FILES="${WHALE_FILES:-${FILES_DIR:-$(cd "$(dirname "$0")/.." && pwd)}}"
RT=""
for d in "$FILES"/rt/*; do
  [ -x "$d/node_modules/.bin/dsh" ] && RT="$d" && break
done
if [ -n "$RT" ]; then
  V="$(PATH="$PREFIX/bin:$PATH" "$PREFIX/bin/node" "$RT/node_modules/.bin/dsh" --version 2>&1 | tail -1)"
  row dsh ok "DSH 引擎" "已安装 ${V:-版本未知}"
else
  row dsh warn "DSH 引擎" "未安装，请在主页执行「部署」"
fi

# 端口：只报「被占用」的（空闲没有信息量，不再一次列一屏）。
# 前缀里没有 python3，用 bash 的 /dev/tcp 探活（连得上=有人占着）。
# 3080 是宿主 Termux 的 DSH，不算本应用要用的端口，不列进来
port_busy() {
  (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && return 0
  return 1
}
BUSY_PORTS=""
# 本项目自己的服务端口（DSH 引擎 / AstrBot / NapCat / llama）不应被判成「被占用」：
# 它们跑着就是正常，之前把 AstrBot 的 6185、NapCat 的 6099 报成故障
OWN_PORTS=""
for f in port webui_port .ai_llama_port .qq_port .astrbot_port; do
  # 端口记号散在 .whaledock 与 app-runtime 两个目录
  for d in "$STATE_DIR" "$RUNTIME_DIR"; do
    [ -f "$d/$f" ] || continue
    case "$f" in
      dsh.pid) # pid 文件不是端口，跳过
        continue ;;
      *.pid) continue ;;
    esac
    v="$(cat "$d/$f" 2>/dev/null || true)"
    case "$v" in ''|*[!0-9]*) continue ;; esac
    OWN_PORTS="$OWN_PORTS $v"
  done
done
# AstrBot 固定 6185，NapCat/SnowLuma 固定 6099/5099：只有「没装服务却占着」才报
for p in 3081 3082 3083 3084 6199; do
  case " $OWN_PORTS " in *" $p "*) continue ;; esac
  if port_busy "$p"; then BUSY_PORTS="$BUSY_PORTS $p"; fi
done
if [ -n "$BUSY_PORTS" ]; then
  row port warn "端口占用" "端口${BUSY_PORTS} 已被其他程序占用，可能影响对应服务"
else
  row port ok "端口" "工作端口未被占用"
fi

# 附加内容：属于可选组件，没装就不必出现在体检结果里
if [ -d "$HOME/napcat" ] || [ -d "$HOME/lagrange" ] || [ -d "$HOME/LLBot" ]; then
  row qq ok "QQ 协议端" "已安装"
fi

if [ -f "$HOME/AstrBot/main.py" ]; then
  row astrbot ok "AstrBot" "已安装"
fi

# 镜像连通性（可通过环境变量关闭）
if [ "${WHALEDOCK_SKIP_NET:-0}" != "1" ]; then
  if curl -fsS --max-time 6 -o /dev/null "https://registry.npmmirror.com/-/v1/search?text=dsh&size=1" 2>/dev/null; then
    row npm ok "npm 镜像" "registry.npmmirror.com 可达"
  else
    row npm warn "npm 镜像" "不可达，插件安装可能失败"
  fi
fi

# 安全
if [ -f "$HOME/napcat/config/webui.json" ]; then
  H="$("$PREFIX/bin/node" -e "let c={};try{c=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8'))}catch(e){};console.log(c.host||'')" "$HOME/napcat/config/webui.json" 2>/dev/null || true)"
  # 三态：只有明确读到 127.0.0.1/localhost 才算安全；解析失败或空值不能当安全
  case "$H" in
    0.0.0.0|::) row sec fail "NapCat 监听" "监听所有网卡，建议改回 127.0.0.1" ;;
    127.0.0.1|localhost) row sec ok "NapCat 监听" "仅本机" ;;
    *) row sec warn "NapCat 监听" "无法确认监听地址，请手动检查 webui.json" ;;
  esac
fi

# 体检结果另存一份：排障时能直接取文本，不必让人截图
printf '# %s 体检\n%s' "$(date '+%Y-%m-%d %H:%M:%S')" "$REPORT" \
  > "$RUNTIME_DIR/diagnose.log" 2>/dev/null || true
