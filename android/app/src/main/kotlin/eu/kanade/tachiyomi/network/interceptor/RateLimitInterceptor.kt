@file:JvmName("RateLimitInterceptorKt")

package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.util.ArrayDeque
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

class RateLimitInterceptor(
    private val host: String?,
    private val permits: Int,
    private val rateLimitMillis: Long,
) : Interceptor {
    private val requestQueue = ArrayDeque<Long>(permits.coerceAtLeast(1))
    private val fairLock = Semaphore(1, true)

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        if (host != null && !request.url.host.equals(host, ignoreCase = true)) {
            return chain.proceed(request)
        }

        val safePermits = permits.coerceAtLeast(1)
        val safePeriod = rateLimitMillis.coerceAtLeast(1L)

        var waitMillis = 0L
        fairLock.acquire()
        try {
            val now = System.nanoTime() / 1_000_000L
            while (requestQueue.size >= safePermits) {
                val oldest = requestQueue.peekFirst() ?: break
                val elapsed = now - oldest
                if (elapsed >= safePeriod) {
                    requestQueue.pollFirst()
                } else {
                    waitMillis = safePeriod - elapsed
                    break
                }
            }
            if (waitMillis > 0L) {
                try {
                    Thread.sleep(waitMillis)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                }
                val afterSleep = System.nanoTime() / 1_000_000L
                while (requestQueue.size >= safePermits) {
                    requestQueue.pollFirst()
                }
                requestQueue.addLast(afterSleep)
            } else {
                requestQueue.addLast(now)
            }
        } finally {
            fairLock.release()
        }

        return chain.proceed(request)
    }
}

fun OkHttpClient.Builder.rateLimit(
    permits: Int,
    period: Long = 1,
    unit: TimeUnit = TimeUnit.SECONDS,
): OkHttpClient.Builder = addInterceptor(
    RateLimitInterceptor(null, permits, unit.toMillis(period)),
)

fun OkHttpClient.Builder.rateLimit(
    permits: Int,
    period: Duration = 1.seconds,
): OkHttpClient.Builder = addInterceptor(
    RateLimitInterceptor(null, permits, period.inWholeMilliseconds),
)
