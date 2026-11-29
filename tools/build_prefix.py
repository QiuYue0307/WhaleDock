#!/usr/bin/env python3
"""组装 Termux 前缀：bootstrap + node 及其依赖 + zstd

为什么在构建期组装而不是首启下载：
node 依赖 libicu、libssl、libcrypto、libc-ares、libsqlite、libffi、zlib 这些共享库，
在设备上现拼既慢又容易漏。构建期一次拼好、打成一个 zip 随包发，首启只做解压。

产物：
  <out>/prefix-aarch64.zip   解到应用目录即为 $PREFIX
  <out>/prefix-symlinks.txt  软链清单（zip 不能可靠保存软链）
  <out>/prefix-modes.txt     执行权限清单（zip 不带 unix 权限位）
"""
import io
import os
import shutil
import subprocess
import sys
import tarfile
import urllib.request
import zipfile
from pathlib import Path

BOOTSTRAP_URL = (
    "https://github.com/termux/termux-packages/releases/download/"
    "bootstrap-2026.11.15-r1%2Bapt.android-7/bootstrap-aarch64.zip"
)
# 镜像不止一个：CI 上见过 USTC 直接 403（IP 限流），单一源会让整次构建白跑
REPOS = [
    "https://mirrors.ustc.edu.cn/termux/apt/termux-main",
    "https://mirrors.tuna.tsinghua.edu.cn/termux/apt/termux-main",
    "https://mirrors.bfsu.edu.cn/termux/apt/termux-main",
    "https://mirrors.aliyun.com/termux/apt/termux-main",
]
REPO = REPOS[0]
# python3 必须随包：附加内容脚本（qqbot/catalog/plugins）与 Open WebUI 一类前端都用它，
# 前缀里没有 python3 时那些脚本只能走兜底分支
ROOT_PKGS = ["nodejs", "zstd", "libandroid-support", "libiconv", "python"]

# 这些路径必须可执行，其余按 0644
EXEC_PREFIXES = ("bin/", "libexec/", "lib/apt/", "lib/dpkg/")
EXEC_SUFFIXES = (".so", ".so.0", ".so.1", ".so.2", ".so.3")


def fetch(url, dest):
    """用 curl 下并重试：手机与 runners 上偶发的短连接抖动会让 urllib 直接抛错"""
    print("  下载", url.split("/")[-1], flush=True)
    last = ""
    for i in range(4):
        r = subprocess.run(
            ["curl", "-fsSL", "--retry", "2", "--connect-timeout", "20",
             "-o", str(dest), url],
            capture_output=True, text=True)
        if r.returncode == 0 and os.path.exists(dest) and os.path.getsize(dest) > 0:
            return
        last = r.stderr.strip()[-200:]
        print("    重试", i + 1, last, flush=True)
    raise RuntimeError("下载失败：%s（%s）" % (url, last))


def load_index(work):
    raw = work / "Packages"
    if not raw.exists():
        last = None
        for repo in REPOS:
            try:
                fetch(repo + "/dists/stable/main/binary-aarch64/Packages", raw)
                # 记住能用的那个镜像：包也要从同一台拉，混用会对不上
                global REPO
                REPO = repo
                break
            except Exception as e:  # noqa: BLE001 - 换源继续试
                last = e
                print("  索引镜像不可用，换下一个：", repo, flush=True)
        else:
            raise RuntimeError("所有 Termux 镜像都不可用：%s" % last)
    txt = raw.read_bytes()
    entries = {}
    cur = {}
    for line in txt.decode("utf-8", "replace").splitlines():
        if not line.strip():
            if cur.get("Package"):
                entries[cur["Package"]] = cur
            cur = {}
            continue
        if line[0] in " :" or ":" not in line:
            continue
        k, v = line.split(":", 1)
        cur[k] = v.strip()
    if cur.get("Package"):
        entries[cur["Package"]] = cur
    return entries


def resolve(entries, roots):
    """把依赖闭包展开：node 需要的那批库都得一起装"""
    seen, queue = set(), list(roots)
    while queue:
        name = queue.pop()
        if name in seen:
            continue
        e = entries.get(name)
        if e is None:
            print("  警告：索引里没有", name, flush=True)
            continue
        seen.add(name)
        for dep in (e.get("Depends") or "").split(","):
            dep = dep.strip().split("|")[0].split("(")[0].strip()
            if not dep or dep.startswith("${"):
                continue
            if dep not in seen:
                queue.append(dep)
    return sorted(seen)


def extract_deb(deb, prefix):
    """解 deb 到 prefix

    注意：Termux 的 data.tar 里写的是绝对路径
    `data/data/com.termux/files/usr/...`，直接解会跑到 prefix/data/... 下，
    所以按 6 层剥掉（data/data/com.termux/files/usr）
    """
    tmp = deb.parent / (deb.name + ".x")
    tmp.mkdir(exist_ok=True)
    subprocess.run(["ar", "x", str(deb)], cwd=tmp, check=True)
    data = None
    for member in ("data.tar.xz", "data.tar.gz", "data.tar.zst", "data.tar"):
        if (tmp / member).exists():
            data = tmp / member
            break
    if data is None:
        shutil.rmtree(tmp, ignore_errors=True)
        raise RuntimeError("deb 里没有 data.tar：%s" % deb)
    if data.name.endswith(".xz"):
        plain = tmp / "data.tar"
        with open(plain, "wb") as f:
            subprocess.run(["xz", "-dc", str(data)], stdout=f, check=True)
        data = plain
    elif data.name.endswith(".zst"):
        plain = tmp / "data.tar"
        with open(plain, "wb") as f:
            subprocess.run(["zstd", "-dc", str(data)], stdout=f, check=True)
        data = plain
    elif data.name.endswith(".gz"):
        plain = tmp / "data.tar"
        with open(plain, "wb") as f:
            subprocess.run(["gzip", "-dc", str(data)], stdout=f, check=True)
        data = plain
    subprocess.run(
        ["tar", "xf", str(data), "-C", str(prefix), "--strip-components=6"],
        check=True)
    shutil.rmtree(tmp, ignore_errors=True)


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "build/prefix").resolve()
    work = out / ".work"
    prefix = out / "root"
    for d in (work, prefix):
        d.mkdir(parents=True, exist_ok=True)

    print("[1/5] 取 bootstrap")
    boot = work / "bootstrap.zip"
    if not boot.exists():
        fetch(BOOTSTRAP_URL, boot)
    with zipfile.ZipFile(boot) as z:
        z.extractall(prefix)
    # bootstrap 自带软链清单，文本格式「目标 链接」
    links = []
    sl = prefix / "SYMLINKS.txt"
    if sl.exists():
        for line in sl.read_text("utf-8", "replace").splitlines():
            if "←" in line:
                target, link = line.split("←", 1)
            elif " " in line:
                target, link = line.split(" ", 1)
            else:
                continue
            links.append((target.strip(), link.strip()))
        sl.unlink()
    print("      bootstrap 软链", len(links), "条")

    print("[2/5] 解析依赖")
    entries = load_index(work)
    names = resolve(entries, ROOT_PKGS)
    print("      需要", len(names), "个包：", " ".join(names[:8]), "..." if len(names) > 8 else "")

    print("[3/5] 下载并合并")
    for n in names:
        e = entries.get(n)
        if not e:
            continue
        url = REPO + "/" + e["Filename"]
        deb = work / Path(e["Filename"]).name
        if not deb.exists():
            fetch(url, deb)
        extract_deb(deb, prefix)

    # 自带 shebang 改写库：bootstrap 里的脚本写着 /usr/bin/env 与本前缀外的绝对路径，
    # 直接跑会 ENOENT，这颗 so 在 execve 时按 WHALE_PREFIX 映射
    shim = Path(__file__).resolve().parent.parent / "native/prefixexec/prebuilt-android-arm64.so"
    if shim.exists():
        (prefix / "lib").mkdir(parents=True, exist_ok=True)
        shutil.copy2(shim, prefix / "lib" / "libwhale-prefixexec.so")
        print("      已放入 libwhale-prefixexec.so")
    else:
        print("      警告：缺少 libwhale-prefixexec.so，shebang 脚本可能跑不起来")

    print("[4/5] 生成清单")
    mode_lines, link_lines = [], []
    for target, link in links:
        if target.startswith("/data/data/com.termux/files/usr/"):
            target = target[len("/data/data/com.termux/files/usr/"):]
        link_lines.append(f"{target}\t{link}")
    for path in prefix.rglob("*"):
        if path.is_symlink():
            target = os.readlink(path)
            if target.startswith("/data/data/com.termux/files/usr/"):
                target = target[len("/data/data/com.termux/files/usr/"):]
            link_lines.append(f"{target}\t{path.relative_to(prefix)}")
            path.unlink()
            continue
        if not path.is_file():
            continue
        rel = str(path.relative_to(prefix))
        # zip 不保存 unix 权限位，bootstrap 解出来的文件一律是 0644，
        # 所以执行位只能按位置判定：bin/ 与 libexec/ 下的、以及共享库都要可执行
        ex = bool(path.stat().st_mode & 0o111)
        if not ex:
            ex = rel.startswith(("bin/", "libexec/", "lib/apt/", "lib/dpkg/")) \
                or rel.endswith((".so", ".so.0", ".so.1", ".so.2", ".so.3", ".so.4"))
        mode = 0o755 if ex else 0o644
        mode_lines.append(f"{rel}\t{mode}")
    (out / "prefix-symlinks.txt").write_text("\n".join(sorted(set(link_lines))) + "\n")
    (out / "prefix-modes.txt").write_text("\n".join(sorted(set(mode_lines))) + "\n")
    print("      软链", len(set(link_lines)), "条，权限", len(mode_lines), "条")

    print("[5/5] 打包")
    zpath = out / "prefix-aarch64.zip"
    if zpath.exists():
        zpath.unlink()
    with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for path in sorted(prefix.rglob("*")):
            if path.is_file():
                z.write(path, str(path.relative_to(prefix)))
    print("      %s %.1fMB" % (zpath.name, zpath.stat().st_size / 1048576))
    print("完成")


if __name__ == "__main__":
    main()
