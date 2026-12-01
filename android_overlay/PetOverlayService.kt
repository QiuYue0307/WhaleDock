package com.whaledock

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.IBinder
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.TextView

/**
 * 宠物应用外显示：在桌面之上叠一个小鲸鲸
 *
 * 需要「显示在其他应用上层」权限；拖动可以挪位置，点按回到应用。
 * 通知栏带关闭入口，服务停止时窗口一起收起。只画一个小圆，不拦截其他区域的触摸。
 */
class PetOverlayService : Service() {
    companion object {
        const val ACTION_START = "com.whaledock.pet.START"
        const val ACTION_STOP = "com.whaledock.pet.STOP"
        private const val CHANNEL_ID = "whaledock_pet"
        private const val NOTIFY_ID = 4301
        private const val VIEW_TAG = "whaledock-pet"

        fun start(context: Context) {
            val i = Intent(context, PetOverlayService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(i)
            } else {
                context.startService(i)
            }
        }

        fun stop(context: Context) {
            try {
                context.startService(
                    Intent(context, PetOverlayService::class.java).setAction(ACTION_STOP)
                )
            } catch (_: Throwable) {
            }
        }
    }

    private var windowManager: WindowManager? = null
    private var petView: View? = null
    private var layoutParams: WindowManager.LayoutParams? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                removePet()
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                startForegroundCompat()
                showPet()
            }
        }
        return START_STICKY
    }

    private fun startForegroundCompat() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "应用外显示",
                    NotificationManager.IMPORTANCE_LOW
                ).apply { description = "小鲸鲸在桌面上的显示状态" }
            )
        }
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, PetOverlayService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle("鲸坞")
            .setContentText("小鲸鲸正在桌面上")
            .setSmallIcon(applicationInfo.icon)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .addAction(0, "收起", stopIntent)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFY_ID, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFY_ID, notification)
        }
    }

    private fun removePet() {
        val view = petView ?: return
        try {
            windowManager?.removeView(view)
        } catch (_: Throwable) {
        }
        petView = null
        petImageView = null
        petHandler.removeCallbacks(petFrameRunner)
    }

    private var petImageView: android.widget.ImageView? = null
    private val petHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private val petCache = mutableMapOf<String, android.graphics.Bitmap?>()
    private val petFrames = listOf(
        "idle.png", "breath_1.png", "idle.png", "breath_2.png",
        "idle.png", "blink_1.png", "blink_2.png"
    )
    private var petFrame = 0

    private fun petBitmap(name: String): android.graphics.Bitmap? =
        petCache.getOrPut(name) {
            try {
                assets.open("flutter_assets/assets/pet2/$name").use {
                    android.graphics.BitmapFactory.decodeStream(it)
                }
            } catch (_: Throwable) {
                null
            }
        }

    private val petFrameRunner = object : Runnable {
        override fun run() {
            val v = petImageView ?: return
            petFrame = (petFrame + 1) % petFrames.size
            petBitmap(petFrames[petFrame])?.let { v.setImageBitmap(it) }
            petHandler.postDelayed(this, 900)
        }
    }

    private fun showPet() {
        if (!android.provider.Settings.canDrawOverlays(this)) {
            // 没有权限不弹窗打扰：回到应用里由界面提示去授权
            removePet()
            stopForegroundCompat()
            stopSelf()
            return
        }
        if (petView != null) return
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        windowManager = wm
        val size = (128 * resources.displayMetrics.density).toInt()
        val view = android.widget.ImageView(this).apply {
            scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
            petFrame = 0
            petBitmap("idle.png")?.let { setImageBitmap(it) }
        }
        petImageView = view
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val lp = WindowManager.LayoutParams(
            size,
            size,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        )
        lp.gravity = Gravity.TOP or Gravity.START
        lp.x = 24
        lp.y = resources.displayMetrics.heightPixels / 3
        layoutParams = lp

        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false
        view.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    startX = lp.x
                    startY = lp.y
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - downX).toInt()
                    val dy = (event.rawY - downY).toInt()
                    if (Math.abs(dx) > 8 || Math.abs(dy) > 8) moved = true
                    lp.x = startX + dx
                    lp.y = startY + dy
                    try {
                        wm.updateViewLayout(view, lp)
                    } catch (_: Throwable) {
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!moved) {
                        try {
                            startActivity(
                                Intent(this, MainActivity::class.java).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                                }
                            )
                        } catch (_: Throwable) {
                        }
                    }
                    true
                }
                else -> false
            }
        }
        try {
            wm.addView(view, lp)
        petHandler.postDelayed(petFrameRunner, 900)
            petView = view
        } catch (_: Throwable) {
            petView = null
            stopForegroundCompat()
            stopSelf()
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

    override fun onDestroy() {
        removePet()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
