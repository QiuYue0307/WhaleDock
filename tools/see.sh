#!/bin/bash
# 看屏幕：从手机截图目录里取最新一张，交给视觉模型读成文字
#
# 用法：
#   bash tools/see.sh              # 读最新一张
#   bash tools/see.sh <图片路径>    # 读指定图
#   bash tools/see.sh -l           # 只列出已有截图
#
# 图片从哪来：
#   1) 本地渲染：python3 tools/preview.py 图标|开屏|卡片 → /sdcard/AAA/DSH/preview/
#   2) 用户发来的截图/录屏：截图直接放 /sdcard/AAA/DSH/，录屏用 tools/frames.sh 抽帧
set -u
DIR="/sdcard/AAA/DSH/preview"

if [ "${1:-}" = "-l" ]; then
  ls -lt "$DIR" 2>/dev/null | head -10
  exit 0
fi

IMG="${1:-}"
if [ -z "$IMG" ]; then
  IMG=$(ls -t "$DIR"/*.png 2>/dev/null | head -1)
fi
[ -n "$IMG" ] || { echo "没有图。先跑 python3 tools/preview.py 图标|开屏|卡片"; exit 1; }
[ -f "$IMG" ] || { echo "找不到文件：$IMG"; exit 1; }

echo "看图：$IMG"
exec bash "$(dirname "$0")/shot.sh" "$IMG" \
  "${2:-逐字读出界面上的文字，按从上到下顺序；然后描述各区块的位置与大小关系；最后指出异常的、重叠的、看不清的地方}"
