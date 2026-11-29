#!/bin/bash
# 把截图交给视觉模型读成文字（真机反馈基本是截图，逐字读比猜可靠）
#
# 用法：
#   bash tools/shot.sh <图片> [问题]
# 默认问「逐字读出界面上所有可见文字，并描述布局与异常」。
# Key 取 AAA/DSH/API_KEY.txt 里「智谱」那一行（格式 <id>.<secret>），
# 也可以用环境变量 ZHIPU_API_KEY 覆盖。
set -u
IMG="${1:?用法：bash tools/shot.sh <图片> [问题]}"
PROMPT="${2:-逐字读出界面上所有可见文字，按从上到下顺序；然后描述布局结构；最后指出看起来异常的地方}"
[ -f "$IMG" ] || { echo "找不到图片：$IMG"; exit 1; }

KEY="${ZHIPU_API_KEY:-}"
if [ -z "$KEY" ]; then
  KEYFILE="/sdcard/AAA/DSH/API_KEY.txt"
  KEY=$(grep -i "智谱" "$KEYFILE" 2>/dev/null | head -1 | sed 's/.*[:：]//' | tr -d ' ')
fi
[ -n "$KEY" ] || { echo "没有智谱 Key（放到 AAA/DSH/API_KEY.txt 或设 ZHIPU_API_KEY）"; exit 1; }

B64FILE=$(mktemp)
base64 -w0 "$IMG" > "$B64FILE"
BODY=$(mktemp)
python3 - "$B64FILE" "$PROMPT" > "$BODY" <<'PY'
import json, sys
with open(sys.argv[1]) as fh:
    b64 = fh.read().strip()
prompt = sys.argv[2]
print(json.dumps({
    "model": "glm-4v-flash",
    "messages": [{"role": "user", "content": [
        {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}},
        {"type": "text", "text": prompt},
    ]}],
}, ensure_ascii=False))
PY

curl -s --max-time 90 "https://open.bigmodel.cn/api/paas/v4/chat/completions" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  --data-binary "@$BODY" |
python3 -c "
import json,sys
d=json.load(sys.stdin)
if 'choices' in d:
    print(d['choices'][0]['message']['content'])
else:
    print('识图失败：', json.dumps(d, ensure_ascii=False)[:400])
"
rm -f "$BODY" "$B64FILE"
