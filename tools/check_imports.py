#!/usr/bin/env python3
"""检查 lib/ 内跨文件引用是否缺少 import。

本机没有 Flutter SDK，无法编译；此项检查覆盖一类实际发生过两次的编译失败：
引用了其它文件里的类，却忘记 import（在 CI 上表现为 undefined_identifier）。
"""
import collections
import glob
import os
import re
import sys


def collect_definitions():
    defined = collections.defaultdict(set)
    for path in glob.glob('lib/**/*.dart', recursive=True):
        src = open(path, encoding='utf-8').read()
        for m in re.finditer(
                r'^\s*(?:abstract\s+|final\s+|sealed\s+|base\s+)?class\s+([A-Za-z_]\w*)',
                src, re.M):
            defined[m.group(1)].add(os.path.normpath(path))
    return defined


def resolve(importer, uri):
    if uri.startswith('package:whaledock/'):
        return os.path.normpath('lib/' + uri[len('package:whaledock/'):])
    if uri.startswith('.'):
        return os.path.normpath(os.path.join(os.path.dirname(importer), uri))
    if uri.endswith('.dart'):
        return os.path.normpath(os.path.join(os.path.dirname(importer), uri))
    return None


def strip_comments(src):
    """去掉注释，避免注释里出现的名字被误判为引用。"""
    out = []
    i = 0
    n = len(src)
    while i < n:
        if src.startswith('//', i):
            j = src.find('\n', i)
            i = n if j < 0 else j
            continue
        if src.startswith('/*', i):
            j = src.find('*/', i + 2)
            i = n if j < 0 else j + 2
            continue
        out.append(src[i])
        i += 1
    return ''.join(out)


# 需要显式 import dart:async 的符号（Flutter 的 material 并不导出它们）
# 符号 → 必须显式导入的库
REQUIRED_IMPORTS = {
    'Timer': 'dart:async',
    'Completer': 'dart:async',
    'StreamController': 'dart:async',
    'StreamSubscription': 'dart:async',
    'HttpClient': 'dart:io',
    'HttpClientRequest': 'dart:io',
    'Process': 'dart:io',
    'File': 'dart:io',
    'Directory': 'dart:io',
    'Platform': 'dart:io',
}


def check_sdk_imports(path, src):
    body = strip_comments(src)
    for sym, lib in REQUIRED_IMPORTS.items():
        if f"import '{lib}';" in src:
            continue
        if re.search(r'(?<![\w.])' + re.escape(sym) + r'(?![\w])', body):
            return f'{path}: 使用 {sym} 但未 import {lib}'
    return None


# 本项目自有类名的命名后缀。用于发现「类被删掉但仍在别处使用」的情况，
# 这类错误在 CI 上表现为 undefined_identifier。
PROJECT_SUFFIXES = ('Page', 'Dialog', 'Painter', 'Service', 'Runner', 'Rootfs',
                    'Quips', 'Summary', 'Pricing', 'Window', 'Env')

# Flutter SDK 自带、且恰好以同样后缀结尾的类型，不属于项目自有类
SDK_ALLOW = {'Dialog', 'SimpleDialog', 'CustomPainter', 'TextPainter', 'Page', 'Window'}

# 项目级常量：需要在使用的文件里显式 import 定义它的文件
PROJECT_CONSTS = ('kAppVersion',)


def check_missing_definitions(path, src, defined, wide):
    """wide 为「在多个文件中出现」的名字集合，多为 Flutter SDK 类型，直接跳过。"""
    body = strip_comments(src)
    problems = []
    for m in re.finditer(r'\b([A-Z][A-Za-z0-9_]*)\b', body):
        name = m.group(1)
        if name in defined or name in wide or name in SDK_ALLOW:
            continue
        if not name.endswith(PROJECT_SUFFIXES):
            continue
        problems.append(f'{path}: 使用 {name}，但 lib/ 内没有任何文件定义它')
    return problems


def strip_strings(src):
    """去掉字符串字面量内容，避免把 map 键（如 `'_request'`）当成私有成员。

    协议里的键名本来就可能带下划线；检查器的目标是「用了没声明的私有成员」，
    字符串里的内容不属于标识符，先抹掉再扫。
    """
    src = re.sub(r"'([^'\\]|\\.)*'", "''", src)
    src = re.sub(r'"([^"\\]|\\.)*"', '""', src)
    return src


def check_private_members(path, src):
    """检查私有成员是否在同文件内有声明。

    本轮出现过的错误：在 _confirmBuild 里使用 _askedBuild，但字段忘记声明，
    本地检查通过、CI 编译才报 undefined_identifier。
    """
    body = strip_comments(src)
    lines = body.split('\n')
    scan = strip_strings(body)
    used = {m.group(1) for m in re.finditer(r'(?<![\w.])(_[a-z]\w*)\b', scan)}
    problems = []
    for name in sorted(used):
        declared = False
        for line in lines:
            idx = line.find(name)
            if idx < 0:
                continue
            head = line[:idx]
            tail = line[idx + len(name):]
            # 声明形态：前面有类型/修饰符，后面紧跟 = ; , ) 或 (
            hs = head.strip()
            if hs == '':
                continue
            # 命名参数与 map 键不是声明：`foo: _bar,` 曾被误判成「已声明」，
            # 于是引用了不存在的私有方法也能通过检查（真机上表现为编译失败）
            if hs.endswith(':'):
                continue
            # 控制流语句不是声明
            if re.search(r'(?:^|[^\w])(?:if|while|return|await|else|and|or|not|switch|case)\s*$', hs):
                continue
            if re.search(r'\bget\s*$', hs):
                declared = True
                break
            if hs.endswith('(') or hs.endswith('.') or hs.endswith('?.') \
                    or hs.endswith('{') or hs.endswith(';') or hs in ('}', '};'):
                continue
            if re.match(r'\s*(?:=|;|,|\)|\()', tail):
                declared = True
                break
        if not declared:
            problems.append(f'{path}: 使用私有成员 {name} 但本文件未见声明')
    return problems


def main():
    defined = collect_definitions()
    # 统计每个名字出现在多少个文件里：项目自有类通常只在少数文件出现，
    # Flutter SDK 的类型会遍布多处
    spread = collections.Counter()
    for path in glob.glob('lib/**/*.dart', recursive=True):
        body = strip_comments(open(path, encoding='utf-8').read())
        for name in set(re.findall(r'\b([A-Z][A-Za-z0-9_]*)\b', body)):
            spread[name] += 1
    wide = {n for n, c in spread.items() if c > 3}
    problems = []
    for path in glob.glob('lib/**/*.dart', recursive=True):
        norm = os.path.normpath(path)
        src = open(path, encoding='utf-8').read()
        imports = set()
        for m in re.finditer(r"^\s*import\s+'([^']+)'", src, re.M):
            r = resolve(norm, m.group(1))
            if r:
                imports.add(r)
        body = re.sub(r'^\s*class\s+\w+', '', strip_comments(src), flags=re.M)
        for name, where in defined.items():
            if len(name) < 3:
                continue
            if where <= {norm}:
                continue
            if not re.search(r'\b' + re.escape(name) + r'\b', body):
                continue
            if imports & where:
                continue
            problems.append(f'{norm}: 使用 {name}（定义于 {sorted(where)[0]}）缺少 import')
        sdk = check_sdk_imports(norm, src)
        if sdk:
            problems.append(sdk)
        problems.extend(check_missing_definitions(norm, src, defined, wide))
        problems.extend(check_private_members(norm, src))
        body = strip_comments(src)
        for c in PROJECT_CONSTS:
            if norm.endswith('version.dart'):
                continue
            if re.search(r'\b' + c + r'\b', body) and "version.dart" not in src:
                problems.append(f'{norm}: 使用 {c} 但未 import ../version.dart')
    if problems:
        print('❌ 疑似缺少 import：')
        for p in problems:
            print('  ' + p)
        return 1
    print('✅ 跨文件引用均有对应 import')
    return 0


if __name__ == '__main__':
    sys.exit(main())
