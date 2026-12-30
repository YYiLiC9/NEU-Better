package com.neubetterpro.neu_better_pro

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import androidx.core.location.LocationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

@Suppress("DEPRECATION")
internal class CampusWifiChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "neu_better/campus_wifi")
    private val worker = Executors.newFixedThreadPool(4)
    private val wifi = activity.applicationContext.getSystemService(Context.WIFI_SERVICE)
        as WifiManager
    private val connectivity = activity.getSystemService(Context.CONNECTIVITY_SERVICE)
        as ConnectivityManager
    private var pending: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "currentSsid" -> readCurrentSsid(result)
                "ipv4Address" -> result.success(campusConnection(call.arguments as? String)?.ipv4)
                "requestLocationPermission" -> requestLocationPermission(result)
                "readGateway" -> readGateway(call.arguments as? String, result)
                "dashboardRequest" -> dashboardRequest(call.arguments as? Map<*, *>, result)
                "wifiLookupIpv4" -> wifiLookupIpv4(call.arguments as? String, result)
                "wifiProbeTcp" -> wifiProbeTcp(call.arguments as? Map<*, *>, result)
                "wifiProbeTls" -> wifiProbeTls(call.arguments as? Map<*, *>, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun requestLocationPermission(result: MethodChannel.Result) {
        if (hasLocationPermission()) {
            result.success(null)
            return
        }
        if (pending != null) {
            result.error("busy", "请先完成位置权限授权。", null)
            return
        }
        pending = result
        activity.requestPermissions(
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
            LOCATION_REQUEST,
        )
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != LOCATION_REQUEST) return
        val result = pending ?: return
        pending = null
        if (hasLocationPermission()) {
            result.success(null)
        } else {
            result.error("location_required", "请允许精确位置权限，以识别当前 Wi-Fi。", null)
        }
    }

    private fun hasLocationPermission() =
        activity.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    private fun isLocationEnabled(): Boolean {
        val location = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return LocationManagerCompat.isLocationEnabled(location)
    }

    private fun readCurrentSsid(result: MethodChannel.Result) {
        if (!wifi.isWifiEnabled) {
            result.success(null)
            return
        }
        if (!hasLocationPermission()) {
            result.error("location_required", "请允许精确位置权限，以识别当前 Wi-Fi。", null)
            return
        }
        if (!isLocationEnabled()) {
            result.error("location_disabled", "请打开 Android 的系统位置服务，再刷新网络状态。", null)
            return
        }
        try {
            result.success(ssidOf(wifi.connectionInfo))
        } catch (_: SecurityException) {
            result.error("wifi_unavailable", "Android 无法读取 Wi-Fi 状态。", null)
        }
    }

    private fun ssidOf(info: WifiInfo?): String? =
        info?.ssid?.removeSurrounding("\"")?.takeUnless {
            it.isEmpty() || it == WifiManager.UNKNOWN_SSID
        }

    private fun normalizeSsid(ssid: String?) = ssid?.trim()?.lowercase()?.replace('－', '-')

    private data class CampusConnection(val network: Network, val ipv4: String)

    private fun campusConnection(expectedSsid: String? = null): CampusConnection? {
        if (!wifi.isWifiEnabled || !hasLocationPermission() || !isLocationEnabled()) return null
        val info = try {
            wifi.connectionInfo
        } catch (_: SecurityException) {
            return null
        } ?: return null
        val ssid = normalizeSsid(ssidOf(info))
        if (ssid !in CAMPUS_SSIDS || (expectedSsid != null && ssid != normalizeSsid(expectedSsid))) {
            return null
        }
        val address = info.ipAddress
        if (address == 0) return null
        // WifiInfo supplies the primary WLAN address. Match it to its Network
        // so an open captive portal can be reached even if mobile data is default.
        val raw = ByteArray(4) { index -> (address ushr (index * 8)).toByte() }
        for (network in connectivity.allNetworks) {
            val caps = connectivity.getNetworkCapabilities(network) ?: continue
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) continue
            val ipv4 = connectivity.getLinkProperties(network)?.linkAddresses
                ?.map { it.address }
                ?.filterIsInstance<Inet4Address>()
                ?.firstOrNull { !it.isLinkLocalAddress && it.address.contentEquals(raw) }
            val ip = ipv4?.hostAddress ?: continue
            return CampusConnection(network, ip)
        }
        return null
    }

    private fun readGateway(address: String?, result: MethodChannel.Result) {
        val url = try {
            address?.let { URL(it) }
        } catch (_: Exception) {
            null
        }
        if (url == null || url.protocol != "https" || url.host != GATEWAY ||
            url.port !in listOf(-1, 443) || url.userInfo != null || url.ref != null ||
            url.path !in GATEWAY_PATHS
        ) {
            result.error("invalid_gateway", "网关地址无效。", null)
            return
        }
        worker.execute {
            try {
                val route = campusConnection() ?: error("No campus Wi-Fi connection")
                val connection = route.network.openConnection(url, Proxy.NO_PROXY) as HttpsURLConnection
                try {
                    connection.connectTimeout = 6500
                    connection.readTimeout = 6500
                    connection.instanceFollowRedirects = false
                    connection.useCaches = false
                    val page = if (url.query?.split('&')?.contains("action=logout") == true) {
                        "srun_portal_success"
                    } else {
                        "srun_portal_sso"
                    }
                    connection.setRequestProperty("Referer", "https://$GATEWAY/$page?ac_id=1")
                    if (connection.responseCode !in 200..299) {
                        activity.runOnUiThread {
                            result.error("gateway_http_error", "学校网关返回了 HTTP 错误。", null)
                        }
                        return@execute
                    }
                    val body = connection.inputStream.use { stream ->
                        val buffer = ByteArray(4096)
                        val bytes = ByteArrayOutputStream()
                        while (true) {
                            val count = stream.read(buffer)
                            if (count < 0) break
                            check(bytes.size() + count <= MAX_RESPONSE_BYTES)
                            bytes.write(buffer, 0, count)
                        }
                        bytes.toString(Charsets.UTF_8.name())
                    }
                    activity.runOnUiThread { result.success(body) }
                } finally {
                    connection.disconnect()
                }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    result.error("gateway_unavailable", "无法访问学校网关。", null)
                }
            }
        }
    }

    private fun parseIpv4Literal(text: String?): Inet4Address? {
        if (text == null || !IPV4_REGEX.matches(text)) return null
        val parts = text.split('.')
        val bytes = ByteArray(4) { i ->
            val v = parts[i].toIntOrNull() ?: return null
            if (v !in 0..255) return null
            v.toByte()
        }
        val addr = InetAddress.getByAddress(bytes) as? Inet4Address ?: return null
        if (addr.isLoopbackAddress || addr.isAnyLocalAddress) return null
        return addr
    }

    private fun readLimitedBytes(
        stream: java.io.InputStream?,
        maxBytes: Int,
    ): ByteArray {
        if (stream == null) return ByteArray(0)
        return stream.use { input ->
            val buffer = ByteArray(4096)
            val bytes = ByteArrayOutputStream()
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                check(bytes.size() + count <= maxBytes)
                bytes.write(buffer, 0, count)
            }
            bytes.toByteArray()
        }
    }

    private fun dashboardRequest(args: Map<*, *>?, result: MethodChannel.Result) {
        val method = (args?.get("method") as? String)?.uppercase()
        val urlText = args?.get("url") as? String
        val cookie = args?.get("cookie") as? String
        val referer = args?.get("referer") as? String
        val body = args?.get("body") as? String
        val url = try {
            urlText?.let { URL(it) }
        } catch (_: Exception) {
            null
        }
        val safeReferer = referer == null || referer.startsWith("https://$GATEWAY:$DASHBOARD_PORT/")
        if (method !in setOf("GET", "POST") || url == null ||
            url.protocol != "https" || url.host != GATEWAY ||
            url.port != DASHBOARD_PORT || url.userInfo != null || url.ref != null ||
            url.path !in DASHBOARD_PATHS || !safeReferer
        ) {
            result.error("invalid_dashboard", "自助服务请求地址无效。", null)
            return
        }
        worker.execute {
            val route = campusConnection()
            if (route == null) {
                activity.runOnUiThread {
                    result.error("no_campus_wifi", "未连接东北大学校园 Wi-Fi。", null)
                }
                return@execute
            }
            try {
                val connection = route.network.openConnection(url, Proxy.NO_PROXY) as HttpsURLConnection
                try {
                    connection.requestMethod = method
                    connection.connectTimeout = 10000
                    connection.readTimeout = 10000
                    connection.instanceFollowRedirects = false
                    connection.useCaches = false
                    if (!cookie.isNullOrEmpty()) {
                        connection.setRequestProperty("Cookie", cookie)
                    }
                    if (!referer.isNullOrEmpty()) {
                        connection.setRequestProperty("Referer", referer)
                    }
                    if (method == "POST") {
                        connection.doOutput = true
                        connection.setRequestProperty(
                            "Content-Type",
                            "application/x-www-form-urlencoded; charset=UTF-8",
                        )
                        val payload = (body ?: "").toByteArray(Charsets.UTF_8)
                        connection.setFixedLengthStreamingMode(payload.size)
                        connection.outputStream.use { it.write(payload) }
                    }
                    val statusCode = connection.responseCode
                    val stream = if (statusCode >= 400) connection.errorStream else connection.inputStream
                    val responseBody = readLimitedBytes(stream, MAX_DASHBOARD_BYTES)
                        .toString(Charsets.UTF_8)
                    val setCookies = ArrayList<String>()
                    var location: String? = null
                    for ((key, values) in connection.headerFields) {
                        if (key == null || values == null) continue
                        when {
                            key.equals("Set-Cookie", ignoreCase = true) -> {
                                values.filterNotNull().forEach { setCookies.add(it) }
                            }
                            key.equals("Location", ignoreCase = true) && location == null -> {
                                location = values.firstOrNull { !it.isNullOrEmpty() }
                            }
                        }
                    }
                    val payload = mapOf(
                        "statusCode" to statusCode,
                        "body" to responseBody,
                        "location" to location,
                        "setCookies" to setCookies,
                    )
                    activity.runOnUiThread { result.success(payload) }
                } finally {
                    connection.disconnect()
                }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    result.error("dashboard_unavailable", "无法访问校园网自助服务（:8800）。", null)
                }
            }
        }
    }

    private fun wifiLookupIpv4(host: String?, result: MethodChannel.Result) {
        if (host != GATEWAY) {
            result.error("invalid_host", "诊断主机名无效。", null)
            return
        }
        worker.execute {
            val route = campusConnection()
            if (route == null) {
                activity.runOnUiThread {
                    result.error("no_campus_wifi", "未连接东北大学校园 Wi-Fi。", null)
                }
                return@execute
            }
            try {
                val ips = route.network.getAllByName(host)
                    .filterIsInstance<Inet4Address>()
                    .mapNotNull { it.hostAddress }
                    .distinct()
                activity.runOnUiThread { result.success(ips) }
            } catch (_: Exception) {
                activity.runOnUiThread { result.success(emptyList<String>()) }
            }
        }
    }

    private fun wifiProbeTcp(args: Map<*, *>?, result: MethodChannel.Result) {
        val address = parseIpv4Literal(args?.get("address") as? String)
        val port = (args?.get("port") as? Number)?.toInt()
        if (address == null || port == null || port !in DOCTOR_PORTS) {
            result.error("invalid_target", "诊断目标无效。", null)
            return
        }
        worker.execute {
            val route = campusConnection()
            if (route == null) {
                activity.runOnUiThread {
                    result.error("no_campus_wifi", "未连接东北大学校园 Wi-Fi。", null)
                }
                return@execute
            }
            try {
                val start = System.nanoTime()
                route.network.socketFactory.createSocket().use { socket ->
                    socket.connect(InetSocketAddress(address, port), 4000)
                }
                val ms = ((System.nanoTime() - start) / 1_000_000L).toInt().coerceAtLeast(0)
                activity.runOnUiThread { result.success(ms) }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    result.error("tcp_failed", "TCP 连接失败或超时。", null)
                }
            }
        }
    }

    private fun wifiProbeTls(args: Map<*, *>?, result: MethodChannel.Result) {
        val host = args?.get("host") as? String
        val address = parseIpv4Literal(args?.get("address") as? String)
        val port = (args?.get("port") as? Number)?.toInt()
        if (host != GATEWAY || address == null || port == null || port !in DOCTOR_PORTS) {
            result.error("invalid_target", "诊断目标无效。", null)
            return
        }
        worker.execute {
            val route = campusConnection()
            if (route == null) {
                activity.runOnUiThread {
                    result.error("no_campus_wifi", "未连接东北大学校园 Wi-Fi。", null)
                }
                return@execute
            }
            try {
                val start = System.nanoTime()
                val raw = route.network.socketFactory.createSocket()
                var tls: SSLSocket? = null
                try {
                    raw.connect(InetSocketAddress(address, port), 4000)
                    tls = (SSLSocketFactory.getDefault() as SSLSocketFactory)
                        .createSocket(raw, host, port, true) as SSLSocket
                    tls.soTimeout = 4000
                    tls.startHandshake()
                    val verified = HttpsURLConnection.getDefaultHostnameVerifier()
                        .verify(host, tls.session)
                    if (!verified) error("Hostname verification failed")
                    val ms = ((System.nanoTime() - start) / 1_000_000L).toInt().coerceAtLeast(0)
                    activity.runOnUiThread { result.success(ms) }
                } finally {
                    try {
                        tls?.close()
                    } catch (_: Exception) {
                    }
                    try {
                        raw.close()
                    } catch (_: Exception) {
                    }
                }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    result.error("tls_failed", "TLS 握手或证书校验失败。", null)
                }
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        pending?.error("closed", "Wi-Fi 位置授权已结束。", null)
        pending = null
        worker.shutdownNow()
    }

    private companion object {
        const val GATEWAY = "ipgw.neu.edu.cn"
        const val DASHBOARD_PORT = 8800
        const val LOCATION_REQUEST = 4202
        const val MAX_RESPONSE_BYTES = 64 * 1024
        const val MAX_DASHBOARD_BYTES = 2 * 1024 * 1024
        val IPV4_REGEX = Regex("^\\d{1,3}(\\.\\d{1,3}){3}$")
        val CAMPUS_SSIDS = setOf("neu", "neu-mobile", "neu2.4g")
        val GATEWAY_PATHS = setOf(
            "/v1/srun_portal_sso", "/cgi-bin/rad_user_info", "/cgi-bin/srun_portal",
        )
        val DASHBOARD_PATHS = setOf(
            "/", "/sso/neusoft/index", "/home", "/home/index", "/home/delete",
            "/statistic/index", "/log/detail", "/log/check-out", "/log/pay",
        )
        val DOCTOR_PORTS = setOf(443, 8800)
    }
}
