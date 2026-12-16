package com.friendsheet.journal

import android.content.Context
import android.os.Build
import android.view.accessibility.AccessibilityManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * "Czas na działanie" (Time to take action) in the accessibility settings: how long something with a button stays on
 * the screen — the bar with "Cofnij" after a deletion (ISSUE-010; vault 05_DESIGN/spotkanie.md #P8). Taken from
 * Grobing's ExternalLinks.kt (`recommendedTimeout`). Reads a setting only; no permission.
 */
class AccessibilityTime(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "recommendedTimeout" -> result.success(
                recommendedTimeout(call.argument<Int>("ms") ?: 0, call.argument<Boolean>("controls") ?: true),
            )
            else -> result.notImplemented()
        }
    }

    /**
     * At least [ms], longer when the setting asks for more (`AccessibilityManager.getRecommendedTimeoutMillis`, Android
     * 10+). [controls] — something to press, as the bar with "Cofnij"; without — text to read. Below Android 10 — [ms].
     */
    private fun recommendedTimeout(ms: Int, controls: Boolean): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return ms
        val manager = context.getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager ?: return ms
        val content = if (controls) {
            AccessibilityManager.FLAG_CONTENT_CONTROLS or AccessibilityManager.FLAG_CONTENT_TEXT
        } else {
            AccessibilityManager.FLAG_CONTENT_ICONS or AccessibilityManager.FLAG_CONTENT_TEXT
        }
        return manager.getRecommendedTimeoutMillis(ms, content)
    }

    companion object {
        const val CHANNEL = "com.friendsheet.journal/accessibility"
    }
}
