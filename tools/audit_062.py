#!/usr/bin/env python3
"""0.62 施工单自检：逐条复核施工单里的可验证断言。

用法：python3 tools/audit_062.py [编号...]
无参数跑全部；给出编号只跑那几条。MISMATCH 非空时退出码 1，禁止推送。
断言只认代码事实，不认口头结论。
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (编号, 说明, 断言列表)。断言：("absent", 正则) / ("present", 正则) / ("files", 路径) / ("nofiles", 路径) / ("cmd", 命令)
CHECKS = [
    (1, "挂件已移出包外", [
        ("nofiles", "lib/widgets/whale_companion.dart"),
        ("nofiles", "lib/widgets/bubble_view.dart"),
        ("nofiles", "lib/pages/whale_settings_page.dart"),
        ("nofiles", "assets/whale_img"),
        ("nofiles", "assets/whale_snd"),
        ("absent", r"whale_img/|whale_snd/|whale_bubbles_default"),
    ]),
    (3, "资源页无页码类文案", [
        ("absent", r"第 ?[0-9N] ?页|每页 ?50|已扫描|正在取第一页|没加载出来", "lib"),
        ("present", r"正在加载|无法加载插件列表"),
    ]),
    (4, "抽屉余额卡（原生宽度）", [
        ("present", r"小鲸鱼账本", "lib/widgets/account_section.dart"),
        ("present", r"登录 DSH", "lib/pages/home_shell.dart"),
    ]),
    (5, "开屏检测与两类弹窗", [
        ("present", r"正在检测运行环境"),
        ("present", r"正在校验资源差异"),
        ("present", r"正在检测"),
    ]),
    (6, "分类面板常驻 + 单一时间线", [
        ("present", r"SizeTransition"),
        ("absent", r"if \(_catSheetOpen\)\s*\n\s*_catPanel"),
    ]),
    (7, "米粒无棕色", [
        ("absent", r"0xFF8A6A3E|0xFFFFFCF2"),
        ("present", r"0xFFA9BEF0"),
    ]),
    (8, "自定义接口入口已删", [
        ("nofiles", "lib/pages/whale_api_page.dart"),
        ("absent", r"自定义接口"),
    ]),
    (9, "日志页详细化", [
        ("present", r"退出码|exitCode"),
    ]),
    (10, "彩蛋传感器页面级订阅", [
        ("present", r"whaledock/sensors"),
    ]),
    (11, "环境变量改名干净", [
        ("absent", r"OHWHALE_"),
    ]),
    (12, "版本号自动化", [
        ("present", r"kAppVersion"),
        # 版本号由 pubspec 决定，这里只断言版本行格式合法（具体号随发布推进）
        ("cmd", "grep -qE '^version: [0-9]+\\.[0-9]+\\.[0-9]+' pubspec.yaml"),
    ]),
    (14, "关于页反馈邮箱", [
        ("present", r"3435716973@qq\.com"),
    ]),
    (15, "账本流水明细入口", [
        ("present", r"platform\.deepseek\.com/usage"),
    ]),
    (16, "空态与错误态统一", [
        ("present", r"未找到"),
        ("present", r"重试"),
    ]),
    (17, "记住分类与排序", [
        ("present", r"marketCategory|market_category"),
    ]),
    (19, "去掉日志服务白名单", [
        ("absent", r"kLogServiceOrder ="),
    ]),
    (20, "设置页分组", [
        ("present", r"登录 DSH", "lib/pages/settings_page.dart"),
        ("present", r"AI 与模型", "lib/pages/settings_page.dart"),
        ("present", r"数据", "lib/pages/settings_page.dart"),
    ]),
    (21, "终端对齐 Termux", [
        ("present", r"字号", "lib/pages/pty_terminal_page.dart"),
        ("present", r"粘贴", "lib/pages/pty_terminal_page.dart"),
        ("absent", r"FloatingActionButton", "lib/pages/pty_terminal_page.dart"),
        ("absent", r"AppBar\(", "lib/pages/pty_terminal_page.dart"),
        ("present", r"粘滞|_toggleMod", "lib/pages/pty_terminal_page.dart"),
        ("present", r"class TerminalSessions", "lib/container/terminal_sessions.dart"),
    ]),
    (23, "服务卡片装了才显示", [
        ("present", r"manifests", "lib/pages/resources_page.dart"),
        ("present", r"_installManifest", "lib/pages/resources_page.dart"),
    ]),
    (24, "前缀含 python3", [
        ("cmd", "grep -q 'python3' tools/build_prefix.py"),
    ]),
    (25, "模型渠道管理", [
        ("present", r"fetchProviderModels", "lib/model/provider_balance.dart"),
        ("present", r"添加渠道", "lib/pages/models_page.dart"),
    ]),
    (26, "模型页交互", [
        ("present", r"默认模型", "lib/pages/models_page.dart"),
        ("present", r"移除渠道", "lib/pages/models_page.dart"),
        ("present", r"Future<void> _removeAccount", "lib/pages/models_page.dart"),
        ("present", r"Future<void> _addChannel", "lib/pages/models_page.dart"),
    ]),
    (27, "原生对话页（DSH 协议直连）", [
        ("present", r"session/prompt", "lib/chat/chat_controller.dart"),
        ("present", r"assistant-stream", "lib/chat/chat_controller.dart"),
        ("present", r"remote\.mux", "lib/chat/dsh_connection.dart"),
        ("present", r"ChatPage", "lib/pages/chat_page.dart"),
    ]),
    (28, "本地引擎走常驻服务", [
        ("present", r"_startViaDaemon", "lib/container/engine_service.dart"),
        ("present", r"EngineDaemon.enabled", "lib/container/engine_service.dart"),
        ("files", "assets/services/llama.json"),
    ]),
]


def run(expr):
    return subprocess.run(
        ["bash", "-c", expr], cwd=ROOT,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


def check_one(num, desc, asserts):
    problems = []
    for item in asserts:
        kind, val = item[0], item[1]
        scope = item[2] if len(item) > 2 else "lib assets tools README.md"
        if kind == "cmd":
            r = run(val)
            if r.returncode != 0:
                problems.append("命令失败: " + val)
        elif kind in ("absent", "present"):
            r = run("grep -rIn --exclude-dir=.git --exclude-dir=build --exclude-dir=.dart_tool "
                    "--exclude=audit_062.py -E " + shell_quote(val) +
                    " " + scope + " 2>/dev/null | head -40")
            hit = bool(r.stdout.strip())
            if kind == "absent" and hit:
                problems.append("残留: " + r.stdout.strip().splitlines()[0][:120])
            if kind == "present" and not hit:
                problems.append("未找到: " + val)
        elif kind == "files":
            if not os.path.exists(os.path.join(ROOT, val)):
                problems.append("缺文件: " + val)
        elif kind == "nofiles":
            if os.path.exists(os.path.join(ROOT, val)):
                problems.append("该删未删: " + val)
    return problems


def shell_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def main():
    wanted = set(int(a) for a in sys.argv[1:] if a.isdigit())
    total = bad = 0
    for num, desc, asserts in CHECKS:
        if wanted and num not in wanted:
            continue
        total += 1
        problems = check_one(num, desc, asserts)
        if problems:
            bad += 1
            print("[MISMATCH] %2d %s" % (num, desc))
            for p in problems:
                print("           - " + p)
        else:
            print("[PASS]     %2d %s" % (num, desc))
    print("\n%d 条检查，%d 通过，%d 未通过" % (total, total - bad, bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
