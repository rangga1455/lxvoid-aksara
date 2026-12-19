package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException

/**
 * Wraps non-IOException throwables from downstream interceptors into IOException
 * so OkHttp's async dispatcher never crashes with an uncaught exception.
 * Also required in `NetworkHelper.client` by `extensions-lib` 1.6+ sources.
 */
class UncaughtExceptionInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        return try {
            chain.proceed(chain.request())
        } catch (e: Exception) {
            if (e is IOException) throw e
            throw IOException(e)
        }
    }
}
