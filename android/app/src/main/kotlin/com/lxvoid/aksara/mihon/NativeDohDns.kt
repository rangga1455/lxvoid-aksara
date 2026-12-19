package com.lxvoid.aksara.mihon

import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.dnsoverhttps.DnsOverHttps
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit

/**
 * Dynamic DNS-over-HTTPS (DoH) resolver for native Android Mihon extensions,
 * kept in sync with Flutter's `DohProviderOption` setting so ISP-blocked manga
 * hosts (e.g. Telkomsel / IndiHome Internet Positif) resolve cleanly without a VPN.
 */
class NativeDohDns : Dns {
    private val bootstrapClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(8, TimeUnit.SECONDS)
            .readTimeout(8, TimeUnit.SECONDS)
            .build()
    }

    @Volatile
    private var providerCode: String = "cloudflare"

    @Volatile
    private var delegate: Dns? = null

    init {
        delegate = buildDelegate(providerCode)
    }

    fun setProvider(code: String) {
        val normalized = code.trim().lowercase()
        if (normalized == providerCode && delegate != null) return
        providerCode = normalized
        delegate = buildDelegate(normalized)
    }

    private fun buildDelegate(code: String): Dns? {
        return when (code) {
            "none" -> null
            "google" -> DnsOverHttps.Builder()
                .client(bootstrapClient)
                .url("https://dns.google/dns-query".toHttpUrl())
                .bootstrapDnsHosts(
                    InetAddress.getByName("8.8.8.8"),
                    InetAddress.getByName("8.8.4.4"),
                )
                .includeIPv6(false)
                .build()
            "quad9" -> DnsOverHttps.Builder()
                .client(bootstrapClient)
                .url("https://dns.quad9.net/dns-query".toHttpUrl())
                .bootstrapDnsHosts(
                    InetAddress.getByName("9.9.9.9"),
                    InetAddress.getByName("149.112.112.112"),
                )
                .includeIPv6(false)
                .build()
            "adguard" -> DnsOverHttps.Builder()
                .client(bootstrapClient)
                .url("https://dns.adguard-dns.com/dns-query".toHttpUrl())
                .bootstrapDnsHosts(
                    InetAddress.getByName("94.140.14.14"),
                    InetAddress.getByName("94.140.15.15"),
                )
                .includeIPv6(false)
                .build()
            else -> DnsOverHttps.Builder()
                .client(bootstrapClient)
                .url("https://cloudflare-dns.com/dns-query".toHttpUrl())
                .bootstrapDnsHosts(
                    InetAddress.getByName("1.1.1.1"),
                    InetAddress.getByName("1.0.0.1"),
                )
                .includeIPv6(false)
                .build()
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

        val doh = delegate ?: return Dns.SYSTEM.lookup(hostname)
        return try {
            val resolved = doh.lookup(hostname)
            if (resolved.isNotEmpty()) resolved else Dns.SYSTEM.lookup(hostname)
        } catch (_: Exception) {
            try {
                Dns.SYSTEM.lookup(hostname)
            } catch (e: UnknownHostException) {
                throw e
            }
        }
    }
}
