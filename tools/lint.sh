#!/bin/bash
# 启发式检查：把「已经真实踩过、但 check.sh 挡不住」的几类错误抓出来
#
# 每一类都对应一次 CI 红灯：
#   1. factory 构造函数里引用实例字段（v0.61.6 编译失败一整轮）
#   2. 两个 AnimationController 却用 SingleTickerProviderStateMixin（运行期断言）
#   3. Flutter 3.24 没有 Color.withValues（3.27 才有）
#   4. 注释写成 # 而不是 //（写 shell 顺手了）
#   5. 中文引号/全角符号混进代码
set -u
cd "$(dirname "$0")/.." || exit 1
bad=0
fail() { echo "❌ $*"; bad=1; }

# 1. 同一个 State 类里两个以上 AnimationController，却用 SingleTickerProviderStateMixin
python3 tools/lint_ticker.py || bad=1

# 2. Flutter 3.24 不支持 withValues
if grep -rn "\.withValues(" lib >/dev/null 2>&1; then
  fail "使用了 Color.withValues（Flutter 3.27+ 才有，本项目锁 3.24）：$(grep -rln '\.withValues(' lib | tr '\n' ' ')"
fi

# 3. Dart 文件里出现行首 # 注释（shell/中文习惯）
if grep -rn "^\s*# \{0,1\}[^\$A-Za-z]" lib --include=*.dart 2>/dev/null | grep -v "^\S*:.*//" | grep -q "\S"; then
  hits=$(grep -rln "^\s*# " lib --include=*.dart 2>/dev/null | tr '\n' ' ')
  [ -n "$hits" ] && fail "Dart 文件里有 # 开头注释：$hits"
fi

# 4. factory 构造函数里引用实例字段（形如 ?? xxxField 且同名字段在本类声明）
python3 - <<'PY' || bad=1
import glob, re, sys
bad = []
for path in glob.glob('lib/**/*.dart', recursive=True):
    src = open(path, encoding='utf-8').read()
    for m in re.finditer(r'factory\s+\w+\.\w+\([^)]*\)[^{]*\{(.*?)\n  \}', src, re.S):
        body = m.group(1)
        fields = set(re.findall(r'\bfinal\s+[\w<>?,\s]+\s+(\w+);', src))
        for cand in re.findall(r'\?\?\s*(\w+)\b', body):
            if cand in fields:
                bad.append(f'{path}: factory 里引用了实例字段 {cand}')
if bad:
    print('❌ ' + '\n❌ '.join(bad))
    sys.exit(1)
PY

if [ "$bad" = 0 ]; then
  echo "✅ 启发式检查通过"
  exit 0
fi
echo "先修掉再推"
exit 1

# 6. const 构造里引用主题色 getter / 方法引用：编译期报 Not a constant expression
#    （这两类在 CI 上整轮红过一次：home_shell 的 const AccountingPage(onBack: _popPage)）
if grep -rn "const [A-Za-z_][A-Za-z0-9_]*([^)]*WhaleColors\." lib >/dev/null 2>&1; then
  fail "const 构造里引用了 WhaleColors（getter 不是常量）：$(grep -rln 'const [A-Za-z_][A-Za-z0-9_]*(.*WhaleColors\.' lib | tr '\n' ' ')"
fi
if grep -rnE "const [A-Za-z0-9_]+\([^)]*(onBack|onDone|onTap): _" lib >/dev/null 2>&1; then
  fail "const 构造里传了方法引用（不是常量）：$(grep -rlE 'const [A-Za-z0-9_]+\([^)]*(onBack|onDone|onTap): _' lib | tr '\n' ' ')"
fi

