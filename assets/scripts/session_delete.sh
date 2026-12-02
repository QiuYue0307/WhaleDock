#!/usr/bin/env bash
# 永久删除一个 DSH 会话：会话目录 + 投影缓存
# 用法：session_delete.sh <sessionId>
# 只接受安全字符，避免把任意路径拼进 rm。
set -u

ID="${1:-}"
case "$ID" in
  ''|*[!A-Za-z0-9._-]*) echo "invalid session id"; exit 2 ;;
esac

HOME_DIR="${HOME:-$PWD}"
ROOT="$HOME_DIR/.dsh"
[ -d "$ROOT" ] || { echo "no dsh home"; exit 1; }

removed=0
# 会话目录：project/<id> 或 project/session-<id>
for base in "$ROOT"/sessions/*; do
  [ -d "$base" ] || continue
  for d in "$base"/*; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    if [ "$name" = "$ID" ] || [ "$name" = "session-$ID" ]; then
      rm -rf -- "$d" && removed=$((removed + 1))
    fi
  done
done

# 投影缓存：<id>.json 或 session-<id>.json
for f in "$ROOT"/storages/session_projcache/sessions/*.json; do
  [ -f "$f" ] || continue
  name="$(basename "$f" .json)"
  if [ "$name" = "$ID" ] || [ "$name" = "session-$ID" ]; then
    rm -f -- "$f" && removed=$((removed + 1))
  fi
done

if [ "$removed" -eq 0 ]; then
  echo "not found"
  exit 3
fi
echo "deleted $removed"
