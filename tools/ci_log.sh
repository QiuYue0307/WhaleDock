#!/bin/bash
# 拉一次 CI 运行的日志，只打失败步骤和编译错误行
#
# 用法：bash tools/ci_log.sh <run_id> [grep 关键字]
set -u
cd "$(dirname "$0")/.." || exit 1
RUN="${1:?用法：bash tools/ci_log.sh <run_id> [关键字]}"
KEY="${2:-error •|Error:|error -}"
TOKEN="$(cat .gh_token)"
API="https://api.github.com/repos/QiuYue0307/WhaleDock"

JOB=$(curl -s -H "Authorization: Bearer $TOKEN" "$API/actions/runs/$RUN/jobs" |
  python3 -c "
import json,sys
for j in json.load(sys.stdin).get('jobs',[]):
    if j.get('conclusion') == 'failure':
        print(j['id']); break
")
[ -n "$JOB" ] || { echo "没有失败的 job"; exit 0; }

TMP=$(mktemp)
curl -sL -H "Authorization: Bearer $TOKEN" "$API/actions/jobs/$JOB/logs" -o "$TMP"
echo "== 失败步骤 =="
grep -E "^[0-9-]+T[0-9:.]+Z .*##\[error\]|Process completed with exit code" "$TMP" | tail -5
echo "== 错误行 =="
grep -E "$KEY" "$TMP" | tail -20
rm -f "$TMP"
