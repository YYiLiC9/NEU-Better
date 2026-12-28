package com.neubetterpro.neu_better_pro

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Manages notification channels, runtime permission, heads-up alerts, external browser opening,
 * background polling setup, and notification deep-link routing over `neu_better/notifications`.
 */
class NotificationBridge(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var pendingOpenDorm = false
    private var pendingOpenTab = -1
    private var pendingOpenMail = false
    private var pendingPayResult: MethodChannel.Result? = null

    fun ensureChannels() {
        ensureElectricityAlertChannel()
        ensurePluginNotifyChannel()
    }

    fun requestPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || hasNotificationPermission()) {
            return
        }
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            PERMISSION_REQUEST_CODE,
        )
    }

    fun handleLaunchIntent(intent: Intent?) {
        if (intent == null) return
        val tab = intent.getIntExtra(EXTRA_OPEN_TAB, -1)
        if (tab >= 0) {
            pendingOpenTab = tab
            intent.removeExtra(EXTRA_OPEN_TAB)
            Log.d(LOG_TAG, "handleLaunchIntent openTab -> pending $tab (cold start)")
        }
        if (intent.getBooleanExtra(EXTRA_OPEN_DORM, false)) {
            pendingOpenDorm = true
            intent.removeExtra(EXTRA_OPEN_DORM)
            Log.d(LOG_TAG, "handleLaunchIntent openDorm -> mark pending (cold start)")
        }
        if (intent.getBooleanExtra(EXTRA_OPEN_MAIL, false)) {
            pendingOpenMail = true
            intent.removeExtra(EXTRA_OPEN_MAIL)
            Log.d(LOG_TAG, "handleLaunchIntent openMail -> mark pending (cold start)")
        }
    }

    fun handleNewIntent(intent: Intent) {
        val tab = intent.getIntExtra(EXTRA_OPEN_TAB, -1)
        if (tab >= 0) {
            intent.removeExtra(EXTRA_OPEN_TAB)
            val ch = channel
            if (ch != null) {
                ch.invokeMethod("openTab", tab)
            } else {
                pendingOpenTab = tab
            }
        }
        if (intent.getBooleanExtra(EXTRA_OPEN_DORM, false)) {
            intent.removeExtra(EXTRA_OPEN_DORM)
            val ch = channel
            if (ch != null) {
                ch.invokeMethod("openDorm", null)
            } else {
                pendingOpenDorm = true
            }
        }
        if (intent.getBooleanExtra(EXTRA_OPEN_MAIL, false)) {
            intent.removeExtra(EXTRA_OPEN_MAIL)
            val ch = channel
            if (ch != null) {
                ch.invokeMethod("openMail", null)
            } else {
                pendingOpenMail = true
            }
        }
    }

    fun register(messenger: BinaryMessenger) {
        val ch = MethodChannel(messenger, CHANNEL_NAME)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "showElectricityAlert" -> {
                    val title = call.argument<String>("title") ?: "寝室电量不足"
                    val body = call.argument<String>("body") ?: ""
                    try {
                        showElectricityAlert(title, body)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("show_failed", error.message, null)
                    }
                }
                "getPendingOpenDorm" -> {
                    val pending = pendingOpenDorm
                    pendingOpenDorm = false
                    result.success(pending)
                }
                "getPendingOpenTab" -> {
                    val tab = pendingOpenTab
                    pendingOpenTab = -1
                    result.success(tab)
                }
                "getPendingOpenMail" -> {
                    val pending = pendingOpenMail
                    pendingOpenMail = false
                    result.success(pending)
                }
                "openUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    try {
                        if (url.isNotEmpty()) {
                            val intent = if (url.startsWith("intent:", ignoreCase = true)) {
                                Intent.parseUri(url, Intent.URI_INTENT_SCHEME).apply {
                                    addCategory(Intent.CATEGORY_BROWSABLE)
                                    component = null
                                    selector = null
                                }
                            } else {
                                Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            }
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            try {
                                activity.startActivity(intent)
                            } catch (notFound: Exception) {
                                val fallback = if (url.startsWith("intent:", ignoreCase = true)) {
                                    intent.getStringExtra("browser_fallback_url")
                                } else {
                                    null
                                }
                                if (!fallback.isNullOrEmpty()) {
                                    val fbIntent = Intent(Intent.ACTION_VIEW, Uri.parse(fallback))
                                    fbIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    activity.startActivity(fbIntent)
                                } else {
                                    throw notFound
                                }
                            }
                        }
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("open_url_failed", error.message, null)
                    }
                }
                "openPaymentWebView" -> {
                    val url = call.argument<String>("url")?.trim().orEmpty()
                    if (url.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        pendingPayResult?.success(false)
                        pendingPayResult = result
                        val intent = Intent(activity, ShuttleBusPayActivity::class.java).apply {
                            putExtra(ShuttleBusPayActivity.EXTRA_URL, url)
                            call.argument<Number>("bgColor")?.toInt()?.let {
                                putExtra(ShuttleBusPayActivity.EXTRA_BG_COLOR, it)
                            }
                            call.argument<Number>("surfaceColor")?.toInt()?.let {
                                putExtra(ShuttleBusPayActivity.EXTRA_SURFACE_COLOR, it)
                            }
                            call.argument<Number>("inkColor")?.toInt()?.let {
                                putExtra(ShuttleBusPayActivity.EXTRA_INK_COLOR, it)
                            }
                            call.argument<Number>("accentColor")?.toInt()?.let {
                                putExtra(ShuttleBusPayActivity.EXTRA_ACCENT_COLOR, it)
                            }
                            putExtra(
                                ShuttleBusPayActivity.EXTRA_IS_DARK,
                                call.argument<Boolean>("isDark") ?: false,
                            )
                        }
                        @Suppress("DEPRECATION")
                        activity.startActivityForResult(intent, REQUEST_CODE_SHUTTLE_PAY)
                    } catch (error: Exception) {
                        pendingPayResult = null
                        result.error("open_pay_failed", error.message, null)
                    }
                }
                "showPluginNotification" -> {
                    val title = call.argument<String>("title") ?: "通知"
                    val body = call.argument<String>("body") ?: ""
                    val route = call.argument<String>("route")
                    try {
                        showPluginNotification(title, body, route)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("show_failed", error.message, null)
                    }
                }
                "setBackgroundNotify" -> {
                    val cookie = call.argument<String>("cookie") ?: ""
                    val last = call.argument<Int>("last") ?: 0
                    try {
                        if (cookie.isEmpty()) {
                            NotifyPollPrefs.clearCookie(activity)
                            NotifyPollScheduler.cancel(activity)
                        } else {
                            NotifyPollPrefs.save(activity, true, cookie, last)
                            NotifyPollScheduler.schedule(activity)
                        }
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("bg_notify_failed", error.message, null)
                    }
                }
                "disableBackgroundNotify" -> {
                    try {
                        NotifyPollPrefs.clearCookie(activity)
                        NotifyPollScheduler.cancel(activity)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("bg_notify_failed", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int) {
        if (requestCode != REQUEST_CODE_SHUTTLE_PAY) return
        val callback = pendingPayResult ?: return
        pendingPayResult = null
        callback.success(resultCode == Activity.RESULT_OK)
    }

    fun close() {
        pendingPayResult?.success(false)
        pendingPayResult = null
        channel = null
    }

    private fun ensureElectricityAlertChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(ALERT_CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            ALERT_CHANNEL_ID,
            "用电提醒",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "寝室电量低于提醒线时的悬浮提醒"
            enableLights(true)
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 400, 200, 400)
            setSound(
                Settings.System.DEFAULT_NOTIFICATION_URI,
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .build(),
            )
        }
        manager.createNotificationChannel(channel)
    }

    private fun ensurePluginNotifyChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(PLUGIN_CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            PLUGIN_CHANNEL_ID,
            "应用通知",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "校园通知、新邮件与插件消息的悬浮提醒"
            enableLights(true)
            enableVibration(true)
            setSound(
                Settings.System.DEFAULT_NOTIFICATION_URI,
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .build(),
            )
        }
        manager.createNotificationChannel(channel)
    }

    private fun showPluginNotification(title: String, body: String, route: String? = null) {
        ensurePluginNotifyChannel()
        if (!hasNotificationPermission()) return
        val builder = NotificationCompat.Builder(activity, PLUGIN_CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setSmallIcon(R.mipmap.ic_launcher)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setSilent(false)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
        if (route == "mail") {
            builder.setContentIntent(buildOpenPendingIntent(EXTRA_OPEN_MAIL, REQUEST_CODE_OPEN_MAIL))
        }
        NotificationManagerCompat.from(activity).notify(PLUGIN_NOTIFICATION_ID, builder.build())
    }

    private fun showElectricityAlert(title: String, body: String) {
        ensureElectricityAlertChannel()
        if (!hasNotificationPermission()) return
        val builder = NotificationCompat.Builder(activity, ALERT_CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setSmallIcon(R.mipmap.ic_launcher)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setSilent(false)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(buildOpenPendingIntent(EXTRA_OPEN_DORM, REQUEST_CODE_OPEN_DORM))
        NotificationManagerCompat.from(activity).notify(ALERT_NOTIFICATION_ID, builder.build())
    }

    private fun buildOpenPendingIntent(extraKey: String, requestCode: Int): PendingIntent {
        val launchIntent = Intent(activity, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(extraKey, true)
        }
        return PendingIntent.getActivity(
            activity,
            requestCode,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    companion object {
        const val CHANNEL_NAME = "neu_better/notifications"
        const val EXTRA_OPEN_TAB = "openTab"
        private const val PERMISSION_REQUEST_CODE = 4201
        private const val REQUEST_CODE_SHUTTLE_PAY = 4202
        private const val ALERT_CHANNEL_ID = "electricity_alert_v2"
        private const val PLUGIN_CHANNEL_ID = "plugin_notify_v1"
        private const val ALERT_NOTIFICATION_ID = 0xE1EC
        private const val PLUGIN_NOTIFICATION_ID = 0xE1ED
        private const val EXTRA_OPEN_DORM = "openDorm"
        private const val EXTRA_OPEN_MAIL = "openMail"
        private const val REQUEST_CODE_OPEN_DORM = 0x0D0E
        private const val REQUEST_CODE_OPEN_MAIL = 0x0D0F
        private const val LOG_TAG = "NEUNotify"
    }
}
