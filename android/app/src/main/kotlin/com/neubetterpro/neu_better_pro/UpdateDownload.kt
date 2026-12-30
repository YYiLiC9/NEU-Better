package com.neubetterpro.neu_better_pro

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class UpdateValidationException(val code: String, message: String) : IllegalArgumentException(message)

private class SlowDownloadException(message: String) : IOException(message)

internal data class UpdateDownload(
    val version: String,
    val build: Long,
    val size: Long,
    val sha256: String,
    val sources: List<String>,
) {
    fun encode() = JSONObject()
        .put("version", version).put("build", build).put("size", size)
        .put("sha256", sha256).put("sources", JSONArray(sources)).toString()

    fun directory(context: Context) = File(context.cacheDir, "neu_better_updates")
    fun apk(context: Context) = File(directory(context), "$sha256.apk")
    fun partial(context: Context) = File(directory(context), "$sha256.part")

    fun validate(context: Context, file: File) {
        require(file.length() == size) { "安装包大小不匹配" }
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                check(!Thread.currentThread().isInterrupted) { "下载已暂停" }
                val count = input.read(buffer)
                if (count == -1) break
                digest.update(buffer, 0, count)
            }
        }
        val hash = digest.digest().joinToString("") { "%02x".format(it) }
        require(hash.equals(sha256, ignoreCase = true)) { "安装包摘要不匹配" }

        val manager = context.packageManager
        @Suppress("DEPRECATION")
        val flags = if (Build.VERSION.SDK_INT >= 28) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        @Suppress("DEPRECATION")
        val installed = manager.getPackageInfo(context.packageName, flags)
        @Suppress("DEPRECATION")
        val archive = manager.getPackageArchiveInfo(file.path, flags)
            ?: error("无法读取 APK")
        if (archive.packageName != installed.packageName) {
            throw UpdateValidationException("package_mismatch", "安装包应用标识不匹配")
        }
        if (archive.buildNumber() <= installed.buildNumber()) {
            throw UpdateValidationException(
                "version_too_low",
                "安装包版本号(${archive.buildNumber()})不高于当前版本(${installed.buildNumber()})",
            )
        }
        if (build > 0) {
            require(archive.buildNumber() == build) { "安装包构建号(${archive.buildNumber()})与预期($build)不一致" }
        }
        require(archive.versionName == version) {
            "安装包版本名(${archive.versionName})与目标版本($version)不一致"
        }
        val installedSigners = installed.signers()
        if (installedSigners.isEmpty() || archive.signers() != installedSigners) {
            throw UpdateValidationException("signature_mismatch", "安装包签名和已安装应用不匹配")
        }
    }

    @Suppress("DEPRECATION")
    private fun PackageInfo.buildNumber() =
        if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun PackageInfo.signers() =
        if (Build.VERSION.SDK_INT >= 28) signingInfo?.apkContentsSigners.orEmpty().toSet()
        else signatures.orEmpty().toSet()

    companion object {
        fun read(value: String): UpdateDownload {
            val json = JSONObject(value)
            val sources = json.getJSONArray("sources")
            return UpdateDownload(
                json.getString("version"), json.getLong("build"), json.getLong("size"),
                json.getString("sha256"), List(sources.length(), sources::getString),
            ).also {
                require(it.version.matches(Regex("\\d+\\.\\d+\\.\\d+"))) { "更新版本号格式不正确：${it.version}" }
                require(it.build >= 0 && it.size > 0 && it.sha256.matches(Regex("[0-9a-f]{64}"))) {
                    "更新包信息不完整（大小或哈希无效）"
                }
                require(it.sources.isNotEmpty() && it.sources.all { source ->
                    URL(source).protocol == "https"
                }) { "更新下载地址无效（必须使用 HTTPS）" }
            }
        }
    }
}

internal object AndroidUpdate {
    const val CHANNEL = "neu_better_app_update"
    const val NOTIFICATION_ID = 4203
    const val EXTRA_INSTALL_TOKEN = "neu_better_update_install_token"
    val active = AtomicBoolean(false)

    private fun store(context: Context) =
        context.getSharedPreferences("app_update", Context.MODE_PRIVATE)

    private val lock = Any()

    fun task(context: Context) = store(context).getString("task", null)?.let {
        runCatching { UpdateDownload.read(it) }.getOrNull()
    }

    fun start(context: Context, job: UpdateDownload, automatic: Boolean) {
        synchronized(lock) {
            val current = task(context)
            val prefs = store(context)
            if (active.get() && prefs.getString("state", null) == "downloading") {
                if (current?.sha256 == job.sha256) return
                throw IllegalStateException("已有其他版本的更新正在下载，请稍候")
            }
            try {
                if (current != null && current.sha256 != job.sha256) {
                    current.apk(context).delete()
                    current.partial(context).delete()
                    File(current.directory(context), "resume.json").delete()
                }
                check(prefs.edit().putString("task", job.encode())
                    .putString("state", "downloading").remove("error").remove("errorCode")
                    .putString("notificationToken", UUID.randomUUID().toString())
                    .putBoolean("auto", automatic).commit())
                active.set(true)
                ContextCompat.startForegroundService(
                    context, Intent(context, UpdateDownloadService::class.java),
                )
            } catch (error: Exception) {
                active.set(false)
                finish(context, error.message ?: "无法启动后台下载")
                throw error
            }
        }
    }

    fun finish(context: Context, error: String?, errorCode: String? = null) {
        val editor = store(context).edit()
            .putString("state", if (error == null) "ready" else "failed")
            .putString("error", error)
        if (errorCode != null) editor.putString("errorCode", errorCode)
        else editor.remove("errorCode")
        if (error != null && errorCode != null) editor.putBoolean("auto", false)
        editor.commit()
    }

    @Suppress("DEPRECATION")
    private fun isUpgradeArchive(context: Context, job: UpdateDownload): Boolean = runCatching {
        val manager = context.packageManager
        val installed = manager.getPackageInfo(context.packageName, 0)
        val archive = manager.getPackageArchiveInfo(job.apk(context).path, 0) ?: return false
        val currentBuild =
            if (Build.VERSION.SDK_INT >= 28) installed.longVersionCode else installed.versionCode.toLong()
        val archiveBuild =
            if (Build.VERSION.SDK_INT >= 28) archive.longVersionCode else archive.versionCode.toLong()
        archiveBuild > currentBuild
    }.getOrDefault(false)

    private fun sweepOrphanArchives(context: Context, keepNames: Set<String>) {
        val dir = File(context.cacheDir, "neu_better_updates")
        runCatching {
            dir.listFiles()?.forEach { file ->
                if ((file.extension == "apk" || file.extension == "part") &&
                    file.name !in keepNames
                ) {
                    runCatching { file.delete() }
                }
            }
        }
    }

    fun status(context: Context): Map<String, Any?> {
        val job = task(context)
        if (job == null) {
            sweepOrphanArchives(context, emptySet())
            return emptyMap()
        }
        val store = store(context)
        val contextState = store.getString("state", null)
        val state = when {
            contextState == "ready" && job.apk(context).length() == job.size -> "ready"
            contextState == "downloading" && active.get() -> "downloading"
            else -> "failed"
        }
        if (state == "ready" && !isUpgradeArchive(context, job)) {
            // 已下载包不高于当前已装版本（如覆盖安装后残留的旧任务）：清掉任务与缓存包，避免重复提示且卡住后续检查更新。
            store.edit().remove("task").remove("state").putBoolean("auto", false).commit()
            sweepOrphanArchives(context, emptySet())
            return emptyMap()
        }
        sweepOrphanArchives(
            context,
            setOf(job.apk(context).name, job.partial(context).name),
        )
        return mapOf(
            "state" to state, "version" to job.version, "size" to job.size,
            "received" to if (state == "ready") job.size else job.partial(context).length(),
            "error" to if (state == "failed") store.getString("error", null)
                .let { it ?: "下载已暂停，可在应用内重试" } else null,
            "errorCode" to if (state == "failed") store.getString("errorCode", null) else null,
            "auto" to (state == "ready" && store.getBoolean("auto", false)),
        )
    }

    fun claimInstall(context: Context, automatic: Boolean): UpdateDownload? {
        val store = store(context)
        if (store.getString("state", null) != "ready") return null
        if (automatic) {
            if (!store.getBoolean("auto", false)) return null
            val last = store.getLong("lastAutoInstallAt", 0L)
            if (System.currentTimeMillis() - last < 60_000L) return null
        }
        return task(context)
    }

    fun markInstallLaunched(context: Context) {
        store(context).edit()
            .putBoolean("auto", false)
            .putLong("lastAutoInstallAt", System.currentTimeMillis())
            .commit()
    }

    fun dismissNotification(context: Context) {
        context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
    }

    fun deferInstall(context: Context, automatic: Boolean) {
        store(context).edit().putBoolean("auto", automatic).commit()
    }

    fun notificationToken(context: Context) = store(context).getString("notificationToken", null)

    fun handleNotificationTap(context: Context, intent: Intent): Boolean {
        val token = intent.getStringExtra(EXTRA_INSTALL_TOKEN) ?: return false
        intent.removeExtra(EXTRA_INSTALL_TOKEN)
        val store = store(context)
        if (store.getString("state", null) != "ready" || token != notificationToken(context)) {
            return false
        }
        return store.edit().putBoolean("auto", true).commit()
    }
}

class UpdateDownloadService : Service() {
    private val executor = Executors.newSingleThreadExecutor()
    @Volatile private var busy = false
    private var lastProgress = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (busy) return START_REDELIVER_INTENT
        busy = true
        val job = AndroidUpdate.task(this)
        createChannel()
        val initial = notification("正在下载更新", job?.version, 0)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(AndroidUpdate.NOTIFICATION_ID, initial, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(AndroidUpdate.NOTIFICATION_ID, initial)
        }
        if (job == null) {
            busy = false
            AndroidUpdate.active.set(false)
            stopSelf()
            return START_NOT_STICKY
        }
        AndroidUpdate.active.set(true)
        executor.execute {
            val error = runCatching { download(job) }.exceptionOrNull()
            if (!Thread.currentThread().isInterrupted) {
                AndroidUpdate.finish(
                    this,
                    error?.message,
                    (error as? UpdateValidationException)?.code,
                )
                AndroidUpdate.active.set(false)
                busy = false
                detachNotification()
                post(notification(
                    if (error == null) "下载完成，点击安装" else "更新下载未完成，点击查看",
                    job.version,
                    null,
                    offerInstall = error == null,
                ))
                stopSelf()
            } else {
                AndroidUpdate.active.set(false)
                busy = false
            }
        }
        return START_REDELIVER_INTENT
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        AndroidUpdate.active.set(false)
        busy = false
        executor.shutdownNow()
        AndroidUpdate.finish(this, "下载已暂停，可在应用内重试")
        stopSelf()
    }

    override fun onDestroy() {
        executor.shutdownNow()
        AndroidUpdate.active.set(false)
        super.onDestroy()
    }

    private fun detachNotification() {
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_DETACH)
        else {
            @Suppress("DEPRECATION")
            stopForeground(false)
        }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(AndroidUpdate.CHANNEL, "应用更新", NotificationManager.IMPORTANCE_LOW),
            )
        }
    }

    private fun notification(
        title: String, version: String?, progress: Int?, offerInstall: Boolean = false,
    ): Notification {
        val open = Intent(this, MainActivity::class.java).addFlags(
            Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP,
        )
        if (offerInstall) open.putExtra(AndroidUpdate.EXTRA_INSTALL_TOKEN, AndroidUpdate.notificationToken(this))
        val tap = PendingIntent.getActivity(
            this, AndroidUpdate.NOTIFICATION_ID, open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(this, AndroidUpdate.CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOnlyAlertOnce(true)
            .setOngoing(progress != null)
            .setContentTitle(title)
            .setContentText(version?.let { "NEU Better $it" })
            .setContentIntent(tap)
            .apply { if (progress != null) setProgress(100, progress, false) }
            .build()
    }

    private fun post(notification: Notification) {
        getSystemService(NotificationManager::class.java).notify(AndroidUpdate.NOTIFICATION_ID, notification)
    }

    private fun download(job: UpdateDownload) {
        val directory = job.directory(this)
        directory.mkdirs()
        val apk = job.apk(this)
        if (apk.exists()) {
            if (runCatching { job.validate(this, apk) }.isSuccess) return
            apk.delete()
        }
        val partial = job.partial(this)
        var failure: Exception? = null
        for (source in job.sources) {
            try {
                if (partial.length() > job.size) partial.delete()
                if (partial.length() < job.size) downloadFrom(job, source, partial)
                check(partial.renameTo(apk)) { "无法保存更新包" }
                try {
                    job.validate(this, apk)
                } catch (error: Exception) {
                    apk.delete()
                    throw error
                }
                return
            } catch (error: Exception) {
                if (Thread.currentThread().isInterrupted) throw error
                if (error is UpdateValidationException) {
                    apk.delete()
                    partial.delete()
                    throw error
                }
                if (partial.length() >= job.size) partial.delete()
                failure = error
            }
        }
        throw failure ?: IOException("没有可用下载源")
    }

    private fun downloadFrom(job: UpdateDownload, source: String, partial: File) {
        var offset = partial.length()
        repeat(2) {
            val conn = URL(source).openConnection() as HttpURLConnection
            try {
                conn.connectTimeout = 10_000
                conn.readTimeout = 20_000
                conn.setRequestProperty("Accept-Encoding", "identity")
                conn.setRequestProperty("User-Agent", "NEU-Better-Updater")
                if (offset > 0) {
                    conn.setRequestProperty("Range", "bytes=$offset-")
                }
                val code = conn.responseCode
                require(conn.url.protocol == "https") { "不支持的下载重定向" }
                if (code == 416 || (code == 206 && (offset == 0L ||
                        conn.getHeaderField("Content-Range") != "bytes $offset-${job.size - 1}/${job.size}"))) {
                    if (offset == 0L) error("服务器返回错误的下载范围")
                    offset = 0
                    partial.delete()
                    return@repeat
                }
                // 部分镜像 CDN 不支持 Range，会忽略 Range 头返回 200 全量包；清零 offset 从头覆盖写入以兼容。
                if (code == 200) offset = 0
                else if (code != 206) throw IOException("HTTP $code")
                val length = conn.getHeaderField("Content-Length")?.toLongOrNull()
                require(length == null || length == job.size - offset) { "更新包大小不匹配" }
                conn.inputStream.use { input ->
                    FileOutputStream(partial, offset > 0).use { output ->
                        val buffer = ByteArray(128 * 1024)
                        var received = offset
                        val streamStartedAt = SystemClock.elapsedRealtime()
                        var windowStartAt = streamStartedAt
                        var windowStartReceived = received
                        while (true) {
                            check(!Thread.currentThread().isInterrupted) { "下载已暂停" }
                            val count = input.read(buffer)
                            if (count == -1) break
                            received += count
                            require(received <= job.size) { "更新包超出预期大小" }
                            output.write(buffer, 0, count)
                            val now = SystemClock.elapsedRealtime()
                            // 8 秒启动宽限期后，每 8 秒滑窗检查平均速度，低于 200 KB/s 自动换源续传。
                            val windowElapsed = now - windowStartAt
                            if (now - streamStartedAt >= 8000 && windowElapsed >= 8000) {
                                val speedBps = (received - windowStartReceived) * 1000L / windowElapsed
                                if (speedBps < 200L * 1024L) {
                                    throw SlowDownloadException("下载速度过慢，自动切换下载源")
                                }
                                windowStartAt = now
                                windowStartReceived = received
                            }
                            if (now - lastProgress >= 300) {
                                lastProgress = now
                                post(notification("正在下载更新", job.version,
                                    (received * 100 / job.size).toInt()))
                            }
                        }
                        require(received == job.size) { "更新包下载不完整" }
                    }
                }
                return
            } finally {
                conn.disconnect()
            }
        }
        error("无法恢复下载")
    }
}
