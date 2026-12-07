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
        require(hash == sha256) { "安装包摘要不匹配" }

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
        require(archive.packageName == installed.packageName &&
            archive.buildNumber() == build && archive.buildNumber() > installed.buildNumber()) {
            "安装包的应用标识或版本不兼容"
        }
        val installedSigners = installed.signers()
        require(installedSigners.isNotEmpty() && archive.signers() == installedSigners) {
            "安装包签名和已安装应用不匹配"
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
                require(it.version.matches(Regex("\\d+\\.\\d+\\.\\d+")))
                require(it.build > 0 && it.size > 0 && it.sha256.matches(Regex("[0-9a-f]{64}")))
                require(it.sources.isNotEmpty() && it.sources.all { source ->
                    URL(source).protocol == "https"
                })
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

    fun task(context: Context) = store(context).getString("task", null)?.let {
        runCatching { UpdateDownload.read(it) }.getOrNull()
    }

    fun start(context: Context, job: UpdateDownload, automatic: Boolean) {
        if (!active.compareAndSet(false, true)) return
        val previous = task(context)
        try {
            if (previous != null && previous.sha256 != job.sha256) {
                previous.apk(context).delete()
                previous.partial(context).delete()
                File(previous.directory(context), "resume.json").delete()
            }
            check(store(context).edit().putString("task", job.encode())
                .putString("state", "downloading").remove("error")
                .putString("notificationToken", UUID.randomUUID().toString())
                .putBoolean("auto", automatic).commit())
            ContextCompat.startForegroundService(
                context, Intent(context, UpdateDownloadService::class.java),
            )
        } catch (error: Exception) {
            active.set(false)
            finish(context, error.message ?: "无法启动后台下载")
            throw error
        }
    }

    fun finish(context: Context, error: String?) {
        store(context).edit().putString("state", if (error == null) "ready" else "failed")
            .putString("error", error).commit()
    }

    fun status(context: Context): Map<String, Any?> {
        val job = task(context) ?: return emptyMap()
        val store = store(context)
        val contextState = store.getString("state", null)
        val state = when {
            contextState == "ready" && job.apk(context).length() == job.size -> "ready"
            contextState == "downloading" && active.get() -> "downloading"
            else -> "failed"
        }
        return mapOf(
            "state" to state, "version" to job.version, "size" to job.size,
            "received" to if (state == "ready") job.size else job.partial(context).length(),
            "error" to if (state == "failed") store.getString("error", null)
                .let { it ?: "下载已暂停，可在应用内重试" } else null,
            "auto" to (state == "ready" && store.getBoolean("auto", false)),
        )
    }

    fun claimInstall(context: Context, automatic: Boolean): UpdateDownload? {
        val store = store(context)
        if (store.getString("state", null) != "ready" ||
            (automatic && !store.getBoolean("auto", false))) return null
        check(store.edit().putBoolean("auto", false).commit())
        return task(context)
    }

    fun dismissNotification(context: Context) {
        context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
    }

    fun deferInstall(context: Context, automatic: Boolean) {
        if (automatic) store(context).edit().putBoolean("auto", true).commit()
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
    private val running = AtomicBoolean(false)
    private var lastProgress = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!running.compareAndSet(false, true)) return START_REDELIVER_INTENT
        val job = AndroidUpdate.task(this)
        createChannel()
        val initial = notification("正在下载更新", job?.version, 0)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(AndroidUpdate.NOTIFICATION_ID, initial, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(AndroidUpdate.NOTIFICATION_ID, initial)
        }
        if (job == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        AndroidUpdate.active.set(true)
        executor.execute {
            val error = runCatching { download(job) }.exceptionOrNull()
            if (!Thread.currentThread().isInterrupted) {
                AndroidUpdate.finish(this, error?.message)
                detachNotification()
                post(notification(
                    if (error == null) "下载完成，点击安装" else "更新下载未完成，点击查看",
                    job.version,
                    null,
                    offerInstall = error == null,
                ))
                stopSelf()
            }
        }
        return START_REDELIVER_INTENT
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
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
        val resume = File(directory, "resume.json")
        var failure: Exception? = null
        for (source in job.sources) {
            try {
                if (partial.length() != job.size) downloadFrom(job, source, partial, resume)
                // Use the APK extension for Android archive and signing metadata.
                check(partial.renameTo(apk)) { "无法保存更新包" }
                try {
                    job.validate(this, apk)
                } catch (error: Exception) {
                    apk.delete()
                    resume.delete()
                    throw error
                }
                resume.delete()
                return
            } catch (error: Exception) {
                if (Thread.currentThread().isInterrupted) throw error
                failure = error
            }
        }
        throw failure ?: IOException("没有可用下载源")
    }

    private fun downloadFrom(job: UpdateDownload, source: String, partial: File, resume: File) {
        val record = runCatching { JSONObject(resume.readText()) }.getOrNull()
        val etag = record?.takeIf {
            it.optString("source") == source && it.optString("sha256") == job.sha256
        }?.optString("etag")?.takeIf { it.isNotEmpty() && !it.startsWith("W/") }
        var offset = if (etag != null) partial.length() else 0L
        repeat(2) {
            val conn = URL(source).openConnection() as HttpURLConnection
            try {
                conn.connectTimeout = 15_000
                conn.readTimeout = 30_000
                conn.setRequestProperty("Accept-Encoding", "identity")
                if (offset > 0) {
                    conn.setRequestProperty("Range", "bytes=$offset-")
                    conn.setRequestProperty("If-Range", etag)
                }
                val code = conn.responseCode
                require(conn.url.protocol == "https") { "不支持的下载重定向" }
                val responseTag = conn.getHeaderField("ETag")
                if (code == 416 || (code == 206 && (offset == 0L ||
                        responseTag != etag ||
                        conn.getHeaderField("Content-Range") != "bytes $offset-${job.size - 1}/${job.size}"))) {
                    if (offset == 0L) error("服务器返回错误的下载范围")
                    offset = 0
                    partial.delete()
                    resume.delete()
                    return@repeat
                }
                if (code == 200) offset = 0
                else if (code != 206) throw IOException("HTTP $code")
                val length = conn.getHeaderField("Content-Length")?.toLongOrNull()
                require(length == null || length == job.size - offset) { "更新包大小不匹配" }
                conn.inputStream.use { input ->
                    FileOutputStream(partial, offset > 0).use { output ->
                        if (responseTag != null && !responseTag.startsWith("W/")) {
                            resume.writeText(JSONObject().put("source", source)
                                .put("sha256", job.sha256).put("etag", responseTag).toString())
                        } else resume.delete()
                        val buffer = ByteArray(128 * 1024)
                        var received = offset
                        while (true) {
                            check(!Thread.currentThread().isInterrupted) { "下载已暂停" }
                            val count = input.read(buffer)
                            if (count == -1) break
                            received += count
                            require(received <= job.size) { "更新包超出预期大小" }
                            output.write(buffer, 0, count)
                            val now = SystemClock.elapsedRealtime()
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
