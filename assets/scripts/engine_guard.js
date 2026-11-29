// 引擎守护：应用死了，引擎跟着死
//
// 原理：应用用 Process.start 启动引擎时，stdin 是应用持有的管道。应用进程
// 一死，管道写端关闭，这里从 stdin 读到 EOF —— 这说明「老板没了」，自己退出。
// 零轮询：不需要每 3 秒去查 /proc/<pid> 还在不在，也不依赖进程组语义
// （Android 上父进程死后子进程会被重新挂到 init，进程组并不是可靠的约束）
process.stdin.on('end', () => {
  try {
    process.kill(process.pid, 'SIGTERM');
  } catch (_) {}
});
process.stdin.resume();
