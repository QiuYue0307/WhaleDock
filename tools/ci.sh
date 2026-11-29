#!/bin/bash
# 一条命令走完「自检 → 提交 → 推送 → 等 CI → 报结果」
#
# 为什么要它：手机上推送经常 SSL eof（要重试好几次），CI 要等 6-10 分钟，
# 以前每推一次都要手动重试+轮询，一轮下来几十条命令。这里一次搞定。
#
# 凭据从 .gh_token 读，只经环境变量交给 git（不进命令行参数、不进 URL），
# 避免 token 落到进程列表、shell 历史和 CI 日志里。
#
# 用法：
#   bash tools/ci.sh "提交信息"
#   bash tools/ci.sh "提交信息" --no-wait     # 只推到 CI，不等结果
set -u
cd "$(dirname "$0")/.." || exit 1

MSG="${1:-}"
if [ -z "$MSG" ]; then
  echo "用法：bash tools/ci.sh \"提交信息\" [--no-wait]"
  exit 1
fi
WAIT=1
[ "${2:-}" = "--no-wait" ] && WAIT=0

[ -f .gh_token ] || { echo "缺 .gh_token"; exit 1; }
TOKEN="$(cat .gh_token)"
API="https://api.github.com/repos/QiuYue0307/WhaleDock"

# 用环境变量读接口，不依赖 curl（dsh-Go 的 Ubuntu 里没有 curl）
gh_get() {
  python3 - "$API$1" "$TOKEN" <<'PY'
import sys, urllib.request
url, tok = sys.argv[1], sys.argv[2]
req = urllib.request.Request(url, headers={
    "Authorization": "Bearer " + tok,
    "User-Agent": "whaledock-ci",
    "Accept": "application/vnd.github+json",
})
print(urllib.request.urlopen(req, timeout=40).read().decode())
PY
}

echo "== 1/5 本地检查 =="
bash tools/check.sh || { echo "本地检查未过，停止"; exit 1; }
bash tools/lint.sh || { echo "启发式检查未过，停止"; exit 1; }

echo "== 2/5 提交 =="
git add -A
if git diff --cached --quiet; then
  echo "没有改动，跳过提交"
else
  git -c user.name="QiuYue0307" \
      -c user.email="qiuyue0307@users.noreply.github.com" \
      commit -q -m "$MSG" || exit 1
fi
SHA="$(git rev-parse HEAD)"
echo "提交 $SHA"

echo "== 3/5 推送（失败自动重试） =="
AUTH="$(printf 'x-access-token:%s' "$TOKEN" | base64 | tr -d '\n')"
ok=0
for i in 1 2 3 4 5 6 7 8; do
  OUT=$(GIT_CONFIG_COUNT=1 \
        GIT_CONFIG_KEY_0="http.https://github.com/.extraheader" \
        GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $AUTH" \
        git push origin main 2>&1 | tail -2)
  case "$OUT" in
    *"main -> main"*|*"Everything up-to-date"*) ok=1; break ;;
  esac
  echo "  第 $i 次失败，20 秒后重试"
  sleep 20
done
[ "$ok" = 1 ] || { echo "推送始终失败：$OUT"; exit 1; }
echo "推送成功"

[ "$WAIT" = 1 ] || { echo "（--no-wait：不等 CI）"; exit 0; }

echo "== 4/5 等待 CI（最多 20 分钟） =="
RUN=""
for i in $(seq 1 20); do
  RUN=$(gh_get "/actions/runs?per_page=5" | python3 -c "
import json,sys
sha=sys.argv[1]
for r in json.load(sys.stdin).get('workflow_runs',[]):
    if r['head_sha'].startswith(sha[:7]):
        print(r['id']); break
" "$SHA")
  [ -n "$RUN" ] && break
  sleep 10
done
[ -n "$RUN" ] || { echo "没找到对应的 CI 运行"; exit 1; }
echo "运行 ID $RUN"

S=""
for i in $(seq 1 40); do
  S=$(gh_get "/actions/runs/$RUN" | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d.get('conclusion'))")
  case "$S" in
    completed*) break ;;
  esac
  sleep 30
done

echo "== 5/5 结果 =="
echo "CI $S"
case "$S" in
  *success*)
    gh_get "/releases?per_page=1" | python3 -c "
import json,sys
r=json.load(sys.stdin)[0]
size=[round(a['size']/1048576,1) for a in r.get('assets',[])]
print('产物：', r['tag_name'], size, 'MB')
" ;;
  *)
    echo "构建失败，拉日志：bash tools/ci_log.sh $RUN"
    exit 1 ;;
esac
