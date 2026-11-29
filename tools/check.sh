#!/bin/bash
# 推之前先跑这个。
#
# 本机（Termux）没有 Flutter/Android SDK，编不出 APK，但能挡住两类最蠢的错误：
#   1. 语法解析不过（dart format 会报 "could not be parsed"）
#   2. 结构性错（重复定义、把 void 结果当值用、$ 后跟了非法字符）
# 真实编译还是要靠 CI，但这两类是实际踩过的，推之前花两分钟能省一次死等。
#
# 用法：bash tools/check.sh
set -u
cd "$(dirname "$0")/.." || exit 1

if ! command -v dart >/dev/null 2>&1; then
  echo "⚠️  没有 dart，跳过检查（要装：pkg install dart）"
  exit 0
fi

files=$(find lib -name '*.dart')
bad=0

for f in $files; do
  out=$(dart format --output=none "$f" 2>&1)
  case "$out" in
    *"could not be parsed"*)
      echo "❌ 语法错误：$f"
      echo "$out" | sed -n '2,8p'
      bad=1
      ;;
  esac
done

if [ "$bad" = 0 ]; then
  echo "✅ 语法检查通过（$(echo "$files" | wc -l) 个文件）"
fi

# 结构性错：没有 Flutter 依赖时分析器会喷一堆噪音，只挑这几类真正致命的看
hits=$(dart analyze lib 2>&1 | grep -E "duplicate_definition|use_of_void_result|missing_identifier|invalid_assignment" | head -20)
if [ -n "$hits" ]; then
  echo "❌ 结构性错误："
  echo "$hits"
  bad=1
else
  echo "✅ 没有重复定义 / void 误用之类的问题"
fi

# 跨文件引用是否缺 import（本机无 Flutter SDK，编译前唯一能查的一类硬错误）
if command -v python3 >/dev/null 2>&1; then
  python3 tools/check_imports.py || bad=1
fi

if [ "$bad" != 0 ]; then
  echo "先修掉再推"
  exit 1
fi
echo "可以推了（真正的编译还是看 CI）"
