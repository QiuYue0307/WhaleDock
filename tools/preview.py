#!/usr/bin/env python3
"""把我画的东西先渲染成 PNG 自己看，再决定要不要写进应用。

工作方式：
  1. 用 SVG 描述图形（图标 / 开屏 / 卡片布局），坐标与 Flutter 里的逻辑一致
  2. 这里负责：把若干帧横向拼成一张对比图，并把关键坐标打印出来做数值自检
  3. 我看图 + 看数字，确认「像不像、有没有重叠」，才去改 Dart

用法：
  python3 tools/preview.py 图标        # 生成坞图标的 5 帧
  python3 tools/preview.py 开屏        # 生成开屏 6 帧
  python3 tools/preview.py 卡片        # 生成卡片布局数值图
输出：/sdcard/AAA/DSH/preview/*.png
"""
import os
import subprocess
import sys
from pathlib import Path

OUT = Path('/sdcard/AAA/DSH/preview')
OUT.mkdir(parents=True, exist_ok=True)

BLUE = '#4D6BFE'
DEEP = '#2F49D1'
GREY = '#4B5563'
BG = '#F5F8FF'


def svg_dock(t: float, size: int = 96) -> str:
    """坞图标：与 lib/widgets/dock_icon.dart 的 DockWavePainter 完全同一套坐标。

    三条浪一起下沉；最下那条淡出；坞从下方升起；坞区域把浪挖掉（mask 实现镂空）。
    """
    u = 1.0
    fill = '#4D6BFE' if t > 0.01 else '#4B5563'
    sink = 2.6 * t
    ys = [15.0, 18.4, 21.8]
    dock_top = 5.6 + (1 - t) * 9.0

    def wave(y):
        d = f'M3 {y:.2f}'
        x = 3.0
        up = True
        while x < 21:
            nx = min(x + 2.2, 21.0)
            d += (f' Q{(x + nx) / 2:.2f} {y + (-1 if up else 1):.2f} '
                  f'{nx:.2f} {y:.2f}')
            x = nx
            up = not up
        return d

    waves = []
    for i, y in enumerate(ys):
        bottom = i == len(ys) - 1
        alpha = (1 - t) if bottom else 1.0
        if alpha <= 0.02:
            continue
        waves.append(
            f'<path d="{wave(y + sink)}" stroke="{fill}" fill="none" '
            f'stroke-width="1.5" stroke-linecap="round" '
            f'stroke-opacity="{alpha:.2f}"/>')

    piles = ''.join(
        f'<rect x="{x}" y="{dock_top:.2f}" width="1.15" height="9.6" rx="0.57"/>'
        for x in (7.4, 11.42, 15.45))
    dock = f'''
      <g fill="{fill}" opacity="{1 if t > 0.01 else 0}">
        <rect x="6.6" y="{dock_top:.2f}" width="10.8" height="1.1" rx="0.55"/>
        {piles}
        <rect x="4.6" y="{dock_top + 7.5:.2f}" width="14.8" height="1.3" rx="0.65"/>
      </g>
      <g stroke="{fill}" stroke-width="0.95" stroke-linecap="round"
         opacity="{1 if t > 0.01 else 0}">
        <path d="M5.4 {dock_top + 8.8:.2f} L7.9 {dock_top + 12.8:.2f}"/>
        <path d="M18.6 {dock_top + 8.8:.2f} L16.1 {dock_top + 12.8:.2f}"/>
      </g>'''

    punch = ''
    if t > 0.01:
        punch = (f'<rect x="4" y="{dock_top:.2f}" width="16" '
                 f'height="{18.4 - 5.6:.2f}" fill="black"/>')

    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}"
      viewBox="0 0 24 24">
      <defs><mask id="m{int(t*100)}">
        <rect width="24" height="24" fill="white"/>{punch}
      </mask></defs>
      <rect width="24" height="24" fill="#F5F8FF"/>
      <g mask="url(#m{int(t*100)})">{''.join(waves)}</g>
      {dock}
    </svg>'''


def svg_card() -> str:
    """首页卡片：按真实数值画一遍，用来检查进度条与鲸鲸会不会撞。"""
    W, H = 360, 204
    padL, padR = 16, 12
    whale = 92
    reserve = 100
    # 进度条：从 padL 到 (W - padR - reserve)
    bar_x0 = padL
    bar_x1 = W - padR - reserve
    ok = bar_x1 <= W - padR - whale + 8  # 必须在鲸鲸左边界之前
    bar_color = '#22A06B' if ok else '#D9534F'
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"
      viewBox="0 0 {W} {H}">
      <defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
        <stop offset="0" stop-color="#7E96FF"/><stop offset="0.52" stop-color="#5A76FE"/>
        <stop offset="1" stop-color="#3F5AE8"/></linearGradient></defs>
      <rect width="{W}" height="{H}" rx="18" fill="url(#g)"/>
      <circle cx="{W - padR - whale + 40}" cy="{H - 44}" r="46" fill="white" opacity="0.9"/>
      <text x="{W - padR - whale + 40}" y="{H - 38}" font-size="9" fill="#3F5AE8"
            text-anchor="middle">app icon</text>
      <text x="{padL}" y="30" font-size="17" fill="white" font-weight="bold">DSH</text>
      <text x="{W - padR - 88}" y="30" font-size="12" fill="#C7D2FE">3081</text>
      <rect x="{padL}" y="52" width="76" height="22" rx="11" fill="white" opacity="0.18"/>
      <text x="{padL + 12}" y="67" font-size="13" fill="white">运行中</text>
      <rect x="{bar_x0}" y="132" width="{bar_x1 - bar_x0}" height="3" rx="1.5"
            fill="{bar_color}" opacity="0.9"/>
      <text x="{bar_x0}" y="152" font-size="10.5" fill="white" opacity="0.75">正在启动</text>
      <rect x="{padL}" y="164" width="104" height="30" rx="8" fill="white"/>
      <text x="{padL + 34}" y="184" font-size="13" fill="#3F5AE8">停止</text>
      <rect x="{padL + 112}" y="164" width="96" height="30" rx="8" fill="none"
            stroke="white" stroke-opacity="0.54"/>
      <text x="{padL + 132}" y="184" font-size="13" fill="white">去工作台</text>
      <text x="{padL}" y="{H - 6}" font-size="8" fill="#E0E7FF">
        进度条右端 {bar_x1} / 鲸鲸左边界 {W - padR - whale} / 判定 {'OK' if ok else '重叠'}</text>
    </svg>'''


def svg_splash(t: float) -> str:
    W = H = 120
    sea = H * 0.62
    sink = min(t / 0.45, 1.0)
    whale_a = max(0.0, 1 - t / 0.50)
    rise = max(0.0, min(1.0, (t - 0.5) / 0.4))
    dy = (1 - rise) * H * 0.22
    deck = sea - 2 + dy
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"
      viewBox="0 0 {W} {H}">
      <rect width="{W}" height="{H}" fill="#F7FAFF"/>
      <circle cx="{W/2}" cy="{H*0.26 + sink*H*0.42}" r="{W*0.13}"
              fill="{BLUE}" opacity="{whale_a:.2f}"/>
      <rect x="0" y="{sea}" width="{W}" height="{H-sea}" fill="#BBD2FF"/>
      <g stroke="{DEEP}" stroke-width="2.6" stroke-linecap="round" fill="none"
         opacity="{min(1, rise*3):.2f}">
        <path d="M{W*0.18} {deck:.1f} H{W*0.82}"/>
        <path d="M{W*0.3} {deck - H*0.16:.1f} V{deck + H*0.10:.1f}"/>
        <path d="M{W*0.5} {deck - H*0.16:.1f} V{deck + H*0.10:.1f}"/>
        <path d="M{W*0.7} {deck - H*0.16:.1f} V{deck + H*0.10:.1f}"/>
      </g>
      <text x="4" y="{H - 4}" font-size="8" fill="#666">t={t}</text>
    </svg>'''


def render(kind: str):
    frames = []
    if kind == '图标':
        ts = [0.0, 0.25, 0.5, 0.75, 1.0]
        for t in ts:
            p = OUT / f'dock-{t}.svg'
            p.write_text(svg_dock(t))
            subprocess.run(['rsvg-convert', '-w', '300', '-h', '300',
                            str(p), '-o', str(p.with_suffix('.png'))], check=True)
            frames.append(str(p.with_suffix('.png')))
    elif kind == '开屏':
        ts = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]
        print('开屏数值自检（鲸鲸圆心 y / 水面 y / 坞是否出现）：')
        for t in ts:
            sea = 120 * 0.62
            sink = min(t / 0.45, 1.0)
            cy = 120 * 0.26 + sink * 120 * 0.42
            rise = max(0.0, min(1.0, (t - 0.5) / 0.4))
            print(f'  t={t}: 圆心y={cy:.1f} 水面y={sea:.1f} '
                  f'{"已沉入" if cy > sea else "在水上"} 坞={"出现" if rise > 0 else "未现"}')
        for t in ts:
            p = OUT / f'splash-{t}.svg'
            p.write_text(svg_splash(t))
            subprocess.run(['rsvg-convert', '-w', '192', '-h', '192',
                            str(p), '-o', str(p.with_suffix('.png'))], check=True)
            frames.append(str(p.with_suffix('.png')))
    elif kind == '卡片':
        p = OUT / 'card.svg'
        p.write_text(svg_card())
        subprocess.run(['rsvg-convert', '-w', '536', '-h', '304',
                        str(p), '-o', str(p.with_suffix('.png'))], check=True)
        frames.append(str(p.with_suffix('.png')))
        # 数值自检
        W, padR, whale_w, reserve = 360, 12, 92, 100
        bar_end = W - padR - reserve
        whale_left = W - padR - whale_w
        print(f'卡片数值：进度条右端 = {bar_end} | 鲸鲸左边界 = {whale_left}'
              f' | 预留 = {reserve}')
        print('结论：', 'OK，不重叠' if bar_end <= whale_left - 4 else '会重叠')
    else:
        print('未知类型：', kind)
        return

    dest = OUT / f'{kind}-拼图.png'
    # 两行竖排，单格更大，视觉模型更容易看清
    if len(frames) > 3:
        rows = [frames[:3], frames[3:]]
        parts = []
        for i, row in enumerate(rows):
            rp = OUT / f'_row{i}.png'
            subprocess.run(['magick'] + row + ['+append', str(rp)], check=True)
            parts.append(str(rp))
        subprocess.run(['magick'] + parts + ['-append', str(dest)], check=True)
    else:
        subprocess.run(['magick'] + frames + ['+append', str(dest)], check=True)
    print('拼图：', dest)


if __name__ == '__main__':
    render(sys.argv[1] if len(sys.argv) > 1 else '图标')
