package com.example.ad_skip

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Context
import android.content.Intent
import android.graphics.Path
import android.graphics.Rect
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.atomic.AtomicInteger

/**
 * 无障碍服务：监听窗口变化，在所有可见窗口里找到“跳过”按钮并点击。
 *
 * 运行在独立于 Flutter 页面的系统服务里，即使 App 界面被销毁也会继续工作。
 * 与 Flutter 页面同进程，通过 companion object 里的静态成员共享状态。
 */
class AdSkipAccessibilityService : AccessibilityService() {

    companion object {
        const val PREFS_NAME = "ad_skip_prefs"
        const val KEY_ENABLED = "auto_skip_enabled"

        /** 诊断日志默认关闭：关闭时不做 hints 收集、不写环形缓冲和 logcat，减少日常开销。 */
        const val KEY_DEBUG = "debug_log_enabled"

        private const val TAG = "AdSkip"
        private const val CLICK_COOLDOWN_MS = 1_500L
        private const val SCAN_INTERVAL_MS = 120L
        private const val MAX_DEPTH = 30
        private const val MAX_NODES = 1200
        private const val MAX_LABEL_LENGTH = 12
        private const val MAX_DEBUG_LOGS = 150
        private const val MAX_HINTS = 10

        /** 文案各片段之间允许出现的分隔符：空白、中英文逗号、冒号、竖线、点、短横线。 */
        private const val SEP = "[\\s,，:：|·\\-]*"

        /**
         * 可识别的“跳过”文案（忽略大小写），例如：
         * 跳过 / 点击跳过 / 跳过广告 / 跳过 5 / 跳过5秒 / 跳过(5s) / 跳过广告 3秒 / 跳过广告，5s
         * 5秒跳过 / 5s跳过广告 / Skip / Skip Ad / Skip 3 / Skip 3s
         */
        private val SKIP_LABEL_REGEX = Regex(
            "^(?:" +
                "[>»\\s]*(?:点击)?跳过(?:${SEP}广告)?(?:${SEP}[（(]?\\s*\\d+\\s*[sS秒]?\\s*[)）]?)?[\\s>»]*" +
                "|[（(]?\\s*\\d+\\s*[sS秒]?\\s*[)）]?${SEP}跳过(?:${SEP}广告)?[\\s>»]*" +
                "|skip(?:${SEP}ads?)?(?:${SEP}[（(]?\\s*\\d+\\s*[sS秒]?\\s*[)）]?)?[\\s>»]*" +
                ")$",
            RegexOption.IGNORE_CASE,
        )

        /** 这些包名下的界面不处理：系统界面、设置、各厂商桌面（桌面不跳过也不扫描，省电）。 */
        private val IGNORED_PACKAGES = setOf(
            "android",
            "com.android.settings",
            "com.android.systemui",
            "com.android.launcher",
            "com.android.launcher2",
            "com.android.launcher3",
            "com.miui.home",
            "com.miui.securitycenter",
            "com.miui.aod",
            "com.miui.keyguard",
            "com.huawei.android.launcher",
            "com.hihonor.android.launcher",
            "com.oppo.launcher",
            "com.coloros.launcher",
            "com.vivo.launcher",
            "com.bbk.launcher2",
            "com.sec.android.app.launcher",
            "com.google.android.apps.nexuslauncher",
        )

        @Volatile
        var isRunning: Boolean = false
            private set

        val skippedCount = AtomicInteger(0)

        private val listeners = CopyOnWriteArraySet<(String) -> Unit>()

        // ---------- 诊断日志（环形缓冲区，供 Flutter 页面读取） ----------

        private val debugLogs = ArrayDeque<String>()
        private val timeFormat = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)

        fun getDebugLogs(): List<String> = synchronized(debugLogs) { debugLogs.toList() }

        fun clearDebugLogs() {
            synchronized(debugLogs) { debugLogs.clear() }
        }

        fun addListener(listener: (String) -> Unit) {
            listeners.add(listener)
        }

        fun removeListener(listener: (String) -> Unit) {
            listeners.remove(listener)
        }

        private fun report(message: String) {
            skippedCount.incrementAndGet()
            for (listener in listeners) {
                listener(message)
            }
        }
    }

    private var lastClickAt = 0L
    private var lastScanAt = 0L
    private var lastScanPackage: String? = null
    private var scannedNodes = 0
    private var lastWindowPackage: String? = null
    private var lastHintSignature: String? = null
    private var diagnosticsEnabled = false

    override fun onServiceConnected() {
        super.onServiceConnected()
        isRunning = true
        diagnosticsEnabled = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_DEBUG, false)
        debug("服务已连接")
    }

    override fun onInterrupt() = Unit

    override fun onUnbind(intent: Intent?): Boolean {
        isRunning = false
        debug("服务已断开")
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        isRunning = false
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return

        val eventType = event.eventType
        if (eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            eventType != AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED
        ) {
            return
        }

        val pkg = event.packageName?.toString() ?: return
        if (pkg == packageName || pkg in IGNORED_PACKAGES) return

        // 用户在 App 里切换开关后立即生效（SharedPreferences 首次读盘后会缓存在内存里）
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        diagnosticsEnabled = prefs.getBoolean(KEY_DEBUG, false)

        if (diagnosticsEnabled &&
            eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            pkg != lastWindowPackage
        ) {
            lastWindowPackage = pkg
            val cls = event.className?.toString()?.substringAfterLast('.') ?: "?"
            debug("窗口切换: $pkg / $cls")
        }

        if (!prefs.getBoolean(KEY_ENABLED, true)) return

        val now = SystemClock.uptimeMillis()
        if (now - lastClickAt < CLICK_COOLDOWN_MS) return
        // 内容变化事件很密集，限制扫描频率，避免耗电
        if (pkg == lastScanPackage && now - lastScanAt < SCAN_INTERVAL_MS) return
        lastScanPackage = pkg
        lastScanAt = now

        val roots = collectWindowRoots()
        if (roots.isEmpty()) return

        scannedNodes = 0
        // 诊断关闭时不分配 hints、不收集可疑节点
        val hints = if (diagnosticsEnabled) ArrayList<String>() else null
        var target: AccessibilityNodeInfo? = null
        for (root in roots) {
            target = findSkipNode(root, 0, hints)
            if (target != null || scannedNodes >= MAX_NODES) break
        }

        if (target == null) {
            if (hints != null) logHints(pkg, hints)
            return
        }

        if (diagnosticsEnabled) {
            val label = target.text?.toString()?.trim().orEmpty()
            val description = target.contentDescription?.toString()?.trim().orEmpty()
            val viewId = target.viewIdResourceName
            val cls = target.className?.toString()?.substringAfterLast('.') ?: "?"
            debug("命中 [$pkg] text='$label' desc='$description' id=${viewId ?: "-"} cls=$cls clickable=${target.isClickable}")
        }

        clickNode(target, pkg)
    }

    /**
     * 只收集 TYPE_APPLICATION 窗口（跳过状态栏、导航栏、通知栏等系统窗口，避免扫描无关节点）。
     * 开屏广告有时在独立的应用窗口里，所以遍历全部应用窗口而不是只查 rootInActiveWindow。
     */
    private fun collectWindowRoots(): List<AccessibilityNodeInfo> {
        val roots = ArrayList<AccessibilityNodeInfo>()
        val seenWindowIds = HashSet<Int>()

        for (window in windows.orEmpty()) {
            if (window.type != AccessibilityWindowInfo.TYPE_APPLICATION) continue
            if (!seenWindowIds.add(window.id)) continue
            window.root?.let { roots.add(it) }
        }
        if (roots.isEmpty()) {
            // 兜底：个别 ROM 上 windows 列表可能为空
            rootInActiveWindow?.let { roots.add(it) }
        }
        return roots
    }

    /** 深度优先遍历节点树，找到第一个“跳过”按钮；顺便收集“可疑但未命中”的节点用于诊断。 */
    private fun findSkipNode(
        node: AccessibilityNodeInfo,
        depth: Int,
        hints: MutableList<String>?,
    ): AccessibilityNodeInfo? {
        if (depth > MAX_DEPTH || scannedNodes >= MAX_NODES) return null
        scannedNodes++

        val label = node.text?.toString()?.trim().orEmpty()
        val description = node.contentDescription?.toString()?.trim().orEmpty()
        val viewId = node.viewIdResourceName

        if (node.isVisibleToUser) {
            if (isSkipLabel(label) || isSkipLabel(description) || isSkipViewId(viewId)) {
                // 命中的可能是外层容器（例如知乎的 btn_skip_hot_zone），优先换成里面真正带“跳过”文案的按钮
                return refineTarget(node) ?: node
            }
            if (hints != null) {
                collectHint(node, label, description, viewId, hints)
            }
        }

        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val found = findSkipNode(child, depth + 1, hints)
            if (found != null) return found
            if (scannedNodes >= MAX_NODES) return null
        }
        return null
    }

    /**
     * 在命中节点内部（最多两层）找一个更精确的可见按钮：优先带“跳过”文案的子节点，
     * 其次 id 含 skip 的子节点。找不到就返回 null，由调用方使用原节点。
     */
    private fun refineTarget(node: AccessibilityNodeInfo, depth: Int = 0): AccessibilityNodeInfo? {
        if (depth > 2) return null

        var skipIdChild: AccessibilityNodeInfo? = null
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            if (!child.isVisibleToUser) continue
            val label = child.text?.toString()?.trim().orEmpty()
            val description = child.contentDescription?.toString()?.trim().orEmpty()
            if (isSkipLabel(label) || isSkipLabel(description)) {
                return child
            }
            if (skipIdChild == null && isSkipViewId(child.viewIdResourceName)) {
                skipIdChild = child
            }
        }
        if (skipIdChild != null) {
            return refineTarget(skipIdChild, depth + 1) ?: skipIdChild
        }
        return null
    }

    private fun isSkipLabel(label: String): Boolean {
        if (label.isEmpty() || label.length > MAX_LABEL_LENGTH) return false
        return SKIP_LABEL_REGEX.matches(label)
    }

    /** 通过资源 id 识别跳过按钮，例如 tt_splash_skip_btn、ad_skip、skip_view。 */
    private fun isSkipViewId(viewId: String?): Boolean {
        if (viewId.isNullOrEmpty()) return false
        val tokens = viewId.lowercase(Locale.US).split('_', '-', '.', '/', ':')
        if (tokens.any { it == "verify" || it == "login" || it == "password" }) return false
        return tokens.any {
            it == "skip" || it == "skipad" || it == "adskip" || it == "skipbtn" || it == "skipview"
        }
    }

    /**
     * 记录未能命中的可疑节点：文案里带“跳过/关闭/广告/skip”等关键词的短文本、
     * 带 skip/splash/close 的 id、以及右上角区域的小段文字（开屏跳过按钮通常在那里）。
     * 正常情况下几乎不产生开销，只在排查漏跳时有用。
     */
    private fun collectHint(
        node: AccessibilityNodeInfo,
        label: String,
        description: String,
        viewId: String?,
        hints: MutableList<String>,
    ) {
        if (hints.size >= MAX_HINTS) return

        val text = if (label.isNotEmpty()) label else description
        val idHint = viewId != null && (
            viewId.contains("skip", true) ||
                viewId.contains("splash", true) ||
                viewId.contains("close", true)
            )
        val wordHint = text.isNotEmpty() && text.length <= MAX_LABEL_LENGTH && (
            text.contains("跳过") ||
                text.contains("跳過") ||
                text.contains("skip", true) ||
                text.contains("广告", true) ||
                text.contains("关闭", true) ||
                text.contains("close", true)
            )

        if (!wordHint && !idHint) {
            // 只关心右上角区域的小段文字（跳过按钮常见位置）
            if (text.isEmpty() || text.length > 6) return
            val rect = Rect()
            node.getBoundsInScreen(rect)
            val dm = resources.displayMetrics
            if (!(rect.top < dm.heightPixels / 4 && rect.left > dm.widthPixels / 2)) return
            hints.add(
                "text='$text' id=${viewId ?: "-"} cls=${node.className?.toString()?.substringAfterLast('.')} " +
                    "clickable=${node.isClickable} bounds=[${rect.left},${rect.top}][${rect.right},${rect.bottom}]"
            )
            return
        }

        val rect = Rect()
        node.getBoundsInScreen(rect)
        hints.add(
            "text='$text' desc='$description' id=${viewId ?: "-"} cls=${node.className?.toString()?.substringAfterLast('.')} " +
                "clickable=${node.isClickable} bounds=[${rect.left},${rect.top}][${rect.right},${rect.bottom}]"
        )
    }

    private fun logHints(pkg: String, hints: List<String>) {
        if (hints.isEmpty()) return
        val signature = pkg + "|" + hints.joinToString(";")
        if (signature == lastHintSignature) return
        lastHintSignature = signature
        debug("未命中 [$pkg] 可疑节点(${hints.size}): " + hints.joinToString(" ; "))
    }

    private fun clickNode(node: AccessibilityNodeInfo, pkg: String) {
        val label = (node.text?.toString() ?: node.contentDescription?.toString())?.trim().orEmpty()

        // 1. 优先用无障碍手势在节点中心派发一次“真实触摸”：
        //    ACTION_CLICK 对 clickable 的容器/自定义触摸控件经常返回 true 但没有任何效果
        //    （知乎的 btn_skip_hot_zone 就是如此），而真实触摸对 OnClickListener / OnTouchListener 都生效。
        val rect = Rect()
        node.getBoundsInScreen(rect)
        if (rect.width() > 0 && rect.height() > 0) {
            val dm = resources.displayMetrics
            val x = rect.exactCenterX().coerceIn(1f, dm.widthPixels - 1f)
            val y = rect.exactCenterY().coerceIn(1f, dm.heightPixels - 1f)

            val path = Path().apply { moveTo(x, y) }
            val gesture = GestureDescription.Builder()
                .addStroke(GestureDescription.StrokeDescription(path, 0L, 60L))
                .build()

            val dispatched = dispatchGesture(
                gesture,
                object : AccessibilityService.GestureResultCallback() {
                    override fun onCompleted(gestureDescription: GestureDescription?) {
                        debug("手势点击完成 (${x.toInt()}, ${y.toInt()})")
                        onSkipped(pkg, label)
                    }

                    override fun onCancelled(gestureDescription: GestureDescription?) {
                        debug("手势点击被取消，回退 ACTION_CLICK")
                        performClickFallback(node, pkg, label)
                    }
                },
                null,
            )
            debug("dispatchGesture (${x.toInt()}, ${y.toInt()}) dispatched=$dispatched")
            if (dispatched) return
        } else {
            debug("命中但 bounds 为空，回退 ACTION_CLICK")
        }

        // 2. 手势无法派发（极少数 ROM / 节点无坐标）时才回退 ACTION_CLICK
        performClickFallback(node, pkg, label)
    }

    private fun performClickFallback(node: AccessibilityNodeInfo, pkg: String, label: String) {
        var current: AccessibilityNodeInfo? = node
        var level = 0
        while (current != null && level <= 3) {
            if (current.isClickable && current.isEnabled) {
                val clicked = current.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                debug("ACTION_CLICK level=$level clicked=$clicked")
                if (clicked) {
                    onSkipped(pkg, label)
                    return
                }
            }
            current = current.parent
            level++
        }
        debug("点击失败：手势与 ACTION_CLICK 均不可用")
    }

    private fun onSkipped(pkg: String, label: String) {
        lastClickAt = SystemClock.uptimeMillis()
        lastHintSignature = null
        val appName = try {
            val pm = packageManager
            pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
        } catch (e: Exception) {
            pkg
        }
        report("已跳过 $appName 的广告（$label）")
    }

    private fun debug(message: String) {
        if (!diagnosticsEnabled) return
        Log.d(TAG, message)
        val line = timeFormat.format(Date()) + " " + message
        synchronized(debugLogs) {
            if (debugLogs.size >= MAX_DEBUG_LOGS) debugLogs.removeFirst()
            debugLogs.addLast(line)
        }
    }
}
