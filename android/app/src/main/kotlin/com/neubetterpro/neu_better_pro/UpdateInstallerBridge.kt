package com.neubetterpro.neu_better_pro

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File

/** Handles `neu_better/updater` channel: background download control, validation, and install intent. */
class UpdateInstallerBridge(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var openingInstaller = false
    private var resumed = false

    fun setResumed(value: Boolean) {
        resumed = value
    }

    fun register(messenger: BinaryMessenger) {
        val updates = MethodChannel(messenger, CHANNEL_NAME)
        channel = updates
        updates.setMethodCallHandler { call, result ->
            when (call.method) {
                "startUpdateDownload" -> {
                    try {
                        val args = call.arguments as Map<*, *>
                        val job = UpdateDownload.read(JSONObject(args).toString())
                        AndroidUpdate.start(activity, job, args["automatic"] == true)
                        result.success(null)
                    } catch (error: Exception) {
                        val code = (error as? UpdateValidationException)?.code ?: "download_failed"
                        result.error(code, error.message, null)
                    }
                }
                "updateDownloadStatus" -> result.success(AndroidUpdate.status(activity))
                "installUpdate" -> openVerifiedUpdate(call.argument<Boolean>("automatic") == true, result)
                "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "canInstallPackages" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        activity.packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }
                "setAutomaticInstall" -> {
                    AndroidUpdate.deferInstall(
                        activity,
                        call.argument<Boolean>("automatic") == true,
                    )
                    result.success(null)
                }
                "openInstallPermission" -> {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:${activity.packageName}"),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    try {
                        activity.startActivity(intent)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("open_permission_failed", error.message, null)
                    }
                }
                "openDownloadFolder" -> {
                    try {
                        openDownloadFolder()
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("open_folder_failed", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun handleNotificationTap(intent: Intent?) {
        if (intent != null && AndroidUpdate.handleNotificationTap(activity, intent)) {
            channel?.invokeMethod("updateNotificationTapped", null)
        }
    }

    fun close() {
        channel = null
    }

    private fun openVerifiedUpdate(automatic: Boolean, result: MethodChannel.Result) {
        if (openingInstaller || !resumed) {
            result.success("not_foreground")
            return
        }
        val job = AndroidUpdate.claimInstall(activity, automatic)
        if (job == null) {
            result.success("not_ready")
            return
        }
        openingInstaller = true
        Thread {
            val file = job.apk(activity)
            val verification = runCatching { job.validate(activity, file) }
            activity.runOnUiThread {
                try {
                    verification.getOrThrow()
                    if (!resumed || activity.isFinishing) {
                        AndroidUpdate.deferInstall(activity, automatic)
                        result.success("not_foreground")
                    } else {
                        val status = installApk(file)
                        if (status == "ok") {
                            AndroidUpdate.markInstallLaunched(activity)
                            AndroidUpdate.dismissNotification(activity)
                        } else {
                            // need_permission 等失败结果不保留 auto，避免用户点「稍后」后下次回前台被自动安装。
                            AndroidUpdate.deferInstall(activity, false)
                        }
                        result.success(status)
                    }
                } catch (error: Exception) {
                    if (verification.isFailure) {
                        val msg = error.message ?: "APK 校验失败"
                        val code = (error as? UpdateValidationException)?.code ?: "install_failed"
                        AndroidUpdate.finish(activity, msg, code)
                        result.error(code, msg, null)
                    } else {
                        result.error("install_failed", error.message, null)
                    }
                } finally {
                    openingInstaller = false
                }
            }
        }.start()
    }

    private fun installApk(file: File): String {
        require(file.exists() && file.length() > 0L) {
            "安装包不存在或为空"
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !activity.packageManager.canRequestPackageInstalls()
        ) {
            return "need_permission"
        }
        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
            clipData = ClipData.newRawUri("apk", uri)
        }
        try {
            activity.startActivity(intent)
        } catch (first: Exception) {
            Log.w(LOG_TAG, "ACTION_VIEW install failed, fallback INSTALL_PACKAGE: ${first.message}")
            val fallback = Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                data = uri
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                clipData = ClipData.newRawUri("apk", uri)
            }
            try {
                activity.startActivity(fallback)
            } catch (second: Exception) {
                throw IllegalStateException(
                    "无法调起系统安装器：${second.message ?: second.javaClass.simpleName}",
                )
            }
        }
        return "ok"
    }

    private fun openDownloadFolder() {
        val dir = File(activity.cacheDir, "neu_better_updates")
        if (!dir.exists()) dir.mkdirs()
        val folderUri = try {
            FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", dir)
        } catch (_: Exception) {
            null
        }
        val candidates = mutableListOf<Intent>()
        if (folderUri != null) {
            for (mime in listOf("resource/folder", "vnd.android.document/directory")) {
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(folderUri, mime)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    clipData = ClipData.newRawUri("folder", folderUri)
                }
                if (intent.resolveActivity(activity.packageManager) != null) {
                    candidates.add(intent)
                    break
                }
            }
        }
        val rootUri = Uri.parse("content://com.android.externalstorage.documents/root/primary")
        val rootIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(rootUri, "vnd.android.document/root")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (rootIntent.resolveActivity(activity.packageManager) != null) {
            candidates.add(rootIntent)
        }
        if (candidates.isNotEmpty()) {
            val chooser = Intent.createChooser(candidates.first(), "选择打开方式").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(chooser)
            return
        }
        Toast.makeText(activity, "下载位置：${dir.absolutePath}", Toast.LENGTH_LONG).show()
        try {
            activity.startActivity(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (_: Exception) {
            activity.startActivity(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${activity.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    companion object {
        const val CHANNEL_NAME = "neu_better/updater"
        private const val LOG_TAG = "NEUUpdate"
    }
}
