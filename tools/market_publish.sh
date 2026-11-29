#!/usr/bin/env bash
# 生成插件市场分页数据并推到公开仓 QiuYue0307/WhaleDock-market
#
# 上游只有一份 18MB 全量 plugins.json（没有分页接口），所以切片由我们自己做：
#   tools/market_slice.py 切成 「分类 × 排序」的 50 条一页
#   本脚本把产物推到公开仓，App 端用 jsDelivr 按页取：
#     https://cdn.jsdelivr.net/gh/QiuYue0307/WhaleDock-market@main/index.json
#     https://cdn.jsdelivr.net/gh/QiuYue0307/WhaleDock-market@main/d/all__stars/p0000.json
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="QiuYue0307/WhaleDock-market"
OUT="build/market"
[ -f .gh_token ] || { echo "缺 .gh_token"; exit 1; }
TOKEN="$(cat .gh_token)"

echo "== 1/3 切片 =="
rm -rf "$OUT"
python3 tools/market_slice.py --fetch --out "$OUT"

echo "== 2/3 确认公开仓存在 =="
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $TOKEN" \
  "https://api.github.com/repos/$REPO")
if [ "$code" = "404" ]; then
  echo "  建仓 $REPO"
  curl -s -X POST -H "Authorization: Bearer $TOKEN" \
    -H 'Accept: application/vnd.github+json' \
    https://api.github.com/user/repos \
    -d "{\"name\":\"$(basename "$REPO")\",\"description\":\"WhaleDock 插件市场分页数据（自动生成，勿手改）\",\"private\":false,\"has_issues\":false,\"has_wiki\":false}" \
    -o /dev/null -w '  http %{http_code}\n'
  sleep 3
fi

echo "== 3/3 推送 =="
cd "$OUT"
git init -q 2>/dev/null || true
git add -A
git -c user.email=market@whaledock -c user.name=whaledock commit -q -m "market: $(date +%Y%m%d%H%M) ($(python3 -c "import json;print(json.load(open('index.json'))['total'])") 条)" || echo "  无变化"
ok=0
for i in 1 2 3 4 5 6; do
  # 错误信息打码：token 拼在 URL 里，直接 tail 会泄出去
  if git push -q -f "https://x-access-token:${TOKEN}@github.com/${REPO}.git" HEAD:main 2>.mkt_push.err; then
    echo "  推送成功"
    ok=1
    break
  fi
  echo "  第 $i 次失败：$(tail -1 .mkt_push.err | sed 's/x-access-token:[^@]*@/***@/g')"
  sleep 4
done
if [ "$ok" != "1" ]; then
  echo "[失败] 6 次推送都失败，CDN 仍指向旧数据，请重试" >&2
  exit 1
fi
echo "== 完成：https://cdn.jsdelivr.net/gh/${REPO}@main/index.json =="
