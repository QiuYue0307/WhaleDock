#!/usr/bin/env python3
"""把 DSH 插件目录（一个 18MB 的全量 plugins.json）切成「按分类 x 按排序」的 50 条分页。

为什么要切：上游只有一份全量静态 JSON（awesome-dsh-plugin.com/plugins.json，
jsDelivr 上的 dsh-plugin-catalog 是同一份的镜像），没有分页接口。整份下完再解码
在手机上首开要好几秒，而且一次全在内存里，翻页没有任何"加载"的实感。

产物（推到公开仓 WhaleDock-market 的 main 分支，App 端按需取单页）：

    index.json                版本、分页大小、分类表、每个集合的页数
    d/<set>/p0000.json        某一集合的第 1 页（50 条紧凑条目）

    <set> = all__stars | all__down | <category>__stars | <category>__down

条目字段做了压缩（n/o/c/u/p/i/v/d/e/s/w），App 端 CatalogPlugin 直接读这些短键；
长描述截到 400 字符，够详情页显示。

用法：
    python3 tools/market_slice.py --src /tmp/plugins.json --out build/market
    python3 tools/market_slice.py --fetch --out build/market
"""

import argparse
import json
import os
import re
import sys
import time
import urllib.request

SRC = 'https://cdn.jsdelivr.net/npm/dsh-plugin-catalog@latest/plugins.json'
PAGE = 50
DESC_MAX = 300


def slug(s):
    s = re.sub(r'[^0-9a-zA-Z]+', '-', (s or '').strip().lower()).strip('-')
    return s or 'other'


def fetch(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'whaledock-market/1'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def compact(p):
    desc = p.get('description')
    zh, en = '', ''
    if isinstance(desc, dict):
        zh = desc.get('zh') or ''
        en = desc.get('en') or ''
    elif desc is not None:
        en = str(desc)
    # 只留一条描述（中文优先，没有中文就用英文），省一半体积
    desc_text = ' '.join((zh or en).split())[:DESC_MAX]
    return {
        'n': p.get('name') or '',
        'o': p.get('owner') or '',
        'c': p.get('category') or '',
        'u': p.get('url') or '',
        'p': p.get('page') or '',
        'i': p.get('install') or p.get('npm') or p.get('name') or '',
        'v': p.get('version') or '',
        'd': desc_text,
        's': int(p.get('stars') or 0),
        'w': int(p.get('downloads') or 0),
    }


def write_set(out, set_id, entries):
    d = os.path.join(out, 'd', set_id)
    os.makedirs(d, exist_ok=True)
    pages = 0
    for i in range(0, len(entries), PAGE):
        chunk = entries[i:i + PAGE]
        name = 'p%04d.json' % pages
        with open(os.path.join(d, name), 'w', encoding='utf-8') as f:
            json.dump(chunk, f, ensure_ascii=False, separators=(',', ':'))
        pages += 1
    if pages == 0:
        with open(os.path.join(d, 'p0000.json'), 'w', encoding='utf-8') as f:
            f.write('[]')
        pages = 1
    return pages


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', help='本地 plugins.json 路径')
    ap.add_argument('--fetch', action='store_true', help='从网络拉最新目录')
    ap.add_argument('--out', default='build/market')
    ap.add_argument('--version', default='')
    a = ap.parse_args()

    if a.fetch or not a.src:
        print('拉取 %s' % SRC, file=sys.stderr)
        raw = fetch(SRC)
    else:
        raw = open(a.src, 'rb').read()
    version = a.version or time.strftime('%Y%m%d%H%M')
    doc = json.loads(raw)

    plugins = doc.get('plugins') if isinstance(doc, dict) else None
    if not isinstance(plugins, list):
        print('目录结构不对：没有 plugins 数组', file=sys.stderr)
        return 2

    cats_meta = {}
    raw_cats = doc.get('categories') if isinstance(doc, dict) else None
    if isinstance(raw_cats, dict):
        for k, v in raw_cats.items():
            if isinstance(v, dict):
                cats_meta[str(k)] = {
                    'zh': v.get('zh') or str(k),
                    'en': v.get('en') or str(k),
                }

    entries = []
    for p in plugins:
        if not isinstance(p, dict) or not p.get('name'):
            continue
        entries.append(compact(p))
    print('条目 %d' % len(entries), file=sys.stderr)

    seen = {}
    for e in entries:
        key = (e['c'] or '').strip()
        if not key:
            continue
        seen[key] = seen.get(key, 0) + 1
    for key in seen:
        if key not in cats_meta:
            cats_meta[key] = {'zh': key, 'en': key}

    sets = {}

    def emit(set_id, list_entries):
        n = write_set(a.out, set_id, list_entries)
        sets[set_id] = {'total': len(list_entries), 'pages': n}

    by_stars = sorted(entries, key=lambda e: (-e['s'], -e['w'], e['n'].lower()))
    by_down = sorted(entries, key=lambda e: (-e['w'], -e['s'], e['n'].lower()))
    emit('all__stars', by_stars)
    emit('all__down', by_down)

    groups = {}
    for e in entries:
        key = (e['c'] or '').strip()
        if key:
            groups.setdefault(key, []).append(e)
    for key, lst in groups.items():
        sid = slug(key)
        emit(sid + '__stars',
             sorted(lst, key=lambda e: (-e['s'], -e['w'], e['n'].lower())))
        emit(sid + '__down',
             sorted(lst, key=lambda e: (-e['w'], -e['s'], e['n'].lower())))

    index = {
        'version': version,
        'generated': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
        'pageSize': PAGE,
        'total': len(entries),
        'categories': [
            {'key': k, 'zh': v['zh'], 'en': v['en'],
             'slug': slug(k), 'count': seen.get(k, 0)}
            for k, v in sorted(cats_meta.items(),
                               key=lambda kv: -seen.get(kv[0], 0))
        ],
        'sets': sets,
    }
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, 'index.json'), 'w', encoding='utf-8') as f:
        json.dump(index, f, ensure_ascii=False, separators=(',', ':'))

    # 搜索索引：只留检索要用的字段，一次性下完就能本地过滤。
    # 以前 App 端是「一页 50 条边滚边扫，最多 80 页」，本质是拿网络请求模拟搜索；
    # 大厂都是索引驱动的（服务端索引 → 前端只发查询），我们没有后端，
    # 那就把索引做小、一次拿到本地（见文件头注释的说明）。
    # 数组而非字典：同名不同作者（owner）的插件很多，字典会互相覆盖、永久少条目
    search = []
    for e in entries:
        name = e.get('n', '')
        if not name:
            continue
        # 顺序：名字 / 作者 / 分类 / star / 下载 / 安装目标 / 主页 / 描述（截短）
        search.append([
            name,
            e.get('o', ''),
            e.get('c', ''),
            e.get('s', 0),
            e.get('w', 0),
            e.get('i', name),
            e.get('p', ''),
            (e.get('d') or '')[:50],
        ])
    with open(os.path.join(a.out, 'search.json'), 'w', encoding='utf-8') as f:
        json.dump(search, f, ensure_ascii=False, separators=(',', ':'))

    total_bytes = 0
    for root, _, files in os.walk(a.out):
        for fn in files:
            total_bytes += os.path.getsize(os.path.join(root, fn))
    print('集合 %d 个，文件总大小 %.1f MB，输出 %s'
          % (len(sets), total_bytes / 1e6, a.out), file=sys.stderr)
    return 0


if __name__ == '__main__':
    sys.exit(main())
