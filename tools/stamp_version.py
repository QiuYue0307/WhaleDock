#!/usr/bin/env python3
"""构建时推进版本号：pubspec.yaml 与 lib/version.dart 由构建生成，不手改。

规则（0.x 阶段）：
  minor = 一个功能批次（由人定，写在 pubspec.yaml 里）
  patch = 构建号（CI 的 GITHUB_RUN_NUMBER；本地跑时退回提交数）
所以版本永远单调前进，且与 Releases 的 build-<run> 对得上。
"""
import re
import sys

def main():
    import os
    import subprocess

    src = open('pubspec.yaml', encoding='utf-8').read()
    m = re.search(r'^version:\s*([0-9]+)\.([0-9]+)\.([0-9]+)(?:\+([0-9]+))?', src, re.M)
    if not m:
        print('FAIL: pubspec.yaml 中未找到 version')
        return 1
    major, minor = m.group(1), m.group(2)
    build = os.environ.get('GITHUB_RUN_NUMBER', '').strip()
    if not build:
        try:
            build = subprocess.run(['git', 'rev-list', '--count', 'HEAD'],
                                   stdout=subprocess.PIPE, text=True).stdout.strip()
        except Exception:
            build = ''
    if not build:
        print('FAIL: 既没有 GITHUB_RUN_NUMBER 也数不出版本提交数')
        return 1
    version = '%s.%s.%s' % (major, minor, build)
    new_line = 'version: %s+%s\n' % (version, build)
    out = re.sub(r'^version:.*$', new_line.rstrip('\n'), src, count=1, flags=re.M)
    if out != src:
        open('pubspec.yaml', 'w', encoding='utf-8').write(out)
    print('版本号：' + version)
    out = f"""/// 应用版本号
///
/// 由 tools/stamp_version.py 在构建时依据 pubspec.yaml 写入，勿手工维护。
const String kAppVersion = '{version}';

/// 构建号：与 Releases 的 build-<编号> 一致，用于检查更新
const int kAppBuild = {build};
"""
    open('lib/version.dart', 'w', encoding='utf-8').write(out)
    print('版本号已写入 lib/version.dart：' + version)
    return 0

if __name__ == '__main__':
    sys.exit(main())
