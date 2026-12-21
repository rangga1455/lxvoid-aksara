package eu.kanade.tachiyomi.network

import android.content.Context
import com.lxvoid.aksara.mihon.NativeDohDns
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import okhttp3.Cache
import okhttp3.OkHttpClient
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

data class HostAuthSignal(
    val type: String,
    val redirectUrl: String,
    val recordedAtMs: Long,
)

class NetworkHelper(private val context: Context) {
    companion object {
        const val DEFAULT_MOBILE_USER_AGENT =
            "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    }

    val cookieStore: PersistentCookieStore = PersistentCookieStore(context.applicationContext)
    val dohDns: NativeDohDns = NativeDohDns()

    private val userAgent = MutableStateFlow(DEFAULT_MOBILE_USER_AGENT)
    val userAgentFlow: StateFlow<String> = userAgent.asStateFlow()

    private val bypassCacheUntilByHost = ConcurrentHashMap<String, Long>()
    private val authSignalsByHost = ConcurrentHashMap<String, HostAuthSignal>()

    fun defaultUserAgentProvider(): String = userAgent.value

    fun updateUserAgent(customUa: String?) {
        val trimmed = customUa?.trim().orEmpty()
        userAgent.value = if (trimmed.isNotEmpty()) trimmed else DEFAULT_MOBILE_USER_AGENT
    }

    fun updateDohProvider(providerCode: String) {
        dohDns.setProvider(providerCode)
    }

    fun markHostBypassCache(host: String, durationMs: Long = 15_000L) {
        val normalized = host.trim().lowercase()
        if (normalized.isEmpty()) return
        val until = System.currentTimeMillis() + durationMs.coerceAtLeast(1_000L)
        bypassCacheUntilByHost[normalized] = until
        val apex = normalized.removePrefix("www.")
        if (apex != normalized) {
            bypassCacheUntilByHost[apex] = until
        }
    }

    fun shouldBypassCache(host: String): Boolean {
        val normalized = host.trim().lowercase()
        val now = System.currentTimeMillis()
        val direct = bypassCacheUntilByHost[normalized]
        if (direct != null && direct > now) return true
        val apex = normalized.removePrefix("www.")
        val apexUntil = bypassCacheUntilByHost[apex]
        return apexUntil != null && apexUntil > now
    }

    fun recordAuthSignal(host: String, type: String, redirectUrl: String) {
        val normalized = host.trim().lowercase()
        if (normalized.isEmpty()) return
        val signal = HostAuthSignal(
            type = type,
            redirectUrl = redirectUrl,
            recordedAtMs = System.currentTimeMillis(),
        )
        authSignalsByHost[normalized] = signal
        val apex = normalized.removePrefix("www.")
        if (apex != normalized) {
            authSignalsByHost[apex] = signal
        }
    }

    fun consumeRecentAuthSignal(host: String, maxAgeMs: Long = 20_000L): HostAuthSignal? {
        val normalized = host.trim().lowercase()
        if (normalized.isEmpty()) return null
        val now = System.currentTimeMillis()
        val direct = authSignalsByHost.remove(normalized)
        val apex = normalized.removePrefix("www.")
        val fallback = if (apex != normalized) authSignalsByHost.remove(apex) else null
        val chosen = direct ?: fallback ?: return null
        return if ((now - chosen.recordedAtMs) <= maxAgeMs) chosen else null
    }

    fun clearAuthSignal(host: String) {
        val normalized = host.trim().lowercase()
        if (normalized.isEmpty()) return
        authSignalsByHost.remove(normalized)
        val apex = normalized.removePrefix("www.")
        if (apex != normalized) authSignalsByHost.remove(apex)
    }

    fun clearHttpCache() {
        runCatching { client.cache?.evictAll() }
    }

    private val baseClientBuilder: OkHttpClient.Builder
        get() {
            val cacheDir = File(context.cacheDir, "mihon_http_cache")
            return OkHttpClient.Builder()
                .cookieJar(PersistentCookieJar(cookieStore))
                .dns(dohDns)
                .cache(Cache(cacheDir, 25L * 1024 * 1024))
                .connectTimeout(30, TimeUnit.SECONDS)
                .readTimeout(30, TimeUnit.SECONDS)
                .callTimeout(2, TimeUnit.MINUTES)
                .addInterceptor(UncaughtExceptionInterceptor())
                .addInterceptor(UserAgentInterceptor(::defaultUserAgentProvider))
                .addInterceptor(CloudflareInterceptor(this))
        }

    val client: OkHttpClient by lazy {
        baseClientBuilder.build()
    }

    @Deprecated("The regular client handles requests; kept for extension ABI compatibility")
    val cloudflareClient: OkHttpClient
        get() = client
}
