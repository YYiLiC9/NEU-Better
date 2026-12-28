package com.neubetterpro.neu_better_pro

import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Thin coordinator delegating platform channels to focused bridge classes. */
class MainActivity : FlutterActivity() {
    private var campusWifi: CampusWifiChannel? = null
    private lateinit var notificationBridge: NotificationBridge
    private lateinit var updateBridge: UpdateInstallerBridge

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdgeWindow()
        if (!::notificationBridge.isInitialized) notificationBridge = NotificationBridge(this)
        if (!::updateBridge.isInitialized) updateBridge = UpdateInstallerBridge(this)
        notificationBridge.ensureChannels()
        notificationBridge.requestPermissionIfNeeded()
    }

    override fun onResume() {
        super.onResume()
        if (::updateBridge.isInitialized) updateBridge.setResumed(true)
    }

    override fun onPause() {
        if (::updateBridge.isInitialized) updateBridge.setResumed(false)
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        campusWifi = CampusWifiChannel(this, messenger)
        DynamicColorBridge(this).register(messenger)

        MethodChannel(messenger, STORAGE_CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppFilesDir" -> {
                    result.success(runCatching { filesDir.absolutePath }.getOrNull())
                }
                else -> result.notImplemented()
            }
        }

        if (!::notificationBridge.isInitialized) notificationBridge = NotificationBridge(this)
        if (!::updateBridge.isInitialized) updateBridge = UpdateInstallerBridge(this)

        AndroidUpdate.handleNotificationTap(this, intent)
        notificationBridge.handleLaunchIntent(intent)
        notificationBridge.register(messenger)
        updateBridge.register(messenger)
        AttachmentPublisher(this).register(messenger)

        MethodChannel(messenger, WIDGET_CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val payload = call.argument<String>("payload")
                    if (payload == null) {
                        result.error("bad_args", "payload is null", null)
                    } else {
                        TimetableWidgetData.store(this, payload)
                        WidgetUpdater.refreshAll(this)
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        campusWifi?.onPermissionResult(requestCode)
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (::notificationBridge.isInitialized) {
            notificationBridge.handleActivityResult(requestCode, resultCode)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (::updateBridge.isInitialized) updateBridge.handleNotificationTap(intent)
        if (::notificationBridge.isInitialized) notificationBridge.handleNewIntent(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        campusWifi?.close()
        campusWifi = null
        if (::notificationBridge.isInitialized) notificationBridge.close()
        if (::updateBridge.isInitialized) updateBridge.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun enableEdgeToEdgeWindow() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            window.navigationBarDividerColor = Color.TRANSPARENT
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
    }

    companion object {
        private const val WIDGET_CHANNEL_NAME = "neu_better/widget"
        private const val STORAGE_CHANNEL_NAME = "neu_better/storage"
        const val EXTRA_OPEN_TAB = NotificationBridge.EXTRA_OPEN_TAB
    }
}
