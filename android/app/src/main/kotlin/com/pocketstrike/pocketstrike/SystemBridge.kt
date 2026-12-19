package com.pocketstrike.pocketstrike

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.AlarmClock
import android.provider.CalendarContract
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/**
 * Native handlers for the phone-control tools on the
 * "com.pocketstrike.app/system" channel.
 *
 * MainActivity delegates unknown methods here. [handle] returns true when it
 * recognised and answered the call, false when the method is not one of ours.
 * Every launched intent is user-visible (dialer, SMS composer, calendar editor)
 * so the user always taps the final action. Nothing here dials, sends or
 * saves silently.
 */
class SystemBridge(private val activity: Activity) {

    private val a11y = AccessibilityBridge(activity)

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "getBattery" -> getBattery(result)
            "getNetwork" -> getNetwork(result)
            "getVolume" -> getVolume(result)
            "setVolume" -> setVolume(call, result)
            "setFlashlight" -> setFlashlight(call, result)
            "setAlarm" -> setAlarm(call, result)
            "setTimer" -> setTimer(call, result)
            "dial" -> dial(call, result)
            "composeSms" -> composeSms(call, result)
            "addCalendarEvent" -> addCalendarEvent(call, result)
            "openUrl" -> openUrl(call, result)
            "openSettingsPage" -> openSettingsPage(call, result)
            "permissionStatus" -> permissionStatus(result)
            "openAppSettings" -> openAppSettings(result)
            else -> return a11y.handle(call, result)
        }
        return true
    }

    private fun launch(intent: Intent, result: MethodChannel.Result) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            activity.startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("NOT_FOUND", e.localizedMessage ?: "No app can handle this action", null)
        }
    }

    // ---- Status -----------------------------------------------------------

    private fun getBattery(result: MethodChannel.Result) {
        val intent = activity.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        if (intent == null) {
            result.error("UNAVAILABLE", "Battery info unavailable", null)
            return
        }
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level < 0 || scale <= 0) {
            result.error("UNAVAILABLE", "Battery info unavailable", null)
            return
        }
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        result.success(
            mapOf(
                "percent" to (level * 100 / scale),
                "charging" to charging,
            )
        )
    }

    private fun getNetwork(result: MethodChannel.Result) {
        try {
            val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = cm.activeNetwork
            val caps = if (network == null) null else cm.getNetworkCapabilities(network)
            if (caps == null) {
                result.success(mapOf("connected" to false, "type" to "none", "validated" to false))
                return
            }
            val type = when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                else -> "other"
            }
            result.success(
                mapOf(
                    "connected" to true,
                    "type" to type,
                    "validated" to caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
                )
            )
        } catch (e: Exception) {
            result.error("UNAVAILABLE", e.localizedMessage ?: "Network info unavailable", null)
        }
    }

    // ---- Volume -----------------------------------------------------------

    private fun getVolume(result: MethodChannel.Result) {
        val am = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val level = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        val percent = if (max > 0) (level * 100.0 / max).roundToInt() else 0
        result.success(mapOf("percent" to percent, "level" to level, "max" to max))
    }

    private fun setVolume(call: MethodCall, result: MethodChannel.Result) {
        val requested = call.argument<Number>("percent")
        if (requested == null) {
            result.error("BAD_ARGS", "percent is required", null)
            return
        }
        val percent = requested.toInt().coerceIn(0, 100)
        val am = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val index = (percent / 100.0 * max).roundToInt().coerceIn(0, max)
        try {
            am.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
            val now = if (max > 0) (am.getStreamVolume(AudioManager.STREAM_MUSIC) * 100.0 / max).roundToInt() else 0
            result.success(now)
        } catch (e: SecurityException) {
            result.error("UNAVAILABLE", e.localizedMessage ?: "Volume change not allowed", null)
        }
    }

    // ---- Flashlight -------------------------------------------------------

    private fun setFlashlight(call: MethodCall, result: MethodChannel.Result) {
        val on = call.argument<Boolean>("on")
        if (on == null) {
            result.error("BAD_ARGS", "on is required", null)
            return
        }
        try {
            val cm = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val id = cm.cameraIdList.firstOrNull { cameraId ->
                cm.getCameraCharacteristics(cameraId)
                    .get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
            }
            if (id == null) {
                result.error("UNAVAILABLE", "This device has no flashlight", null)
                return
            }
            cm.setTorchMode(id, on)
            result.success(true)
        } catch (e: CameraAccessException) {
            result.error("UNAVAILABLE", e.localizedMessage ?: "Flashlight unavailable", null)
        } catch (e: Exception) {
            result.error("UNAVAILABLE", e.localizedMessage ?: "Flashlight unavailable", null)
        }
    }

    // ---- Alarm / timer ----------------------------------------------------

    private fun setAlarm(call: MethodCall, result: MethodChannel.Result) {
        val hour = call.argument<Number>("hour")?.toInt()
        val minute = call.argument<Number>("minute")?.toInt()
        if (hour == null || minute == null || hour !in 0..23 || minute !in 0..59) {
            result.error("BAD_ARGS", "hour must be 0-23 and minute 0-59", null)
            return
        }
        val label = call.argument<String>("label").orEmpty()
        val intent = Intent(AlarmClock.ACTION_SET_ALARM)
            .putExtra(AlarmClock.EXTRA_HOUR, hour)
            .putExtra(AlarmClock.EXTRA_MINUTES, minute)
            .putExtra(AlarmClock.EXTRA_MESSAGE, label)
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
        launch(intent, result)
    }

    private fun setTimer(call: MethodCall, result: MethodChannel.Result) {
        val seconds = call.argument<Number>("seconds")?.toInt()
        if (seconds == null || seconds < 1 || seconds > 86400) {
            result.error("BAD_ARGS", "seconds must be 1-86400", null)
            return
        }
        val label = call.argument<String>("label").orEmpty()
        val intent = Intent(AlarmClock.ACTION_SET_TIMER)
            .putExtra(AlarmClock.EXTRA_LENGTH, seconds)
            .putExtra(AlarmClock.EXTRA_MESSAGE, label)
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
        launch(intent, result)
    }

    // ---- Calls, SMS, calendar, links -------------------------------------

    private fun dial(call: MethodCall, result: MethodChannel.Result) {
        val number = call.argument<String>("number").orEmpty().trim()
        if (number.isEmpty()) {
            result.error("BAD_ARGS", "number is required", null)
            return
        }
        // ACTION_DIAL only opens the dialer; the user presses call.
        launch(Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + Uri.encode(number))), result)
    }

    private fun composeSms(call: MethodCall, result: MethodChannel.Result) {
        val number = call.argument<String>("number").orEmpty().trim()
        val body = call.argument<String>("body").orEmpty()
        if (number.isEmpty()) {
            result.error("BAD_ARGS", "number is required", null)
            return
        }
        // ACTION_SENDTO opens the composer prefilled; the user presses send.
        val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:" + Uri.encode(number)))
            .putExtra("sms_body", body)
        launch(intent, result)
    }

    private fun addCalendarEvent(call: MethodCall, result: MethodChannel.Result) {
        val title = call.argument<String>("title").orEmpty().trim()
        val start = call.argument<Number>("startMillis")?.toLong()
        val end = call.argument<Number>("endMillis")?.toLong()
        if (title.isEmpty() || start == null || end == null || end < start) {
            result.error("BAD_ARGS", "title, startMillis and endMillis are required", null)
            return
        }
        val intent = Intent(Intent.ACTION_INSERT)
            .setData(CalendarContract.Events.CONTENT_URI)
            .putExtra(CalendarContract.Events.TITLE, title)
            .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, start)
            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, end)
        call.argument<String>("location")?.takeIf { it.isNotBlank() }
            ?.let { intent.putExtra(CalendarContract.Events.EVENT_LOCATION, it) }
        call.argument<String>("description")?.takeIf { it.isNotBlank() }
            ?.let { intent.putExtra(CalendarContract.Events.DESCRIPTION, it) }
        launch(intent, result)
    }

    private fun openUrl(call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url").orEmpty().trim()
        val uri = try { Uri.parse(url) } catch (e: Exception) { null }
        val scheme = uri?.scheme?.lowercase()
        if (uri == null || (scheme != "http" && scheme != "https") || uri.host.isNullOrEmpty()) {
            result.error("BAD_ARGS", "Only http and https links are allowed", null)
            return
        }
        launch(Intent(Intent.ACTION_VIEW, uri), result)
    }

    // ---- Settings pages ---------------------------------------------------

    private fun openSettingsPage(call: MethodCall, result: MethodChannel.Result) {
        val intent = when (call.argument<String>("page")) {
            "wifi" -> Intent(Settings.ACTION_WIFI_SETTINGS)
            "bluetooth" -> Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
            "display" -> Intent(Settings.ACTION_DISPLAY_SETTINGS)
            "sound" -> Intent(Settings.ACTION_SOUND_SETTINGS)
            "battery" -> Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)
            "battery_exempt" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                .setData(Uri.parse("package:" + activity.packageName))
            "location" -> Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
            "accessibility" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            "notifications" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
            "app_details" -> appDetailsIntent()
            else -> {
                result.error("BAD_ARGS", "Unknown settings page", null)
                return
            }
        }
        launch(intent, result)
    }

    private fun appDetailsIntent(): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.parse("package:" + activity.packageName))

    private fun openAppSettings(result: MethodChannel.Result) {
        launch(appDetailsIntent(), result)
    }

    // ---- Permission status ------------------------------------------------

    private fun permissionStatus(result: MethodChannel.Result) {
        fun runtime(permission: String): String =
            if (ContextCompat.checkSelfPermission(activity, permission) ==
                PackageManager.PERMISSION_GRANTED
            ) "granted" else "denied"

        val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        val status = mutableMapOf<String, String>()
        status["contacts"] = runtime(Manifest.permission.READ_CONTACTS)
        status["notifications"] =
            if (Build.VERSION.SDK_INT >= 33) runtime(Manifest.permission.POST_NOTIFICATIONS)
            else "not_required"
        status["allFilesAccess"] =
            if (Build.VERSION.SDK_INT >= 30) {
                if (Environment.isExternalStorageManager()) "granted" else "denied"
            } else "not_required"
        status["batteryOptimizationExempt"] =
            if (pm.isIgnoringBatteryOptimizations(activity.packageName)) "granted" else "denied"
        status["accessibilityService"] =
            if (PocketStrikeAccessibilityService.instance != null) "granted" else "denied"
        result.success(status)
    }
}
