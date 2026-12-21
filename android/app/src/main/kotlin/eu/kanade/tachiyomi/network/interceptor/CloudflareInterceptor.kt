package eu.kanade.tachiyomi.network.interceptor

import eu.kanade.tachiyomi.network.NetworkHelper
import okhttp3.CacheControl
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Lightweight pass-through interceptor keeping Mihon ABI compatibility.
 * Does not automate CAPTCHA solving; returns the server response transparently
 * while:
 * 1. Enforcing `CacheControl.FORCE_NETWORK` during explicit refresh / post-WebView
 *    reloads so stale cached login pages or pre-update chapter lists are never
 *    served from OkHttp's disk cache.
 * 2. Detecting login-wall redirects (e.g. `302 -> /login/`) and Cloudflare
 *    challenges so callers can surface an actionable "Open in WebView" prompt
 *    instead of silently showing "0 chapters" / "0 pages".
 * 3. Marking error, login-redirect, and challenge responses `no-store` so they
 *    never poison OkHttp's HTTP cache.
 */
class CloudflareInterceptor(
    private val networkHelper: NetworkHelper? = null,
) : Interceptor {
    companion object {
        private val LOGIN_PATH_REGEX = Regex(
            "(?:^|/)(?:wp-login\\.php|login|log-in|signin|sign-in|masuk|auth/login|account/login|member/login)(?:/|$|\\?)",
            RegexOption.IGNORE_CASE,
        )

        internal fun looksLikeLoginUrl(url: String): Boolean {
            return LOGIN_PATH_REGEX.containsMatchIn(url)
        }
    }

    override fun intercept(chain: Interceptor.Chain): Response {
        val originalRequest = chain.request()
        val origHost = originalRequest.url.host
        val origUrl = originalRequest.url.toString()

        val effectiveRequest = if (networkHelper?.shouldBypassCache(origHost) == true) {
            originalRequest.newBuilder()
                .cacheControl(CacheControl.FORCE_NETWORK)
                .build()
        } else {
            originalRequest
        }

        val response = chain.proceed(effectiveRequest)
        val finalUrl = response.request.url.toString()
        val locationHeader = response.header("Location").orEmpty()
        val origWasLogin = looksLikeLoginUrl(origUrl)

        val redirectedToLogin = !origWasLogin && (
            looksLikeLoginUrl(finalUrl) ||
                (response.isRedirect && looksLikeLoginUrl(locationHeader))
            )
        if (redirectedToLogin) {
            val target = if (looksLikeLoginUrl(finalUrl)) finalUrl else locationHeader
            networkHelper?.recordAuthSignal(origHost, "LOGIN_REQUIRED", target)
            return stripCaching(response)
        }

        val cfMitigated = response.header("cf-mitigated").orEmpty().lowercase()
        val serverHdr = response.header("server").orEmpty().lowercase()
        val isCloudflareChallenge =
            cfMitigated.contains("challenge") ||
                ((response.code == 403 || response.code == 503) && serverHdr.contains("cloudflare"))
        if (isCloudflareChallenge) {
            networkHelper?.recordAuthSignal(origHost, "CLOUDFLARE", finalUrl)
            return stripCaching(response)
        }

        if (!response.isSuccessful) {
            return stripCaching(response)
        }

        return response
    }

    private fun stripCaching(response: Response): Response {
        return response.newBuilder()
            .header("Cache-Control", "no-store, no-cache, must-revalidate")
            .removeHeader("Expires")
            .removeHeader("Pragma")
            .build()
    }
}
