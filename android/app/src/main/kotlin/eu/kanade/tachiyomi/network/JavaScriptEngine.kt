package eu.kanade.tachiyomi.network

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.WebView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.json.JSONTokener
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Evaluates JavaScript snippets for Mihon extensions that rely on
 * `JavaScriptEngine` (e.g. obfuscated image URL or token scripts) using
 * Android's built-in WebView JS runtime with zero extra native binaries.
 */
class JavaScriptEngine(private val context: Context) {

    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("UNCHECKED_CAST")
    suspend fun <T> evaluate(script: String): T {
        return withTimeout(15_000L) {
            withContext(Dispatchers.Main.immediate) {
                val webView = WebView(context.applicationContext)
                try {
                    webView.settings.javaScriptEnabled = true
                    webView.settings.allowFileAccess = false
                    webView.settings.allowContentAccess = false
                    suspendCancellableCoroutine { cont ->
                        cont.invokeOnCancellation {
                            runCatching { webView.destroy() }
                        }
                        webView.evaluateJavascript(script) { rawResult ->
                            if (!cont.isActive) return@evaluateJavascript
                            try {
                                val parsed = decodeWebViewJsResult(rawResult)
                                cont.resume(parsed as T)
                            } catch (e: Throwable) {
                                cont.resumeWithException(e)
                            }
                        }
                    }
                } finally {
                    runCatching { webView.destroy() }
                }
            }
        }
    }

    private fun decodeWebViewJsResult(raw: String?): Any? {
        if (raw == null || raw == "null" || raw == "undefined") return null
        return runCatching { JSONTokener(raw).nextValue() }.getOrElse { raw }
    }
}
