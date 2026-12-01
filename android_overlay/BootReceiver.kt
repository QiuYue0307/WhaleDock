package com.whaledock

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.io.File

/**
 * 开机自启：只在用户明确打开「引擎自启动」时才拉起引擎，默认关。
 *
 * 与 dsh-go 对齐：不做引擎的开机自启。开机就拉引擎会带来后台耗电、厂商 ROM
 * 拦截、Android 12+ 后台启动前台服务的兼容风险，默认交给「打开应用时启动」。
 * 这里的默认值必须与 Dart 侧 Store.autoStart 保持一致（默认 false）。
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        try {
            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences",
                Context.MODE_PRIVATE
            )
            val autoStart = prefs.getBoolean("flutter.auto_start", false)
            val script = File(context.filesDir, "app-runtime/start.sh")
            if (autoStart && script.exists()) {
                DshEngineService.start(context)
            }
        } catch (_: Throwable) {
            // 开机自启失败不影响正常打开 App
        }
    }
}
