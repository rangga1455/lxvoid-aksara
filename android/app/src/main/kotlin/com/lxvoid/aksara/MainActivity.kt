package com.lxvoid.aksara

import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.WindowManager
import androidx.core.view.WindowCompat
import com.lxvoid.aksara.mihon.NativeMihonBridge
import com.lxvoid.aksara.updates.AppUpdatePlatformBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val SECURITY_CHANNEL = "com.lxvoid.aksara/security"
        private const val READER_CHANNEL = "com.lxvoid.aksara/reader"
        private const val DIAGNOSTICS_CHANNEL = "com.lxvoid.aksara/diagnostics"
        private const val REQ_WEBVIEW = 4091
    }

    private var readerChannel: MethodChannel? = null
    private var mihonChannel: MethodChannel? = null
    private var appUpdatesChannel: MethodChannel? = null
    private var diagnosticsChannel: MethodChannel? = null
    private var appUpdateBridge: AppUpdatePlatformBridge? = null
    private var pendingWebViewResult: MethodChannel.Result? = null

    /** True only while the reader is open AND the user enabled volume-key paging. */
    @Volatile
    private var volumeKeyNavigation = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        CrashLogStore.install(applicationContext)
        // Edge-to-edge drawing so content flows cleanly behind translucent
        // system bars (matches Mihon on both 3-button and gesture navigation).
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = true
        }
        handleNotificationIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val route = intent.getStringExtra(AppUpdatePlatformBridge.EXTRA_NOTIFICATION_ROUTE)
        if (!route.isNullOrBlank()) {
            AppUpdatePlatformBridge.setPendingRoute(route)
            appUpdatesChannel?.invokeMethod("onNotificationRoute", route)
        }
    }

    private fun handleNotificationIntent(intent: Intent?) {
        val route = intent?.getStringExtra(AppUpdatePlatformBridge.EXTRA_NOTIFICATION_ROUTE)
        if (!route.isNullOrBlank()) {
            AppUpdatePlatformBridge.setPendingRoute(route)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SECURITY_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecureScreen" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        readerChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            READER_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setVolumeKeyNavigation" -> {
                        volumeKeyNavigation = call.argument<Boolean>("enabled") ?: false
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        mihonChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NativeMihonBridge.CHANNEL_NAME,
        ).also { channel ->
            channel.setMethodCallHandler(NativeMihonBridge(application))
        }

        val bridge = AppUpdatePlatformBridge(
            application = application,
            activityProvider = { this },
        )
        appUpdateBridge = bridge
        appUpdatesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AppUpdatePlatformBridge.CHANNEL_NAME,
        ).also { channel ->
            channel.setMethodCallHandler(bridge)
        }

        diagnosticsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DIAGNOSTICS_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "openWebView" -> {
                        val url = call.argument<String>("url")?.trim().orEmpty()
                        if (!url.startsWith("http://", true) && !url.startsWith("https://", true)) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val title = call.argument<String>("title") ?: ""
                        val ua = call.argument<String>("userAgent") ?: ""
                        pendingWebViewResult?.success(false)
                        pendingWebViewResult = result
                        val intent = Intent(this, WebViewActivity::class.java).apply {
                            putExtra(WebViewActivity.EXTRA_URL, url)
                            putExtra(WebViewActivity.EXTRA_TITLE, title)
                            putExtra(WebViewActivity.EXTRA_USER_AGENT, ua)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_WEBVIEW)
                    }
                    "readCrashLogs" -> {
                        result.success(CrashLogStore.readLogs())
                    }
                    "clearCrashLogs" -> {
                        CrashLogStore.clearLogs()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_WEBVIEW) {
            val cb = pendingWebViewResult
            pendingWebViewResult = null
            cb?.success(true)
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        readerChannel?.setMethodCallHandler(null)
        readerChannel = null
        mihonChannel?.setMethodCallHandler(null)
        mihonChannel = null
        appUpdatesChannel?.setMethodCallHandler(null)
        appUpdatesChannel = null
        diagnosticsChannel?.setMethodCallHandler(null)
        diagnosticsChannel = null
        pendingWebViewResult?.success(false)
        pendingWebViewResult = null
        appUpdateBridge = null
        volumeKeyNavigation = false
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (appUpdateBridge?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun isVolumeKey(keyCode: Int): Boolean =
        keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN

    // Flutter forwards key events to the framework first; events it does not
    // handle come back here. Consume volume keys only while the reader asked
    // for it, so the system volume works normally everywhere else.
    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (volumeKeyNavigation && isVolumeKey(keyCode)) {
            val direction = if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
            readerChannel?.invokeMethod("volumeKey", direction)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (volumeKeyNavigation && isVolumeKey(keyCode)) {
            return true
        }
        return super.onKeyUp(keyCode, event)
    }
}
