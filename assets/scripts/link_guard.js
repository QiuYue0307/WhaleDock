// 会话发布的 link 兜底（Android 沙盒）
//
// 背景：Android 的 SELinux 策略不允许应用在自己的数据目录里建硬链接，
// link() 直接 EACCES（denied 被 dontaudit，dmesg 里连 avc 都没有）。
// DSH 用「写临时文件 → link 到正式名」做原子发布，被拒就整轮失败。
// 上游 0.1.x 自己带过一段 link→rename 回退（注释写着 Android sepolicy），
// 0.2.x 重写发布逻辑时漏掉了，于是老问题复活。
//
// 做法：引擎启动时用 node -r 预加载本文件，把 fs.link / linkSync /
// promises.link 各包一层。被 SELinux 拒绝时改用**同文件系统内的 rename**：
//   - 零拷贝：12MB 的会话和 1KB 的会话耗时一样，不随对话变长而变慢
//   - 原子：读者要么看到旧文件要么看到完整新文件，不会看到半个
//   - 独占语义：rename 会覆盖，所以先查目标是否存在，存在就抛 EEXIST
//     （DSH 的发布是单进程按会话串行，这个检查窗口实际不可达）
// 正常文件系统上 link 直接成功，兜底不触发，行为与不打这个补丁完全一致。
const fs = require('node:fs');
const fsp = require('node:fs/promises');
const path = require('node:path');

function denied(e) {
  const c = e && e.code;
  return c === 'EACCES' || c === 'EPERM' || c === 'ENOTSUP' || c === 'EOPNOTSUPP';
}

function eexist(src, dst) {
  const err = new Error(
    `EEXIST: file already exists, link '${src}' -> '${dst}'`);
  err.code = 'EEXIST';
  return err;
}

// 目录 fsync：rename 只是元数据操作，不同步目录的话断电后可能看不到新名字
function syncDirSync(dir) {
  let fd = -1;
  try {
    fd = fs.openSync(dir, 'r');
    fs.fsyncSync(fd);
  } catch (_) {
  } finally {
    if (fd >= 0) {
      try {
        fs.closeSync(fd);
      } catch (_) {}
    }
  }
}

async function syncDir(dir) {
  try {
    const fh = await fsp.open(dir, 'r');
    try {
      await fh.sync();
    } finally {
      await fh.close();
    }
  } catch (_) {}
}

function publishSync(src, dst) {
  if (fs.existsSync(dst)) throw eexist(src, dst);
  fs.renameSync(src, dst);
  syncDirSync(path.dirname(dst));
}

async function publish(src, dst) {
  let exists = true;
  try {
    await fsp.access(dst);
  } catch (_) {
    exists = false;
  }
  if (exists) throw eexist(src, dst);
  await fsp.rename(src, dst);
  await syncDir(path.dirname(dst));
}

const origLinkSync = fs.linkSync;
fs.linkSync = function (src, dst) {
  try {
    return origLinkSync.call(fs, src, dst);
  } catch (e) {
    if (!denied(e)) throw e;
    publishSync(src, dst);
  }
};

const origLink = fs.link;
fs.link = function (src, dst, cb) {
  if (typeof cb !== 'function') return origLink.call(fs, src, dst);
  return origLink.call(fs, src, dst, function (err) {
    if (!err) return cb(null);
    if (!denied(err)) return cb(err);
    try {
      publishSync(src, dst);
    } catch (e) {
      return cb(e);
    }
    cb(null);
  });
};

const origPromiseLink = fsp.link.bind(fsp);
Object.defineProperty(fsp, 'link', {
  configurable: true,
  writable: true,
  value: function (src, dst) {
    return origPromiseLink(src, dst).catch((e) => {
      if (!denied(e)) throw e;
      return publish(src, dst);
    });
  },
});

// 自证：在真正放会话的目录里试一次 link，把结果打进日志并落记号。
// 应用侧据此判断「兼容层到底有没有生效」，而不是等用户聊两轮才炸。
function probeDir() {
  const home = process.env.HOME || process.cwd();
  const candidates = [
    path.join(home, '.dsh', 'sessions'),
    path.join(home, '.dsh'),
    home,
  ];
  for (const d of candidates) {
    try {
      if (fs.statSync(d).isDirectory()) return d;
    } catch (_) {}
  }
  return home;
}

function probeMode() {
  const dir = probeDir();
  const a = path.join(dir, `.linkprobe-${process.pid}-a`);
  const b = path.join(dir, `.linkprobe-${process.pid}-b`);
  try {
    fs.writeFileSync(a, 'probe');
    try {
      origLinkSync.call(fs, a, b);
      return 'native';
    } catch (e) {
      return denied(e) ? 'rename' : `error:${e && e.code}`;
    } finally {
      try {
        fs.unlinkSync(b);
      } catch (_) {}
    }
  } catch (e) {
    return `unavailable:${e && e.code}`;
  } finally {
    try {
      fs.unlinkSync(a);
    } catch (_) {}
  }
}

const mode = probeMode();
try {
  process.stderr.write(
    `[whale] 会话发布 link 兜底：mode=${mode}` +
      (mode === 'native' ? '（link 可用，未接管）' : '（Android 沙盒限制，已接管）') +
      '\n');
} catch (_) {}

// 记号：让应用侧不解析日志也能读到
try {
  const home = process.env.HOME || '';
  if (home) {
    const dir = path.join(home, '.whaledock');
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, 'link_guard'), mode);
  }
} catch (_) {}
