package com.uitopic.rumbo

import android.content.Context
import android.view.accessibility.AccessibilityManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Whether a screen reader such as TalkBack is in use (PR-326). Flutter only reports it once the reader has visited
 * its views, which is too late to keep the voice guidance silent, so the system is asked.
 */
class RumboScreenReader(context: Context, messenger: BinaryMessenger) {
    private val manager =
        context.applicationContext.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
    private val channel = MethodChannel(messenger, "com.uitopic.rumbo/screen_reader")
    private val touchExploration = AccessibilityManager.TouchExplorationStateChangeListener { notifyChange() }
    private val accessibility = AccessibilityManager.AccessibilityStateChangeListener { notifyChange() }

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "active") result.success(active()) else result.notImplemented()
        }
        manager.addTouchExplorationStateChangeListener(touchExploration)
        manager.addAccessibilityStateChangeListener(accessibility)
    }

    private fun active() = manager.isEnabled && manager.isTouchExplorationEnabled

    private fun notifyChange() = channel.invokeMethod("changed", active())

    fun dispose() {
        manager.removeTouchExplorationStateChangeListener(touchExploration)
        manager.removeAccessibilityStateChangeListener(accessibility)
        channel.setMethodCallHandler(null)
    }
}
