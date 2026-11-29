#!/usr/bin/env python3
"""同一个 State 类里有两个以上 AnimationController，却用了 SingleTickerProviderStateMixin。

这类错误编译期不报，运行到 initState 才断言失败（真机白屏）。
按 class 切块判断，避免把同文件里多个类误判成一个。
"""
import glob
import re
import sys

bad = []
for path in glob.glob('lib/**/*.dart', recursive=True):
    src = open(path, encoding='utf-8').read()
    parts = re.split(r'\nclass\s+', src)
    for blk in parts[1:]:
        if 'SingleTickerProviderStateMixin' not in blk:
            continue
        if blk.count('AnimationController(') >= 2:
            name = blk.split()[0].split('<')[0]
            bad.append(f'{path}: 类 {name} 用了 SingleTickerProviderStateMixin '
                       f'但有多个 AnimationController')
if bad:
    print('\u274c ' + '\n\u274c '.join(bad))
    sys.exit(1)
