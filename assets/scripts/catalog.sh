#!/bin/bash
# ============================================================
# 鲸坞 · 插件目录（dsh-plugin-catalog）
# 将一万余条目录记录转换为轻量 TSV，界面按行读取，避免解析大体积 JSON
# 输出：name<TAB>category<TAB>中文描述
# ============================================================
set -u
RUNTIME_DIR="$(cd "$(dirname "$0")" && pwd)"
CACHE="$RUNTIME_DIR/runtime_catalog.tsv"
PKG_URL="https://registry.npmmirror.com/dsh-plugin-catalog"

say() { printf '>>> %s\n' "$*" >&2; }

# 目录每日更新一次即可，命中当日缓存时直接返回
if [ -f "$CACHE" ] && [ "$(find "$CACHE" -mtime +0 2>/dev/null)" = "" ]; then
  cat "$CACHE"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "正在获取插件目录"
python3 - "$PKG_URL" "$TMP" <<'PY' || exit 1
import json, sys, urllib.request

url, tmp = sys.argv[1], sys.argv[2]
req = urllib.request.Request(url, headers={'User-Agent': 'ohwhale'})
data = json.load(urllib.request.urlopen(req, timeout=30))
ver = data['dist-tags']['latest']
tarball = data['versions'][ver]['dist']['tarball']
open(tmp + '/cat.tgz', 'wb').write(urllib.request.urlopen(tarball, timeout=120).read())
print('downloaded', ver, file=sys.stderr)
PY

tar -xzf "$TMP/cat.tgz" -C "$TMP" package/plugins.json 2>/dev/null || exit 1

python3 - "$TMP/package/plugins.json" "$CACHE" <<'PY' || exit 1
import json, sys

src, dest = sys.argv[1], sys.argv[2]
d = json.load(open(src, encoding='utf-8'))
rows = []
for p in d.get('plugins', []):
    name = (p.get('name') or '').strip()
    cat = ((p.get('category') or '') or '').strip()
    desc = p.get('description') or {}
    if isinstance(desc, dict):
        desc = desc.get('zh') or desc.get('en') or ''
    desc = ' '.join(str(desc).split())[:80]
    if name:
        rows.append('%s\t%s\t%s' % (name.replace('\t', ' '), cat, desc.replace('\t', ' ')))
open(dest, 'w', encoding='utf-8').write('\n'.join(rows) + '\n')
print('rows', len(rows), file=sys.stderr)
PY

cat "$CACHE"
