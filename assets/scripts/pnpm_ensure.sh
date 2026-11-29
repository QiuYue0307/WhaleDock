#!/usr/bin/env bash
# 确保前缀里有可用的 pnpm（DSH 的插件管理器靠它装依赖）
#
# 为什么不用 `npm install -g`：Termux 的 npm 会把全局前缀烤死在
# data/data/com.termux/files/usr，应用的前缀不一定是那个路径，装完
# 命令常落在用户看不到的地方——表面上"安装成功"，实际 `pnpm` 仍是 ENOENT。
# 这里直接从 npm registry 取下 tarball 解到应用自己的前缀里，路径完全可控。
#
# 用法：source 之后调用 ensure_pnpm；成功返回 0，失败返回非 0 并把原因打到 stdout。
# 需要 PREFIX 已导出。
ensure_pnpm() {
  local bin="$PREFIX/bin/pnpm"
  if [ -x "$bin" ]; then
    return 0
  fi
  local node="$PREFIX/bin/node"
  [ -x "$node" ] || { echo "缺少 node，无法安装 pnpm"; return 1; }

  local tmp tgz ver url
  tmp="$(mktemp -d 2>/dev/null || echo "$PREFIX/tmp/pnpm.$$")"
  mkdir -p "$tmp" || return 1

  url="https://registry.npmjs.org/pnpm/-/pnpm-latest.tgz"
  # 先取 latest 的真实 tarball 地址（-latest.tgz 不被 registry 支持时兜底）
  ver="$(curl -fsSL --retry 2 --connect-timeout 15 "$PREFIX/npm-latest.json" 2>/dev/null || true)"
  if command -v python3 >/dev/null 2>&1; then
    url="$(curl -fsSL --retry 2 --connect-timeout 15 https://registry.npmjs.org/pnpm/latest 2>/dev/null \
      | python3 -c 'import json,sys;print(json.load(sys.stdin)["dist"]["tarball"])' 2>/dev/null || true)"
  fi
  [ -n "$url" ] || url="https://registry.npmjs.org/pnpm/-/pnpm-latest.tgz"

  tgz="$tmp/pnpm.tgz"
  if ! curl -fsSL --retry 3 --connect-timeout 20 "$url" -o "$tgz" 2>/dev/null; then
    rm -rf "$tmp"
    echo "pnpm 下载失败（$url）"
    return 1
  fi

  local dest="$PREFIX/lib/node_modules/pnpm"
  rm -rf "$dest" 2>/dev/null || true
  mkdir -p "$PREFIX/lib/node_modules" || { rm -rf "$tmp"; echo "无法创建 lib/node_modules"; return 1; }
  if ! tar -xzf "$tgz" -C "$tmp" 2>/dev/null; then
    rm -rf "$tmp"; echo "pnpm 包解压失败"; return 1
  fi
  mv "$tmp/package" "$dest" 2>/dev/null || { rm -rf "$tmp"; echo "pnpm 落盘失败"; return 1; }
  rm -rf "$tmp"

  # 入口脚本：不依赖全局 node_modules 的解析规则，写死相对路径
  cat > "$bin" <<'EOF'
#!/usr/bin/env bash
SELF="$0"
case "$SELF" in
  */*) PREFIX_BIN="$(cd "$(dirname "$SELF")" && pwd)" ;;
  *) PREFIX_BIN="$(cd "$(dirname "$(command -v "$SELF")")" && pwd)" ;;
esac
exec "$PREFIX_BIN/node" "$PREFIX_BIN/../lib/node_modules/pnpm/bin/pnpm.cjs" "$@"
EOF
  chmod 755 "$bin" 2>/dev/null || true

  if [ -x "$PREFIX/bin/node" ] && "$bin" --version >/dev/null 2>&1; then
    return 0
  fi
  echo "pnpm 安装后仍无法运行"
  return 1
}

# 插件构建放行：github 源插件靠 prepare 脚本构建，pnpm 默认拦着
ensure_pnpm_policy() {
  local dir="$HOME/.dsh/profiles/web"
  [ -d "$dir" ] || return 0
  local f="$dir/pnpm-workspace.yaml"
  if [ ! -f "$f" ]; then
    printf 'onlyBuiltDependencies: []\n' > "$f" 2>/dev/null || true
  fi
  return 0
}
