#!/usr/bin/env python3
"""校验构建产物的 APK 内容是否完整，无需 Android SDK。"""
import sys
import zipfile

REQUIRED = [
    'assets/prefix-aarch64.zip',
    'assets/runtime-0.2.2-rc.5.tar.zst',
    'assets/flutter_assets/assets/scripts/deploy.sh',
    'assets/flutter_assets/assets/scripts/start.sh',
    'assets/flutter_assets/assets/scripts/status.sh',
    'assets/flutter_assets/assets/icons/whale.svg',
    'assets/flutter_assets/assets/whale.png',
    'assets/flutter_assets/assets/fixture_status.json',

    'AndroidManifest.xml',
    'classes.dex',
]


def main(path):
    try:
        z = zipfile.ZipFile(path)
    except Exception as e:
        print('不是合法 APK：%s' % e)
        return 1
    names = set(z.namelist())
    ok = True
    print('== 关键文件 ==')
    for item in REQUIRED:
        hit = item in names
        if not hit:
            ok = False
        print('  %s %s' % ('✓' if hit else '✗', item))
    print()
    print('== 资源 ==')
    res = [n for n in names if n.startswith('res/')]
    pngs = [n for n in res if n.endswith('.png')]
    print('  res 条目 %d 个（其中 PNG %d 个）' % (len(res), len(pngs)))
    print('  说明：AGP 会重命名资源，图标目录名不再是 mipmap-*，无法按名核对')
    if not pngs:
        ok = False
        print('  ✗ 完全没有图片资源，图标很可能没打进去')
    print()
    print('== 体积 ==')
    total = sum(i.file_size for i in z.infolist())
    print('  解压后 %.1f MB，压缩后 %.1f MB' % (total / 1048576, _file_size(path) / 1048576))
    libs = [n for n in names if n.startswith('lib/')]
    print('  native 库 %d 个：%s' % (len(libs), ', '.join(sorted(libs))))
    return 0 if ok else 1


def _file_size(path):
    import os
    return os.path.getsize(path)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else 'build/app/outputs/flutter-apk/app-release.apk'))
