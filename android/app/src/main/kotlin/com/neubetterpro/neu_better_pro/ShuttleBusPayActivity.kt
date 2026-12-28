package com.neubetterpro.neu_better_pro

import android.app.Activity
import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.JsResult
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import java.util.Locale
import kotlin.math.max

/**
 * 原生 Android 校车支付容器，绕过 `webview_flutter_android` 的两个关键限制：
 * 1. Flutter 插件在 `WebViewClientProxyApi` 中会丢弃所有 `iframe`/子框架跳转，导致支付宝/银联/微信的隐藏协议唤起失效；
 * 2. 插件在主框架跳转时会同步拦截并重新 `loadUrl`，从而剥离 `Referer`（触发微信 H5「商家参数格式有误」）及 POST 重定向状态。
 */
class ShuttleBusPayActivity : Activity() {
    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar
    private lateinit var errorOverlay: View

    private var initialPayUrl: String = ""
    private var initialPayOrigin: String? = null
    private var lastNonTenpayOrigin: String? = null
    private var lastInjectedWechatUrl: String? = null

    private var bgColor: Int = Color.parseColor("#F5F6FA")
    private var surfaceColor: Int = Color.WHITE
    private var inkColor: Int = Color.parseColor("#1A1D24")
    private var accentColor: Int = Color.parseColor("#2B5FDE")
    private var isDark: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        initialPayUrl = intent.getStringExtra(EXTRA_URL).orEmpty().trim()
        if (initialPayUrl.isEmpty()) {
            finishWithResult(false)
            return
        }

        bgColor = intent.getIntExtra(EXTRA_BG_COLOR, bgColor)
        surfaceColor = intent.getIntExtra(EXTRA_SURFACE_COLOR, surfaceColor)
        inkColor = intent.getIntExtra(EXTRA_INK_COLOR, inkColor)
        accentColor = intent.getIntExtra(EXTRA_ACCENT_COLOR, accentColor)
        isDark = intent.getBooleanExtra(EXTRA_IS_DARK, false)

        initialPayOrigin = originOf(Uri.parse(initialPayUrl))
        lastNonTenpayOrigin = initialPayOrigin

        setupEdgeToEdge()
        setContentView(buildContentView())
        configureWebView()
        webView.loadUrl(initialPayUrl)
    }

    private fun setupEdgeToEdge() {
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
        val controller = WindowInsetsControllerCompat(window, window.decorView)
        controller.isAppearanceLightStatusBars = !isDark
        controller.isAppearanceLightNavigationBars = !isDark
    }

    private fun buildContentView(): View {
        val mutedColor = withAlpha(inkColor, 0.62f)
        val lineColor = withAlpha(inkColor, if (isDark) 0.14f else 0.08f)
        val subtleBg = withAlpha(inkColor, if (isDark) 0.10f else 0.06f)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(bgColor)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        // 顶部栏
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(bgColor)
            setPadding(dp(4), 0, dp(8), 0)
            minimumHeight = dp(52)
        }

        val backButton = ImageButton(this).apply {
            contentDescription = "返回"
            setImageDrawable(BackArrowDrawable(inkColor, dpF(2f)))
            background = RippleDrawable(
                ColorStateList.valueOf(withAlpha(inkColor, 0.12f)),
                null,
                GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.WHITE)
                },
            )
            setPadding(dp(12), dp(12), dp(12), dp(12))
            layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
            setOnClickListener {
                if (webView.canGoBack()) {
                    webView.goBack()
                } else {
                    finishWithResult(false)
                }
            }
        }

        val titleView = TextView(this).apply {
            text = "班车支付"
            setTextColor(inkColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
            typeface = Typeface.DEFAULT_BOLD
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(4), 0, dp(8), 0)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        val openInBrowserButton = TextView(this).apply {
            text = "浏览器打开"
            setTextColor(accentColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(dp(12), dp(8), dp(12), dp(8))
            background = roundedRipple(
                fillColor = Color.TRANSPARENT,
                rippleColor = withAlpha(accentColor, 0.14f),
                radiusPx = dpF(16f),
            )
            setOnClickListener { openInExternalBrowser(initialPayUrl) }
        }

        header.addView(backButton)
        header.addView(titleView)
        header.addView(openInBrowserButton)

        // 顶部细进度条
        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            progress = 0
            visibility = View.GONE
            progressTintList = ColorStateList.valueOf(accentColor)
            progressBackgroundTintList = ColorStateList.valueOf(subtleBg)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(2),
            )
        }

        // 中间容器：WebView + 主框架加载失败遮罩
        val contentFrame = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
        }

        webView = WebView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }

        errorOverlay = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(bgColor)
            setPadding(dp(28), dp(24), dp(28), dp(24))
            visibility = View.GONE
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )

            val errorText = TextView(context).apply {
                text = "支付页加载失败，可尝试在系统浏览器中打开"
                setTextColor(mutedColor)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                gravity = Gravity.CENTER
                setLineSpacing(dpF(4f), 1f)
            }

            val actionsRow = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER
                setPadding(0, dp(18), 0, 0)
            }

            val reloadButton = buildPillButton(
                label = "重新加载",
                fillColor = subtleBg,
                textColor = inkColor,
                rippleColor = withAlpha(inkColor, 0.14f),
                strokeColor = lineColor,
            ) {
                errorOverlay.visibility = View.GONE
                webView.reload()
            }.apply {
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    dp(40),
                ).apply { rightMargin = dp(10) }
                setPadding(dp(18), 0, dp(18), 0)
            }

            val browserButton = buildPillButton(
                label = "浏览器打开",
                fillColor = accentColor,
                textColor = contrastingTextColor(accentColor),
                rippleColor = withAlpha(Color.WHITE, 0.22f),
                strokeColor = null,
            ) {
                openInExternalBrowser(initialPayUrl)
            }.apply {
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    dp(40),
                )
                setPadding(dp(18), 0, dp(18), 0)
            }

            actionsRow.addView(reloadButton)
            actionsRow.addView(browserButton)
            addView(errorText)
            addView(actionsRow)
        }

        contentFrame.addView(webView)
        contentFrame.addView(errorOverlay)

        // 底部分隔线与操作栏
        val bottomBar = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(surfaceColor)
        }

        val divider = View(this).apply {
            setBackgroundColor(lineColor)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                max(1, dp(0.6f)),
            )
        }

        val buttonRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(10), dp(16), dp(12))
        }

        val laterButton = buildPillButton(
            label = "稍后再说",
            fillColor = subtleBg,
            textColor = inkColor,
            rippleColor = withAlpha(inkColor, 0.14f),
            strokeColor = lineColor,
        ) {
            finishWithResult(false)
        }.apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(42), 1f).apply {
                rightMargin = dp(12)
            }
        }

        val doneButton = buildPillButton(
            label = "已完成支付",
            fillColor = accentColor,
            textColor = contrastingTextColor(accentColor),
            rippleColor = withAlpha(Color.WHITE, 0.22f),
            strokeColor = null,
        ) {
            finishWithResult(true)
        }.apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(42), 2f)
        }

        buttonRow.addView(laterButton)
        buttonRow.addView(doneButton)
        bottomBar.addView(divider)
        bottomBar.addView(buttonRow)

        root.addView(header)
        root.addView(progressBar)
        root.addView(contentFrame)
        root.addView(bottomBar)

        ViewCompat.setOnApplyWindowInsetsListener(root) { _, insets ->
            val sysBars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            val ime = insets.getInsets(WindowInsetsCompat.Type.ime())
            header.setPadding(
                dp(4) + sysBars.left,
                sysBars.top,
                dp(8) + sysBars.right,
                0,
            )
            buttonRow.setPadding(
                dp(16) + sysBars.left,
                dp(10),
                dp(16) + sysBars.right,
                dp(12) + max(sysBars.bottom, ime.bottom),
            )
            insets
        }

        return root
    }

    @Suppress("SetJavaScriptEnabled", "DEPRECATION")
    private fun configureWebView() {
        val settings = webView.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.databaseEnabled = true
        settings.useWideViewPort = true
        settings.loadWithOverviewMode = true
        settings.javaScriptCanOpenWindowsAutomatically = true
        settings.setSupportMultipleWindows(false)
        settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW

        val cookieManager = CookieManager.getInstance()
        cookieManager.setAcceptCookie(true)
        cookieManager.setAcceptThirdPartyCookies(webView, true)

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
            }

            override fun onJsAlert(
                view: WebView?,
                url: String?,
                message: String?,
                result: JsResult?,
            ): Boolean {
                if (isFinishing || isDestroyed) {
                    result?.cancel()
                    return true
                }
                AlertDialog.Builder(this@ShuttleBusPayActivity)
                    .setMessage(message.orEmpty())
                    .setPositiveButton("确定") { _, _ -> result?.confirm() }
                    .setOnCancelListener { result?.cancel() }
                    .show()
                return true
            }

            override fun onJsConfirm(
                view: WebView?,
                url: String?,
                message: String?,
                result: JsResult?,
            ): Boolean {
                if (isFinishing || isDestroyed) {
                    result?.cancel()
                    return true
                }
                AlertDialog.Builder(this@ShuttleBusPayActivity)
                    .setMessage(message.orEmpty())
                    .setPositiveButton("确定") { _, _ -> result?.confirm() }
                    .setNegativeButton("取消") { _, _ -> result?.cancel() }
                    .setOnCancelListener { result?.cancel() }
                    .show()
                return true
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                super.onPageStarted(view, url, favicon)
                errorOverlay.visibility = View.GONE
                val uri = url?.let(Uri::parse) ?: return
                val scheme = uri.scheme?.lowercase(Locale.ROOT).orEmpty()
                val host = uri.host?.lowercase(Locale.ROOT).orEmpty()
                if ((scheme == "http" || scheme == "https") &&
                    host.isNotEmpty() &&
                    !isTenpayHost(host)
                ) {
                    lastNonTenpayOrigin = originOf(uri)
                    lastInjectedWechatUrl = null
                }
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?,
            ) {
                super.onReceivedError(view, request, error)
                val req = request ?: return
                if (!req.isForMainFrame) return
                val scheme = req.url?.scheme?.lowercase(Locale.ROOT).orEmpty()
                if (scheme == "http" || scheme == "https") {
                    errorOverlay.visibility = View.VISIBLE
                }
            }

            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest,
            ): Boolean {
                // 不限制 request.isForMainFrame：支付宝/银联/微信常通过隐藏 iframe 发起协议唤起。
                val uri = request.url ?: return false
                val url = uri.toString().trim()
                val scheme = uri.scheme?.lowercase(Locale.ROOT).orEmpty()

                if (scheme == "http" || scheme == "https") {
                    val host = uri.host?.lowercase(Locale.ROOT).orEmpty()

                    // 支付宝通用跳转页可能把 alipays:// 放在 scheme 参数中。
                    if (host == "ds.alipay.com" || host == "qr.alipay.com") {
                        val schemeParam = uri.getQueryParameter("scheme")
                        if (isAlipaySchemeUrl(schemeParam) &&
                            launchExternalPaymentUri(
                                view,
                                schemeParam!!,
                                showToastOnFailure = false,
                            )
                        ) {
                            return true
                        }
                    }

                    // 微信 H5 支付校验 Referer，缺失时会报「商家参数格式有误，请联系商家解决」。
                    if (isTenpayHost(host) &&
                        uri.path?.contains("checkmweb", ignoreCase = true) == true
                    ) {
                        val existingReferer = request.requestHeaders?.entries
                            ?.firstOrNull { it.key.equals("Referer", ignoreCase = true) }
                            ?.value
                        if (existingReferer.isNullOrBlank() && url != lastInjectedWechatUrl) {
                            val referer = lastNonTenpayOrigin ?: initialPayOrigin
                            if (!referer.isNullOrBlank()) {
                                lastInjectedWechatUrl = url
                                view.loadUrl(url, mapOf("Referer" to referer))
                                return true
                            }
                        }
                        return false
                    }

                    if (host.isNotEmpty() && !isTenpayHost(host)) {
                        lastNonTenpayOrigin = originOf(uri)
                    }
                    // 交由原生 WebView 处理重定向、POST 表单、Cookie 与 Referer。
                    return false
                }

                if (scheme.isEmpty() || scheme in INTERNAL_SCHEMES) {
                    return false
                }

                launchExternalPaymentUri(view, url, showToastOnFailure = true)
                return true
            }
        }
    }

    private fun launchExternalPaymentUri(
        view: WebView,
        url: String,
        showToastOnFailure: Boolean,
    ): Boolean {
        if (url.startsWith("intent:", ignoreCase = true)) {
            val intent = try {
                Intent.parseUri(url, Intent.URI_INTENT_SCHEME).apply {
                    addCategory(Intent.CATEGORY_BROWSABLE)
                    component = null
                    selector = null
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            } catch (_: Exception) {
                if (showToastOnFailure) showMissingAppToast()
                return false
            }

            try {
                startActivity(intent)
                return true
            } catch (_: Exception) {
                val data = intent.data
                val dataScheme = data?.scheme?.lowercase(Locale.ROOT).orEmpty()
                if (data != null && dataScheme.isNotEmpty() &&
                    dataScheme != "http" && dataScheme != "https"
                ) {
                    try {
                        startActivity(
                            Intent(Intent.ACTION_VIEW, data).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            },
                        )
                        return true
                    } catch (_: Exception) {
                        // 继续尝试 browser_fallback_url。
                    }
                }
                val fallback = intent.getStringExtra("browser_fallback_url")
                if (!fallback.isNullOrBlank() &&
                    (fallback.startsWith("http://", ignoreCase = true) ||
                        fallback.startsWith("https://", ignoreCase = true))
                ) {
                    view.loadUrl(fallback)
                    return true
                }
                if (showToastOnFailure) showMissingAppToast()
                return false
            }
        }

        return try {
            startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
            true
        } catch (_: ActivityNotFoundException) {
            if (showToastOnFailure) showMissingAppToast()
            false
        } catch (_: Exception) {
            if (showToastOnFailure) showMissingAppToast()
            false
        }
    }

    private fun openInExternalBrowser(url: String) {
        if (url.isBlank()) return
        try {
            startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
            )
        } catch (_: Exception) {
            Toast.makeText(this, "未找到可用浏览器", Toast.LENGTH_SHORT).show()
        }
    }

    private fun showMissingAppToast() {
        Toast.makeText(
            this,
            "未检测到对应支付应用，可点击右上角在浏览器中打开",
            Toast.LENGTH_LONG,
        ).show()
    }

    private fun finishWithResult(paid: Boolean) {
        setResult(if (paid) RESULT_OK else RESULT_CANCELED)
        finish()
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            finishWithResult(false)
        }
    }

    override fun onDestroy() {
        if (::webView.isInitialized) {
            (webView.parent as? ViewGroup)?.removeView(webView)
            webView.stopLoading()
            webView.loadUrl("about:blank")
            webView.removeAllViews()
            webView.destroy()
        }
        super.onDestroy()
    }

    private fun buildPillButton(
        label: String,
        fillColor: Int,
        textColor: Int,
        rippleColor: Int,
        strokeColor: Int?,
        onClick: () -> Unit,
    ): Button {
        return Button(this).apply {
            text = label
            isAllCaps = false
            setTextColor(textColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            stateListAnimator = null
            background = roundedRipple(
                fillColor = fillColor,
                rippleColor = rippleColor,
                radiusPx = dpF(21f),
                strokeColor = strokeColor,
                strokeWidthPx = max(1, dp(0.8f)),
            )
            setOnClickListener { onClick() }
        }
    }

    private fun roundedRipple(
        fillColor: Int,
        rippleColor: Int,
        radiusPx: Float,
        strokeColor: Int? = null,
        strokeWidthPx: Int = 0,
    ): RippleDrawable {
        val content = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = radiusPx
            setColor(fillColor)
            if (strokeColor != null && strokeWidthPx > 0) {
                setStroke(strokeWidthPx, strokeColor)
            }
        }
        val mask = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = radiusPx
            setColor(Color.WHITE)
        }
        return RippleDrawable(ColorStateList.valueOf(rippleColor), content, mask)
    }

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        resources.displayMetrics,
    ).toInt()

    private fun dp(value: Float): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value,
        resources.displayMetrics,
    ).toInt()

    private fun dpF(value: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value,
        resources.displayMetrics,
    )

    private fun originOf(uri: Uri?): String? {
        if (uri == null) return null
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return null
        if (scheme != "http" && scheme != "https") return null
        val authority = uri.authority ?: return null
        if (authority.isBlank()) return null
        return "$scheme://$authority/"
    }

    private fun isTenpayHost(host: String): Boolean =
        host == "tenpay.com" || host.endsWith(".tenpay.com")

    private fun isAlipaySchemeUrl(raw: String?): Boolean =
        !raw.isNullOrBlank() &&
            (raw.startsWith("alipays://", ignoreCase = true) ||
                raw.startsWith("alipay://", ignoreCase = true))

    private fun withAlpha(color: Int, alphaFraction: Float): Int {
        val a = (alphaFraction.coerceIn(0f, 1f) * 255).toInt()
        return Color.argb(a, Color.red(color), Color.green(color), Color.blue(color))
    }

    private fun contrastingTextColor(background: Int): Int {
        val luminance = (0.299 * Color.red(background) +
            0.587 * Color.green(background) +
            0.114 * Color.blue(background)) / 255.0
        return if (luminance > 0.65) Color.parseColor("#1A1D24") else Color.WHITE
    }

    /** 矢量左箭头，保证在任意分辨率与深浅主题下清晰对齐。 */
    private class BackArrowDrawable(
        color: Int,
        strokeWidthPx: Float,
    ) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.STROKE
            strokeWidth = strokeWidthPx
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        private val path = Path()

        override fun draw(canvas: Canvas) {
            val b = bounds
            val cx = b.exactCenterX()
            val cy = b.exactCenterY()
            val half = b.width().coerceAtMost(b.height()) * 0.32f
            path.reset()
            path.moveTo(cx + half * 0.35f, cy - half)
            path.lineTo(cx - half * 0.45f, cy)
            path.lineTo(cx + half * 0.35f, cy + half)
            canvas.drawPath(path, paint)
        }

        override fun setAlpha(alpha: Int) {
            paint.alpha = alpha
        }

        override fun setColorFilter(colorFilter: ColorFilter?) {
            paint.colorFilter = colorFilter
        }

        @Deprecated("Deprecated in Java")
        override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_BG_COLOR = "bgColor"
        const val EXTRA_SURFACE_COLOR = "surfaceColor"
        const val EXTRA_INK_COLOR = "inkColor"
        const val EXTRA_ACCENT_COLOR = "accentColor"
        const val EXTRA_IS_DARK = "isDark"

        private val INTERNAL_SCHEMES = setOf("about", "blob", "data", "javascript")
    }
}
