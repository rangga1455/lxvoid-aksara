package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response

/**
 * Lightweight pass-through interceptor keeping Mihon ABI compatibility.
 * Does not automate CAPTCHA solving; returns the server response transparently
 * so higher layers can present a clear Cloudflare / HTTP status message.
 */
class CloudflareInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        return chain.proceed(chain.request())
    }
}
