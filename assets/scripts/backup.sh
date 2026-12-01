#!/bin/bash
# ============================================================
# 鲸坞 · 备份 / 恢复 / 回滚
#
# 用法：
#   backup.sh create [auto|manual|pre-upgrade]
#   backup.sh list
#   backup.sh restore <名称>
#   backup.sh export <名称> <目标目录>
#   backup.sh rollback          # 回到最近一次 pre-upgrade 备份
#
# 备份内容仅包含配置与数据，node_modules 等可重新生成的目录不计入
# ============================================================
set -u

RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
BK_DIR="${WHALEDOCK_BACKUP_DIR:-$HOME/whaledock-backups}"
CMD="${1:-list}"
# 英文名从 ohwhale 改为 whaledock 后，旧目录里的备份要迁到新目录，
# 否则升级一次就看不到以前的手动备份
OLD_BK_DIR="$HOME/ohwhale-backups"
if [ -d "$OLD_BK_DIR" ] && [ ! -d "$BK_DIR" ]; then
  mv "$OLD_BK_DIR" "$BK_DIR" 2>/dev/null || true
fi
mkdir -p "$BK_DIR"

say() { printf '>>> %s\n' "$*" >&2; }

# 要备份的相对路径（相对 $HOME）
PATHS=(
  ".dsh/.credentials.yaml"
  ".dsh/profiles/web/package.json"
  ".dsh/profiles/web/cordis.yml"
  ".dsh/profiles/web/cordis.patch.yml"
  ".dsh/profiles/web/pnpm-workspace.yaml"
  ".dsh/config.yml"
  "AstrBot/data/config"
  "AstrBot/config"
  "napcat/config"
  "lagrange/appsettings.json"
  "LLBot"
)

# 可选的「重内容」：会话记录与工作区文件。
# 单独一个开关是因为它们可能很大（工作区是用户自己的文件），
# 默认只备份配置；界面里勾上才带上。
EXTRA_PATHS=(
  ".dsh/sessions"
  ".dsh/projects"
)

create_backup() {
  local kind="${1:-manual}"
  local with_content="${WHALEDOCK_BACKUP_CONTENT:-0}"
  local ts name tmp
  ts="$(date +%Y%m%d-%H%M%S)"
  name="whaledock-${kind}-${ts}.tar.gz"
  tmp="$(mktemp -d)"

  local manifest="$tmp/list.txt"
  : > "$manifest"
  local p
  for p in "${PATHS[@]}"; do
    [ -e "$HOME/$p" ] && printf '%s\n' "$p" >> "$manifest"
  done
  # 勾了「连同对话与工作区」才带这些：会话文件与工作区目录
  if [ "$with_content" = "1" ]; then
    for p in "${EXTRA_PATHS[@]}"; do
      [ -e "$HOME/$p" ] && printf '%s\n' "$p" >> "$manifest"
    done
  fi
  # 状态文件放进同一个包（以前另存 .extra，导出/导入只拷主包 → 恢复后状态与内容全丢）
  mkdir -p "$tmp/.whaledock_backup_state"
  # 运行态记号的真实位置：.dsh_state/.webui_port/.deploy_state 在 $HOME/.whaledock，
  # 附加服务那几个在脚本目录。以前全按脚本目录找，前三个从来没被备份过
  for p in .dsh_state .webui_port .deploy_state .dsh.pid port; do
    [ -e "$HOME/.whaledock/$p" ] && cp "$HOME/.whaledock/$p" "$tmp/.whaledock_backup_state/" 2>/dev/null
  done
  for p in .qq_state .qq_provider .astrbot_state; do
    [ -e "$RUNTIME_DIR/$p" ] && cp "$RUNTIME_DIR/$p" "$tmp/.whaledock_backup_state/" 2>/dev/null
  done

  if [ ! -s "$manifest" ]; then
    say "没有可备份的配置文件"
    rm -rf "$tmp"
    return 1
  fi

  local tar_err="$tmp/tar.err" tar_rc=0
  ( cd "$HOME" && tar -czf "$BK_DIR/$name" --exclude='node_modules' --exclude='.cache' \
        --exclude='__pycache__' -T "$manifest" ) 2>"$tar_err" || tar_rc=$?
  # tar 退出 1 通常只是「文件在打包时变化」的警告；只要包非空且能列出内容，就算成功
  if [ "$tar_rc" -le 1 ] && [ -s "$BK_DIR/$name" ] && tar -tzf "$BK_DIR/$name" >/dev/null 2>&1; then
    # 状态文件追加进同一个压缩包（tar -rf 对 .tar.gz 不适用，故先解压再重打包）
    if [ -d "$tmp/.whaledock_backup_state" ] && [ -n "$(ls -A "$tmp/.whaledock_backup_state" 2>/dev/null)" ]; then
      local raw="$tmp/main.tar"
      if gzip -dc "$BK_DIR/$name" > "$raw" 2>/dev/null; then
        ( cd "$tmp" && tar -rf "$raw" .whaledock_backup_state ) 2>/dev/null || true
        # 只有在「能解压且能列出内容」时才替换：中途失败就把好包换成残包
        if gzip -c "$raw" > "$BK_DIR/$name.tmp" 2>/dev/null \
           && tar -tzf "$BK_DIR/$name.tmp" >/dev/null 2>&1; then
          mv -f "$BK_DIR/$name.tmp" "$BK_DIR/$name"
        else
          rm -f "$BK_DIR/$name.tmp" 2>/dev/null || true
          say "状态文件未能并进备份包（原备份保持可用）"
        fi
      fi
    fi
    say "已备份：$name（$(du -h "$BK_DIR/$name" | cut -f1)）"
    # 自动备份仅保留最近 3 份，避免长期占用空间
    if [ "$kind" = "auto" ]; then
      ls -1t "$BK_DIR"/whaledock-auto-*.tar.gz "$BK_DIR"/ohwhale-auto-*.tar.gz 2>/dev/null | tail -n +4 | xargs -r rm -f
    fi
    rm -rf "$tmp"
    return 0
  fi
  say "备份失败：$(tail -n 1 "$tar_err" 2>/dev/null | cut -c1-180)"
  rm -f "$BK_DIR/$name" 2>/dev/null || true
  rm -rf "$tmp"
  return 1
}

list_backups() {
  local f
  for f in "$BK_DIR"/*.tar.gz; do
    [ -e "$f" ] || continue
    printf 'BK name=%s size=%s time=%s\n' "$(basename "$f")" \
      "$(stat -c %s "$f" 2>/dev/null || echo 0)" \
      "$(stat -c %y "$f" 2>/dev/null | cut -d. -f1)"
  done
}

restore_backup() {
  local name="$1"
  local f="$BK_DIR/$name"
  [ -f "$f" ] || { say "未找到备份：$name"; return 1; }
  say "正在校验备份"
  tar -tzf "$f" >/dev/null 2>&1 || { say "备份文件已损坏，无法还原"; return 1; }
  # 路径穿越：绝对路径、..、白名单外的首层目录一律拒绝（否则任意 tar 可覆盖 $HOME 下任意文件）
  local bad=""
  bad="$(tar -tzf "$f" 2>/dev/null | awk '
    /^\.whaledock_backup_state\/(\.deploy_state|\.dsh_state|\.qq_state|\.qq_provider|\.astrbot_state|\.webui_port)$/ { next }
    /^\// || /\.\./ { print; exit }
    /^(\.dsh|AstrBot|napcat|lagrange|LLBot|\.whaledock)\// { next }
    { print; exit }')"
  if [ -n "$bad" ]; then
    say "备份包含不可信的路径：$bad，已拒绝还原"
    return 1
  fi
  # 符号链接成员拒绝：它不会越界写，但会在 $HOME 里留下持久重定向
  if tar -tvzf "$f" 2>/dev/null | grep -qE '^[lh]'; then
    say "备份包含符号链接，已拒绝还原"
    return 1
  fi
  say "正在还原（覆盖同名配置）"
  tar -xzf "$f" -C "$HOME" --exclude='.whaledock_backup_state*' \
    --no-same-owner --no-overwrite-dir || { say "还原失败，详见上方输出"; return 1; }
  # 状态文件从包内目录还原到脚本目录（以前在 .extra 里，导出/导入会丢）
  if tar -tzf "$f" 2>/dev/null | grep -q '^\.whaledock_backup_state/'; then
    local st
    st="$(mktemp -d)"
    tar -xzf "$f" -C "$st" .whaledock_backup_state 2>/dev/null || true
    if [ -d "$st/.whaledock_backup_state" ]; then
      # 只恢复白名单里的状态文件：既修掉「* 不匹配 .xxx 导致状态从来没恢复」，
      # 也挡住往脚本目录写任意文件（导入一个 tar 就能覆盖 sysinfo.sh）
      for n in .deploy_state .dsh_state .qq_state .qq_provider .astrbot_state .webui_port; do
        [ -f "$st/.whaledock_backup_state/$n" ] || continue
        case "$n" in
          .dsh_state|.webui_port|.deploy_state)
            cp -f "$st/.whaledock_backup_state/$n" "$HOME/.whaledock/$n" 2>/dev/null || true ;;
          *)
            cp -f "$st/.whaledock_backup_state/$n" "$RUNTIME_DIR/$n" 2>/dev/null || true ;;
        esac
      done
    fi
    rm -rf "$st"
  fi
  say "还原完成：$name"
  say "提示：相关服务需重启后生效"
  return 0
}

export_backup() {
  local name="$1" dest="${2:-/storage/emulated/0/AAA/DSH}"
  local f="$BK_DIR/$name"
  [ -f "$f" ] || { say "未找到备份：$name"; return 1; }
  mkdir -p "$dest" 2>/dev/null
  cp "$f" "$dest/$name" || { say "导出失败，目标目录不可写"; return 1; }
  say "已导出到 $dest/$name"
}

import_backup() {
  local src="$1"
  [ -f "$src" ] || { say "找不到备份文件：$src"; return 1; }
  local name
  name="$(basename "$src")"
  # 外来文件先拷进备份目录再按名字恢复：restore 的判据是目录内的文件名
  if [ -e "$BK_DIR/$name" ]; then
    name="${name%.tar.gz}-imported-$(date +%H%M%S).tar.gz"
  fi
  cp "$src" "$BK_DIR/$name" || { say "复制失败，目标目录不可写"; return 1; }
  restore_backup "$name"
}

rollback_last() {
  local last
  last="$(ls -1t "$BK_DIR"/whaledock-pre-upgrade-*.tar.gz "$BK_DIR"/ohwhale-pre-upgrade-*.tar.gz 2>/dev/null | head -1)"
  [ -n "$last" ] || { say "没有可回滚的备份"; return 1; }
  restore_backup "$(basename "$last")"
}

case "$CMD" in
  create) create_backup "${2:-manual}" ;;
  list) list_backups ;;
  restore) restore_backup "${2:-}" ;;
  export) export_backup "${2:-}" "${3:-/storage/emulated/0/AAA/DSH}" ;;
  import) import_backup "${2:-}" ;;
  rollback) rollback_last ;;
  *) echo "用法：backup.sh create|list|restore|export|rollback"; exit 1 ;;
esac
