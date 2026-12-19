package com.lxvoid.aksara.mihon

import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.dnsoverhttps.DnsOverHttps
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Resilient multi-provider DNS-over-HTTPS (DoH) resolver for native Android
 * Mihon extensions.
 *
 * Designed to work on Indonesian ISPs (Telkomsel, IndiHome, XL, Tri, Indosat)
 * even when Android's Private DNS is turned OFF:
 * 1. Uses IP-literal DoH endpoints (`1.1.1.1`, `8.8.8.8`, `9.9.9.9`,
 *    `94.140.14.14`) so there is NO SNI hostname for ISP DPI to block and zero
 *    dependency on the system DNS resolver.
 * 2. Automatically falls back across healthy DoH providers if the preferred
 *    provider is blocked/throttled, remembering the last working provider.
 * 3. Caches resolved IPv4 addresses in memory for 5 minutes to keep extension
 *    browsing and image loading snappy.
 */
class NativeDohDns : Dns {
    private data class CacheEntry(
        val addresses: List<InetAddress>,
        val expiresAtMs: Long,
    )

    private val bootstrapClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(6, TimeUnit.SECONDS)
            .readTimeout(6, TimeUnit.SECONDS)
            .callTimeout(8, TimeUnit.SECONDS)
            .build()
    }

    private val cache = ConcurrentHashMap<String, CacheEntry>()

    @Volatile
    private var providerCode: String = "cloudflare"

    @Volatile
    private var delegates: List<Dns> = emptyList()

    @Volatile
    private var lastWorkingIndex: Int = 0

    init {
        delegates = buildFallbackChain(providerCode)
    }

    fun setProvider(code: String) {
        val normalized = code.trim().lowercase()
        if (normalized == providerCode && (normalized == "none" || delegates.isNotEmpty())) {
            return
        }
        providerCode = normalized
        lastWorkingIndex = 0
        cache.clear()
        delegates = buildFallbackChain(normalized)
    }

    private fun buildSingle(url: String, vararg bootstrapIps: String): Dns {
        val hosts = bootstrapIps.map { InetAddress.getByName(it) }.toTypedArray()
        return DnsOverHttps.Builder()
            .client(bootstrapClient)
            .url(url.toHttpUrl())
            .bootstrapDnsHosts(*hosts)
            .includeIPv6(false)
            .build()
    }

    private fun buildFallbackChain(code: String): List<Dns> {
        if (code == "none") return emptyList()

        val cloudflareIp = buildSingle("https://1.1.1.1/dns-query", "1.1.1.1", "1.0.0.1")
        val googleIp = buildSingle("https://8.8.8.8/dns-query", "8.8.8.8", "8.8.4.4")
        val quad9Ip = buildSingle("https://9.9.9.9/dns-query", "9.9.9.9", "149.112.112.112")
        val adguardIp = buildSingle("https://94.140.14.14/dns-query", "94.140.14.14", "94.140.15.15")

        return when (code) {
            "google" -> listOf(googleIp, cloudflareIp, quad9Ip, adguardIp)
            "quad9" -> listOf(quad9Ip, googleIp, cloudflareIp, adguardIp)
            "adguard" -> listOf(adguardIp, googleIp, cloudflareIp, quad9Ip)
            else -> listOf(cloudflareIp, googleIp, quad9Ip, adguardIp)
        }
    }

    override fun lookup(hostname: String): List<InetAddress> {
        val lower = hostname.trim().lowercase()
        if (lower.isEmpty() ||
            lower == "localhost" ||
            lower == "127.0.0.1" ||
            lower == "::1" ||
            lower.endsWith(".local")
        ) {
            return Dns.SYSTEM.lookup(hostname)
        }

        // Fast-path IP literals without hitting DoH.
        if (lower.matches(Regex("""^\d{1,3}(\.\d{1,3}){3}$""")) || lower.contains(':')) {
            return Dns.SYSTEM.lookup(hostname)
        }

        val chain = delegates
        if (chain.isEmpty()) {
            return Dns.SYSTEM.lookup(hostname)
        }

        val now = System.currentTimeMillis()
        val cached = cache[lower]
        if (cached != null && cached.expiresAtMs > now && cached.addresses.isNotEmpty()) {
            return cached.addresses
        }

        val startIdx = lastWorkingIndex.coerceIn(0, chain.lastIndex)
        for (offset in chain.indices) {
            val idx = (startIdx + offset) % chain.size
            try {
                val resolved = chain[idx].lookup(hostname)
                if (resolved.isNotEmpty()) {
                    lastWorkingIndex = idx
                    if (cache.size >= 512) cache.clear()
                    cache[lower] = CacheEntry(resolved, now + 5 * 60_000L)
                    return resolved
                }
            } catch (_: Exception) {
                // Try next DoH provider in chain before touching ISP system DNS.
            }
        }

        return try {
            Dns.SYSTEM.lookup(hostname)
        } catch (e: UnknownHostException) {
            throw e
        }
    }
}
