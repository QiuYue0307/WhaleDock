package com.whaledock

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder

/// 任务运行期间的前台服务：只做一件事——让进程不被系统冻结，并在通知栏说明在干活
class WorkService : Service() {
    private val channelId = "whaledock_work"

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra("title") ?: "鲸坞正在工作"
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(channelId, "工作状态", NotificationManager.IMPORTANCE_LOW)
            ch.description = "任务运行期间的常驻提示"
            nm.createNotificationChannel(ch)
        }
        val n: Notification = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, channelId)
                .setContentTitle(title)
                .setContentText("完成后会再提示一次")
                // 专用小图标：自适应应用图标当通知小图标在部分 ROM 上会显示成白块
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setOngoing(true)
                .build()
        } else {
            Notification.Builder(this)
                .setContentTitle(title)
                .setContentText("完成后会再提示一次")
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setOngoing(true)
                .build()
        }
        startForeground(2000, n)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        try {
            stopForeground(true)
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }
}
