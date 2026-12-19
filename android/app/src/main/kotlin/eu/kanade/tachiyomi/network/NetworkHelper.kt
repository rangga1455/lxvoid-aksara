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
import java.util.concurrent.TimeUnit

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

    fun defaultUserAgentProvider(): String = userAgent.value

    fun updateUserAgent(customUa: String?) {
        val trimmed = customUa?.trim().orEmpty()
        userAgent.value = if (trimmed.isNotEmpty()) trimmed else DEFAULT_MOBILE_USER_AGENT
    }

    fun updateDohProvider(providerCode: String) {
        dohDns.setProvider(providerCode)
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
                .addInterceptor(CloudflareInterceptor())
        }

    val client: OkHttpClient by lazy {
        baseClientBuilder.build()
    }

    @Deprecated("The regular client handles requests; kept for extension ABI compatibility")
    val cloudflareClient: OkHttpClient
        get() = client
}
