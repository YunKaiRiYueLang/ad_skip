package com.example.ad_skip

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.text.TextUtils
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter 与 Android 原生之间的桥：
 * - MethodChannel "ad_skip/control"：查询服务状态、跳转无障碍设置、读写开关
 * - EventChannel "ad_skip/events"：把每次“跳过成功”实时推送给 Flutter 页面
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val METHOD_CHANNEL = "ad_skip/control"
        private const val EVENT_CHANNEL = "ad_skip/events"
    }

    private var eventSink: EventChannel.EventSink? = null

    private val skipListener: (String) -> Unit = { message ->
        runOnUiThread {
            eventSink?.success(message)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isServiceEnabled" -> result.success(isAccessibilityServiceEnabled())
                    // 系统设置里显示已开启 ≠ 服务真的被系统绑定了：覆盖安装、被 ROM 清理后可能只是“列表里还在”
                    "isServiceRunning" -> result.success(AdSkipAccessibilityService.isRunning)
                    "openAccessibilitySettings" -> {
                        // 无障碍服务只能由用户在系统设置里手动开启，App 无权直接打开
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(true)
                    }
                    "isAutoSkipEnabled" -> result.success(prefs().getBoolean(AdSkipAccessibilityService.KEY_ENABLED, true))
                    "setAutoSkipEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        prefs().edit().putBoolean(AdSkipAccessibilityService.KEY_ENABLED, enabled).apply()
                        result.success(true)
                    }
                    "getSkippedCount" -> result.success(AdSkipAccessibilityService.skippedCount.get())
                    "resetSkippedCount" -> {
                        AdSkipAccessibilityService.skippedCount.set(0)
                        result.success(true)
                    }
                    "getDebugLog" -> result.success(ArrayList(AdSkipAccessibilityService.getDebugLogs()))
                    "clearDebugLog" -> {
                        AdSkipAccessibilityService.clearDebugLogs()
                        result.success(true)
                    }
                    "isDebugLogEnabled" -> result.success(
                        prefs().getBoolean(AdSkipAccessibilityService.KEY_DEBUG, false)
                    )
                    "setDebugLogEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        prefs().edit().putBoolean(AdSkipAccessibilityService.KEY_DEBUG, enabled).apply()
                        if (!enabled) AdSkipAccessibilityService.clearDebugLogs()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    AdSkipAccessibilityService.addListener(skipListener)
                }

                override fun onCancel(arguments: Any?) {
                    AdSkipAccessibilityService.removeListener(skipListener)
                    eventSink = null
                }
            })
    }

    override fun onDestroy() {
        AdSkipAccessibilityService.removeListener(skipListener)
        eventSink = null
        super.onDestroy()
    }

    private fun prefs() = getSharedPreferences(AdSkipAccessibilityService.PREFS_NAME, Context.MODE_PRIVATE)

    /** 判断“广告跳过服务”是否已在系统无障碍设置里被开启。 */
    private fun isAccessibilityServiceEnabled(): Boolean {
        val expected = ComponentName(this, AdSkipAccessibilityService::class.java)

        val manager = getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager
        val enabledServices = manager
            ?.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            .orEmpty()
        for (info in enabledServices) {
            val component = ComponentName.unflattenFromString(info.id)
            if (component != null && component == expected) return true
        }

        // 部分 ROM 上 getEnabledAccessibilityServiceList 的结果不准，读系统设置再兜底一次
        val setting = Settings.Secure.getString(
            contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        val splitter = TextUtils.SimpleStringSplitter(':')
        splitter.setString(setting)
        while (splitter.hasNext()) {
            val component = ComponentName.unflattenFromString(splitter.next())
            if (component != null && component == expected) return true
        }
        return false
    }
}
