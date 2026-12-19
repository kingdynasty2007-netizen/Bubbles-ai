package com.pocketstrike.pocketstrike

import android.app.Activity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Channel methods for screen reading and control. Every answer is a map with
 * "ok" (true or false) and either the data or an "error" message, so the Dart
 * side never has to guess what happened.
 */
class AccessibilityBridge(private val activity: Activity) {

    private val notRunning =
        "The Accessibility service is not running. Turn it on in Settings > " +
            "Accessibility > PocketStrike. On Android 13 or newer, if the switch is " +
            "greyed out, open the app's App info, tap the menu (three dots) and " +
            "choose Allow restricted settings."

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "a11yStatus" -> result.success(
                mapOf(
                    "enabled" to PocketStrikeAccessibilityService.isEnabledInSettings(activity),
                    "connected" to (PocketStrikeAccessibilityService.instance != null)
                )
            )
            "a11yReadScreen" -> withService(result) { it.readScreen() }
            "a11yScreenInfo" -> withService(result) { it.screenInfo() }
            "a11yForget" -> withService(result) { it.forget() }
            "a11yTap" -> {
                val index = call.argument<Int>("element")
                if (index == null) badArgs(result) else withService(result) { it.tap(index) }
            }
            "a11yType" -> {
                val text = call.argument<String>("text")
                val index = call.argument<Int>("element")
                val append = call.argument<Boolean>("append") ?: false
                if (text == null) badArgs(result)
                else withService(result) { it.typeText(index, text, append) }
            }
            "a11yScroll" -> {
                val forward = call.argument<Boolean>("forward")
                val index = call.argument<Int>("element")
                if (forward == null) badArgs(result)
                else withService(result) { it.scroll(index, forward) }
            }
            "a11yPress" -> {
                val button = call.argument<String>("button")
                if (button == null) badArgs(result) else withService(result) { it.press(button) }
            }
            else -> return false
        }
        return true
    }

    private fun badArgs(result: MethodChannel.Result) {
        result.success(mapOf("ok" to false, "error" to "Missing or invalid arguments."))
    }

    private fun withService(
        result: MethodChannel.Result,
        block: (PocketStrikeAccessibilityService) -> Map<String, Any?>
    ) {
        val service = PocketStrikeAccessibilityService.instance
        if (service == null) {
            result.success(mapOf("ok" to false, "error" to notRunning))
            return
        }
        try {
            result.success(block(service))
        } catch (e: Exception) {
            result.success(
                mapOf("ok" to false, "error" to (e.localizedMessage ?: "Unexpected accessibility error."))
            )
        }
    }
}
