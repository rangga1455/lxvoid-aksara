package com.lxvoid.aksara

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import com.lxvoid.aksara.mihon.NativeMihonLoader
import com.lxvoid.aksara.mihon.WebViewDohProxyServer
import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * In-app Android WebView for resolving Cloudflare challenges, cookies, or
 * source logins. Seeds existing extension cookies on open and syncs cookies
 * from WebView CookieManager back into [NativeMihonLoader.networkHelper.cookieStore]
 * on every page finish and on close.
 */
class WebViewActivity : Activity() {
    companion object {
        const val EXTRA_URL = "extra_url"
        const val EXTRA_TITLE = "extra_title"
        const val EXTRA_USER_AGENT = "extra_user_agent"
    }

    private lateinit var webView: WebView
    private lateinit var titleView: TextView
    private lateinit var subtitleView: TextView
    private lateinit var progressBar: ProgressBar
    private var initialUrl: String = ""

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        resources.displayMetrics,
    ).toInt()

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.parseColor("#14141B")
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.parseColor("#14141B")

        val rawUrl = intent.getStringExtra(EXTRA_URL)?.trim().orEmpty()
        if (!rawUrl.startsWith("http://", ignoreCase = true) &&
            !rawUrl.startsWith("https://", ignoreCase = true)
        ) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        initialUrl = rawUrl
        val rawTitle = intent.getStringExtra(EXTRA_TITLE)?.trim().orEmpty()
        val customUa = intent.getStringExtra(EXTRA_USER_AGENT)?.trim().orEmpty()
        runCatching { NativeMihonLoader.ensureInitialized(application) }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#14141B"))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        val toolbar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#1C1C26"))
            setPadding(dp(8), dp(8), dp(8), dp(8))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
        }

        val backBtn = makeToolbarButton("←", "Kembali") {
            if (::webView.isInitialized && webView.canGoBack()) {
                webView.goBack()
            } else {
                closeAndSync()
            }
        }

        val titleBox = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(8), 0, dp(8), 0)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }

        titleView = TextView(this).apply {
            text = rawTitle.ifBlank { "WebView" }
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTypeface(typeface, Typeface.BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        subtitleView = TextView(this).apply {
            text = rawUrl.toHttpUrlOrNull()?.host ?: rawUrl
            setTextColor(Color.parseColor("#AAAAC0"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        titleBox.addView(titleView)
        titleBox.addView(subtitleView)

        val reloadBtn = makeToolbarButton("↻", "Muat ulang") {
            if (::webView.isInitialized) webView.reload()
        }
        val doneBtn = makeToolbarButton("✓", "Selesai") {
            closeAndSync()
        }

        toolbar.addView(backBtn)
        toolbar.addView(titleBox)
        toolbar.addView(reloadBtn)
        toolbar.addView(doneBtn)

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            isIndeterminate = false
            max = 100
            progress = 0
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(3),
            )
        }

        webView = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
        }

        root.addView(toolbar)
        root.addView(progressBar)
        root.addView(webView)
        setContentView(root)

        ViewCompat.setOnApplyWindowInsetsListener(root) { v, insets ->
            val sys = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            v.setPadding(sys.left, sys.top, sys.right, sys.bottom)
            insets
        }

        val cm = CookieManager.getInstance()
        cm.setAcceptCookie(true)
        cm.setAcceptThirdPartyCookies(webView, true)

        val settings = webView.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.databaseEnabled = true
        settings.useWideViewPort = true
        settings.loadWithOverviewMode = true
        settings.setSupportZoom(true)
        settings.builtInZoomControls = true
        settings.displayZoomControls = false
        settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
        val effectiveUa = if (customUa.isNotBlank()) {
            customUa
        } else {
            runCatching { NativeMihonLoader.networkHelper.defaultUserAgentProvider() }
                .getOrDefault(settings.userAgentString)
        }
        if (effectiveUa.isNotBlank()) {
            settings.userAgentString = effectiveUa
        }

        seedCookiesFromOkHttp(rawUrl)

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
            }

            override fun onReceivedTitle(view: WebView?, title: String?) {
                if (!title.isNullOrBlank()) {
                    titleView.text = title.trim()
                }
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                val u = request?.url?.toString().orEmpty()
                return !(u.startsWith("http://", true) || u.startsWith("https://", true))
            }

            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                progressBar.visibility = View.VISIBLE
                if (!url.isNullOrBlank()) {
                    subtitleView.text = url.toHttpUrlOrNull()?.host ?: url
                }
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                progressBar.visibility = View.GONE
                if (!url.isNullOrBlank()) {
                    subtitleView.text = url.toHttpUrlOrNull()?.host ?: url
                    syncCookiesToOkHttp(url)
                }
            }
        }

        loadWithDohProxy(rawUrl)
    }

    private fun loadWithDohProxy(targetUrl: String) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
            webView.loadUrl(targetUrl)
            return
        }
        val port = runCatching { WebViewDohProxyServer.ensureStarted() }.getOrDefault(-1)
        if (port <= 0) {
            webView.loadUrl(targetUrl)
            return
        }
        try {
            val config = ProxyConfig.Builder()
                .addProxyRule("http://127.0.0.1:$port")
                .addBypassRule("127.0.0.1")
                .addBypassRule("localhost")
                .addBypassRule("<local>")
                .build()
            ProxyController.getInstance().setProxyOverride(
                config,
                { runnable -> runOnUiThread(runnable) },
                {
                    if (!isFinishing && !isDestroyed) {
                        webView.loadUrl(targetUrl)
                    }
                },
            )
        } catch (t: Throwable) {
            CrashLogStore.append("WebViewActivity:proxy", t.message ?: t.javaClass.simpleName, t)
            webView.loadUrl(targetUrl)
        }
    }

    private fun makeToolbarButton(label: String, desc: String, onClick: () -> Unit): TextView {
        return TextView(this).apply {
            text = label
            contentDescription = desc
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 19f)
            gravity = Gravity.CENTER
            minWidth = dp(42)
            minHeight = dp(42)
            setPadding(dp(8), dp(4), dp(8), dp(4))
            val outValue = TypedValue()
            if (theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, outValue, true)) {
                setBackgroundResource(outValue.resourceId)
            }
            setOnClickListener { onClick() }
        }
    }

    private fun seedCookiesFromOkHttp(rawUrl: String) {
        runCatching {
            val httpUrl = rawUrl.toHttpUrlOrNull() ?: return
            val existing = NativeMihonLoader.networkHelper.cookieStore.get(httpUrl)
            if (existing.isEmpty()) return
            val cm = CookieManager.getInstance()
            for (c in existing) {
                cm.setCookie(rawUrl, c.toString())
            }
            cm.flush()
        }
    }

    private fun syncCookiesToOkHttp(rawUrl: String) {
        runCatching {
            val httpUrl = rawUrl.toHttpUrlOrNull() ?: return
            val cm = CookieManager.getInstance()
            cm.flush()

            val host = httpUrl.host.lowercase()
            val apex = host.removePrefix("www.")
            val probeUrls = linkedSetOf(
                rawUrl,
                "https://$host/",
                "http://$host/",
                "https://$apex/",
                "http://$apex/",
            )

            // CookieManager.getCookie() only emits `name=value` pairs without Expires/Max-Age.
            // Assign a 30-day persistent expiry and apex domain so login & Cloudflare cookies
            // survive app restarts and match both http/https and www/apex variants.
            val expiresAt = System.currentTimeMillis() + 30L * 24L * 60L * 60L * 1000L
            val parsedByName = LinkedHashMap<String, Cookie>()
            for (probe in probeUrls) {
                val header = cm.getCookie(probe).orEmpty()
                if (header.isBlank()) continue
                for (segment in header.split(";")) {
                    val pair = segment.trim()
                    val eq = pair.indexOf('=')
                    if (eq <= 0) continue
                    val name = pair.substring(0, eq).trim()
                    val value = pair.substring(eq + 1).trim()
                    if (name.isEmpty()) continue
                    runCatching {
                        Cookie.Builder()
                            .name(name)
                            .value(value)
                            .domain(apex)
                            .path("/")
                            .expiresAt(expiresAt)
                            .build()
                    }.getOrNull()?.let { cookie ->
                        parsedByName[name] = cookie
                    }
                }
            }

            if (parsedByName.isNotEmpty()) {
                val canonicalUrl = "https://$host/".toHttpUrlOrNull() ?: httpUrl
                NativeMihonLoader.networkHelper.cookieStore.addAll(
                    canonicalUrl,
                    parsedByName.values.toList(),
                )
                NativeMihonLoader.networkHelper.clearAuthSignal(host)
                NativeMihonLoader.networkHelper.markHostBypassCache(host, 20_000L)
                NativeMihonLoader.networkHelper.clearHttpCache()
            }
        }
    }

    private fun closeAndSync() {
        if (::webView.isInitialized) {
            syncCookiesToOkHttp(webView.url ?: initialUrl)
        }
        syncCookiesToOkHttp(initialUrl)
        setResult(RESULT_OK)
        finish()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            closeAndSync()
        }
    }

    override fun onDestroy() {
        if (::webView.isInitialized) {
            syncCookiesToOkHttp(webView.url ?: initialUrl)
            webView.stopLoading()
            webView.destroy()
        }
        super.onDestroy()
    }
}
