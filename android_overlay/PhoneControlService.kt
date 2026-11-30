package com.whaledock

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.graphics.Rect
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * 手机操控：读取屏幕结构并执行点击、滑动、返回等动作
 *
 * 引擎侧通过应用内的静态度量获取当前屏幕，再把用户的指令落成动作。
 * 只在用户于系统设置里开启本服务后才生效；关闭后所有调用直接返回失败。
 */
class PhoneControlService : AccessibilityService() {
    companion object {
        @Volatile
        var instance: PhoneControlService? = null
            private set

        fun isReady(): Boolean = instance != null
    }

    override fun onServiceConnected() {
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // 只做按需读取，不持续收集事件内容
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    /** 读取当前窗口的可见文本与可点击节点，格式化为人可读的清单 */
    fun describeScreen(limit: Int = 120): String {
        val root = rootInActiveWindow ?: return "（当前没有可读取的窗口）"
        val out = StringBuilder()
        var count = 0
        val stack = ArrayDeque<Pair<AccessibilityNodeInfo, Int>>()
        stack.addLast(root to 0)
        while (stack.isNotEmpty() && count < limit) {
            val (node, depth) = stack.removeLast()
            val text = node.text?.toString()?.trim().orEmpty()
            val desc = node.contentDescription?.toString()?.trim().orEmpty()
            val label = if (text.isNotEmpty()) text else desc
            if (label.isNotEmpty()) {
                val bounds = Rect()
                node.getBoundsInScreen(bounds)
                out.append("  ".repeat(depth.coerceAtMost(6)))
                out.append(label)
                if (node.isClickable) out.append(" [可点]")
                out.append(" (").append(bounds.centerX()).append(",")
                    .append(bounds.centerY()).append(")\n")
                count++
            }
            for (i in node.childCount - 1 downTo 0) {
                val child = node.getChild(i) ?: continue
                stack.addLast(child to depth + 1)
            }
        }
        return if (out.isEmpty()) "（当前窗口没有文字内容）" else out.toString()
    }

    /** 点按屏幕坐标 */
    fun tapAt(x: Float, y: Float): Boolean {
        val path = Path().apply { moveTo(x, y) }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, 60))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    /** 从 (x1,y1) 滑到 (x2,y2) */
    fun swipe(x1: Float, y1: Float, x2: Float, y2: Float, durationMs: Long = 300): Boolean {
        val path = Path().apply {
            moveTo(x1, y1)
            lineTo(x2, y2)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, durationMs.coerceIn(100, 2000)))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    /** 全局动作：返回、桌面、最近任务 */
    fun global(action: Int): Boolean = performGlobalAction(action)

    /** 往当前焦点输入框写文字 */
    fun typeText(text: String): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        val args = android.os.Bundle()
        args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        return focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }
}
