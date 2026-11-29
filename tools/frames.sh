#!/bin/bash
# 从录屏视频里抽关键帧，拼成一张图看动画
#
# 用法：bash tools/frames.sh <视频> [帧数]
# 手机系统录屏 → 把 mp4 丢进 /sdcard/AAA/DSH/ → 这里抽帧 → 再用 see.sh 读
set -u
V="${1:?用法：bash tools/frames.sh <视频> [帧数]}"
N="${2:-6}"
[ -f "$V" ] || { echo "找不到视频：$V"; exit 1; }
OUT="$(mktemp -d)"

# 抽 N 帧（等间隔），每帧缩到 360 宽，横向拼接
ffmpeg -loglevel error -i "$V" -vf "fps=$N/$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$V" 2>/dev/null | cut -d. -f1),scale=360:-1" \
  "$OUT/f%02d.png" 2>&1 | tail -3

ls "$OUT"/f*.png >/dev/null 2>&1 || { echo "抽帧失败"; exit 1; }
DEST="/sdcard/AAA/DSH/shots/frames-$(date +%H%M%S).png"
ffmpeg -loglevel error -i "$OUT/f%02d.png" -filter_complex "tile=${N}x1" -frames:v 1 "$DEST"
echo "拼图：$DEST"
rm -rf "$OUT"
