package com.whaledock

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import java.io.File
import java.io.InputStream
import java.util.regex.Pattern
import kotlin.concurrent.thread

/**
 * DSH 引擎的前台 Service（独立进程 :engine）
 *
 * 引擎归 Service 所有，App 只是客户端：界面被关掉或被系统杀掉时 Service 仍在
 * （START_STICKY），下次打开只做重连，不再付一遍 Node + DSH 冷启动。
 *
 * 但启动脚本失败 / 引擎异常退出时返回 START_NOT_STICKY 并收掉服务：系统反复拉起
 * 一个起不来的引擎只会变成重启风暴，失败原因留在通知里，等用户手动重试。
 *
 * 孤儿处理：所有标记里的 pid 都要过身份校验（cmdline 必须含本应用运行时路径且是 node），
 * 只接管、只清理自己起出来的进程，绝不按进程名误杀别人的 node。停止时先 destroy，
 * 3 秒不退再 destroyForcibly，并清掉 dsh_state/webui_url，避免「显示在跑实际没进程」。
 */
class DshEngineService : Service() {
    companion object {
        const val ACTION_START = "com.whaledock.engine.START"
        const val ACTION_STOP = "com.whaledock.engine.STOP"
        private const val CHANNEL_ID = "whaledock_engine"
        private const val NOTIFY_ID = 4201
        private val TOKEN = Pattern.compile(
            "http://127\\.0\\.0\\.1:(\\d+)/\\?token=([A-Za-z0-9_\\-]+)"
        )

        @Volatile
        private var process: Process? = null

        private var wakeLock: android.os.PowerManager.WakeLock? = null

        @Volatile
        private var stopping = false

        /** 从主进程拉起：API 26 起必须走 startForegroundService */
        fun start(context: Context) {
            val intent = Intent(context, DshEngineService::class.java)
                .setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, DshEngineService::class.java)
                .setAction(ACTION_STOP)
            try {
                context.startService(intent)
            } catch (_: Throwable) {
            }
        }
    }

    private fun files(): File = applicationContext.filesDir
    private fun home(): File = File(files(), "home")
    private fun prefix(): File = File(files(), "usr")
    private fun scripts(): File = File(files(), "app-runtime")
    private fun stateDir(): File = File(home(), ".whaledock")

    private fun marker(name: String, value: String) {
        runCatching {
            val dir = stateDir()
            dir.mkdirs()
            File(dir, name).writeText(value)
        }
    }

    private fun readMarker(name: String): String = runCatching {
        File(stateDir(), name).readText().trim()
    }.getOrDefault("")

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopEngine()
            return START_NOT_STICKY
        }
        startForegroundCompat()
        // 用户/App 主动点启动才算一次新尝试，允许重置失败计数；
        // 系统粘性重启（intent 为 null）时保留计数，连续失败后不再拉起。
        val userAsked = intent?.action == ACTION_START
        if (userAsked) marker("dsh_fails", "0")
        val fails = readMarker("dsh_fails").toIntOrNull() ?: 0
        if (!userAsked && fails >= 2) {
            // 引擎侧起不来时系统会反复重启服务（重启风暴）：这里主动放弃，
            // 把失败写在通知里，等用户自己点「启动引擎」
            marker("dsh_state", "failed")
            updateNotification("引擎多次启动失败，请手动重试")
            return START_NOT_STICKY
        }
        val started = startEngineIfNeeded()
        if (started) acquireWake()
        // 启动脚本失败/环境缺失时不粘性重启：留一个前台通知说明原因，
        // 用户点通知里的「停止引擎」或重新点启动即可
        return if (started) START_STICKY else START_NOT_STICKY
    }

    private fun bumpFail(): Int {
        val n = (readMarker("dsh_fails").toIntOrNull() ?: 0) + 1
        marker("dsh_fails", n.coerceAtMost(99).toString())
        return n
    }

    private fun startForegroundCompat() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "DSH 引擎",
                NotificationManager.IMPORTANCE_LOW
            ).apply { description = "引擎运行状态" }
            manager.createNotificationChannel(channel)
        }
        val notification = buildNotification("引擎启动中")
        // specialUse 类型常量只在 Android 14 才有；低版本传显式类型可能被拒，
        // 走两参 startForeground（targetSdk 27 不强制校验类型）
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFY_ID,
                notification,
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFY_ID, notification)
        }
    }

    private fun buildNotification(text: String): Notification {
        val stopIntent = Intent(this, DshEngineService::class.java).setAction(ACTION_STOP)
        val pending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            android.content.Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return builder
            .setContentTitle("鲸坞")
            .setContentIntent(openIntent)
            .setContentText(text)
            // 专用小图标：自适应应用图标当通知小图标在部分 ROM 上会显示成白块
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .addAction(0, "停止引擎", pending)
            .build()
    }

    private fun updateNotification(text: String) {
        runCatching {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(NOTIFY_ID, buildNotification(text))
        }
    }

    /** 返回 true 表示引擎进程已起来/已接管；false 表示环境缺失或脚本起不来 */
    private fun startEngineIfNeeded(): Boolean {
        synchronized(this) {
            val existing = process
            if (existing != null && existing.isAlive) return true

            if (!File(prefix(), "bin/bash").exists()) {
                marker("dsh_state", "missing")
                bumpFail()
                updateNotification("运行环境尚未展开")
                return false
            }

            // 接管已存在的引擎：pid 活着、且 cmdline 确实指向本应用运行时
            val oldPid = readMarker("dsh.pid").toIntOrNull()
            if (oldPid != null && ownedByThisRuntime(oldPid)) {
                marker("dsh_state", "running")
                marker("dsh_fails", "0")
                updateNotification("引擎运行中（已接管）")
                return true
            }

            // 标记说跑着但进程已经没了：清干净再起，避免状态说谎
            marker("dsh_state", "starting")
            marker("webui_url", "")
            marker("webui_port", "")
            return spawn()
        }
    }

    /** 只认自己启动的进程：cmdline 同时含应用运行时路径与 node */
    private fun ownedByThisRuntime(pid: Int): Boolean {
        return runCatching {
            val cmd = File("/proc/$pid/cmdline").readText().replace('\u0000', ' ')
            cmd.contains(files().absolutePath) && cmd.contains("node")
        }.getOrDefault(false)
    }

    private fun spawn(): Boolean {
        val p = prefix().absolutePath
        val h = home().absolutePath
        val filesPath = files().absolutePath
        val scriptsPath = scripts().absolutePath
        val env = mapOf(
            "PREFIX" to p,
            "HOME" to h,
            "TMPDIR" to "$h/tmp",
            "PATH" to "$p/bin:$p/bin/applets",
            "LANG" to "C.UTF-8",
            "TERM" to "xterm-256color",
            "SHELL" to "$p/bin/bash",
            // 引擎看门狗以这个 pid 判断归属：Service 活着引擎就活着
            "WHALE_APP_PID" to android.os.Process.myPid().toString(),
            "LD_LIBRARY_PATH" to "$p/lib",
            "OPENSSL_CONF" to "$p/etc/tls/openssl.cnf",
            "SSL_CERT_FILE" to "$p/etc/tls/cert.pem",
            "LD_PRELOAD" to "$p/lib/libwhale-prefixexec.so",
            "WHALE_PREFIX" to p,
            "FILES_DIR" to filesPath,
            "COLORTERM" to "truecolor",
            "ANDROID_DATA" to "/data",
            "ANDROID_ROOT" to "/system"
        )
        stopping = false
        val proc = try {
            // 与 dsh.json 的启动参数保持一致：先 cd 到脚本目录，再 exec start.sh
            ProcessBuilder(
                listOf("$p/bin/bash", "-c", "cd \"$scriptsPath\" && exec bash start.sh", "whaledock", scriptsPath)
            )
                .directory(scripts())
                .apply { environment().putAll(env) }
                .start()
        } catch (e: Throwable) {
            marker("dsh_state", "failed")
            bumpFail()
            updateNotification("引擎启动失败：${e.message ?: ""}")
            return false
        }
        process = proc
        // pid 由 start.sh 自己写进 .whaledock/dsh.pid（exec 后 PID 不变），这里不重复写
        thread(name = "engine-out") { pump(proc.inputStream) }
        thread(name = "engine-err") { pump(proc.errorStream) }
        thread(name = "engine-wait") {
            val code = try {
                proc.waitFor()
            } catch (_: Throwable) {
                -1
            }
            synchronized(this) {
                if (process === proc) process = null
            }
            if (stopping) {
                marker("dsh_state", "stopped")
                marker("webui_url", "")
                marker("webui_port", "")
                updateNotification("引擎已停止")
                stopForegroundCompat()
                stopSelf()
            } else {
                marker("dsh_state", "exited")
                marker("webui_url", "")
                marker("webui_port", "")
                val fails = bumpFail()
                updateNotification("引擎异常退出（$code），正在重试")
                // 异常退出先自动重启一两次（退避），避免每次都要用户手动点；
                // 连续失败再收掉服务，防止重启风暴。
                if (fails <= 2) {
                    Handler(Looper.getMainLooper()).postDelayed({
                        if (!stopping && process == null) {
                            updateNotification("正在重启引擎（第 $fails 次）")
                            val started = startEngineIfNeeded()
                            if (started) acquireWake()
                        }
                    }, fails * 2500L)
                } else {
                    releaseWake()
                    stopForegroundCompat()
                    stopSelf()
                }
            }
        }
        return true
    }

    private fun pump(input: InputStream) {
        val buf = ByteArray(8192)
        val logFile = File(home(), ".dsh/ohwhale-web.log")
        var tail = StringBuilder()
        // 先建目录：首启时 .dsh 可能还不存在
        runCatching { logFile.parentFile?.mkdirs() }
        while (true) {
            val n = try {
                input.read(buf)
            } catch (_: Throwable) {
                -1
            }
            if (n <= 0) break
            val text = String(buf, 0, n)
            runCatching { logFile.appendText(text) }
            tail.append(text)
            if (tail.length > 16384) {
                tail = StringBuilder(tail.substring(tail.length - 8192))
            }
            val matcher = TOKEN.matcher(tail)
            if (matcher.find()) {
                val port = matcher.group(1) ?: continue
                val token = matcher.group(2) ?: continue
                marker("webui_port", port)
                marker("webui_url", "http://127.0.0.1:$port/?token=$token")
                marker("dsh_state", "running")
                marker("dsh_fails", "0")
                updateNotification("引擎运行中 · 端口 $port")
            }
        }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    /** 先礼后兵：destroy 后等 3 秒，还在就 destroyForcibly（引擎会自己收尾子进程） */
    private fun stopEngine() {
        stopping = true
        val proc = process
        marker("dsh_state", "stopping")
        if (proc != null) {
            runCatching { proc.destroy() }
            val exited = runCatching { proc.waitFor(3, java.util.concurrent.TimeUnit.SECONDS) }
                .getOrDefault(false)
            if (!exited) {
                runCatching { proc.destroyForcibly() }
            }
        }
        process = null
        marker("dsh_state", "stopped")
        marker("webui_url", "")
        marker("webui_port", "")
        runCatching { File(stateDir(), "dsh.pid").delete() }
        releaseWake()
        stopForegroundCompat()
        stopSelf()
    }

    private fun acquireWake() {
        runCatching {
            if (wakeLock?.isHeld == true) return
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            wakeLock = pm.newWakeLock(
                android.os.PowerManager.PARTIAL_WAKE_LOCK,
                "whaledock:engine"
            ).apply {
                setReferenceCounted(false)
                // 不设过期时间：引擎要在后台连续工作，12 小时死线会让长任务被系统睡死。
                // 释放路径在 stopEngine / onDestroy，Service 结束一定会放锁。
                acquire()
            }
        }
    }

    private fun releaseWake() {
        runCatching { wakeLock?.release() }
        wakeLock = null
    }

    override fun onDestroy() {
        // Service 被系统回收时不主动杀引擎：下次拉起会接管它；
        // 启动失败/引擎异常退出走 START_NOT_STICKY 并 stopSelf，不会被系统重拉
        releaseWake()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
