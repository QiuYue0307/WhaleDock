package com.whaledock.whaledock

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.io.File

/**
 * 开机自启：用户开过「打开应用自动启动 DSH」且运行环境已展开时，
 * 开机后直接把引擎常驻服务拉起来，免得第一次打开 App 等一次冷启动。
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        try {
            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences",
                Context.MODE_PRIVATE
            )
            val autoStart = prefs.getBoolean("flutter.auto_start", true)
            val script = File(context.filesDir, "app-runtime/start.sh")
            if (autoStart && script.exists()) {
                DshEngineService.start(context)
            }
        } catch (_: Throwable) {
            // 开机自启失败不影响正常打开 App
        }
    }
}
