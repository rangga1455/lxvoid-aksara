package eu.kanade.tachiyomi.network

import android.content.Context
import android.content.SharedPreferences
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.net.CookieStore
import java.net.HttpCookie
import java.net.URI
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

class PersistentCookieStore(context: Context) : CookieStore {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("mihon_cookie_store", Context.MODE_PRIVATE)
    private val cookieMap = ConcurrentHashMap<String, MutableList<Cookie>>()
    private val lock = ReentrantLock()

    init {
        for ((host, raw) in prefs.all) {
            val encodedSet = (raw as? Set<*>)?.filterIsInstance<String>() ?: continue
            val url = "https://$host".toHttpUrlOrNull() ?: continue
            val parsed = encodedSet.mapNotNull { Cookie.parse(url, it) }
                .filterNot { hasExpired(it) }
                .toMutableList()
            if (parsed.isNotEmpty()) {
                cookieMap[host] = parsed
            }
        }
    }

    fun addAll(url: HttpUrl, cookies: List<Cookie>) {
        lock.withLock {
            val host = url.host.lowercase()
            val existing = cookieMap.getOrPut(host) { mutableListOf() }
            val byKey = LinkedHashMap<String, Cookie>()
            for (c in existing) {
                if (!hasExpired(c)) byKey["${c.name}|${c.domain}|${c.path}"] = c
            }
            for (c in cookies) {
                val key = "${c.name}|${c.domain}|${c.path}"
                // Remove older host-only / domain-variant copies with the same name so
                // fresh WebView login or Cloudflare cookies cleanly replace stale ones.
                byKey.entries.removeAll { it.value.name == c.name && it.key != key }
                if (hasExpired(c)) {
                    byKey.remove(key)
                } else {
                    byKey[key] = c
                }
            }
            val updated = byKey.values.toMutableList()
            cookieMap[host] = updated
            saveHostToDisk(host, updated)
        }
    }

    fun get(url: HttpUrl): List<Cookie> {
        return lock.withLock {
            val now = System.currentTimeMillis()
            val result = mutableListOf<Cookie>()
            for ((_, list) in cookieMap) {
                for (cookie in list) {
                    if (cookie.expiresAt > now && cookie.matches(url)) {
                        result.add(cookie)
                    }
                }
            }
            result
        }
    }

    fun getStoredCookies(): List<Cookie> = lock.withLock {
        val now = System.currentTimeMillis()
        cookieMap.values.flatten().filter { it.expiresAt > now }
    }

    fun remove(uri: URI) {
        val host = uri.host ?: return
        lock.withLock {
            cookieMap.remove(host)
            prefs.edit().remove(host).apply()
        }
    }

    override fun add(uri: URI?, cookie: HttpCookie?) {
        if (uri == null || cookie == null) return
        val httpUrl = uri.toString().toHttpUrlOrNull() ?: return
        val okCookie = toCookie(cookie, httpUrl.host) ?: return
        addAll(httpUrl, listOf(okCookie))
    }

    override fun get(uri: URI?): List<HttpCookie> {
        if (uri == null) return emptyList()
        val httpUrl = uri.toString().toHttpUrlOrNull() ?: return emptyList()
        return get(httpUrl).map { toHttpCookie(it) }
    }

    override fun getCookies(): List<HttpCookie> =
        getStoredCookies().map { toHttpCookie(it) }

    override fun getURIs(): List<URI> =
        cookieMap.keys.mapNotNull { runCatching { URI("https://$it") }.getOrNull() }

    override fun remove(uri: URI?, cookie: HttpCookie?): Boolean {
        if (uri == null || cookie == null) return false
        val host = uri.host ?: return false
        return lock.withLock {
            val list = cookieMap[host] ?: return@withLock false
            val removed = list.removeAll { it.name == cookie.name }
            if (removed) saveHostToDisk(host, list)
            removed
        }
    }

    override fun removeAll(): Boolean = lock.withLock {
        val hadAny = cookieMap.isNotEmpty()
        cookieMap.clear()
        prefs.edit().clear().apply()
        hadAny
    }

    private fun saveHostToDisk(host: String, cookies: List<Cookie>) {
        val persistent = cookies
            .filter { it.persistent && !hasExpired(it) }
            .map { it.toString() }
            .toSet()
        if (persistent.isEmpty()) {
            prefs.edit().remove(host).apply()
        } else {
            prefs.edit().putStringSet(host, persistent).apply()
        }
    }

    private fun hasExpired(cookie: Cookie): Boolean =
        cookie.expiresAt <= System.currentTimeMillis()

    private fun toCookie(cookie: HttpCookie, defaultHost: String): Cookie? {
        return runCatching {
            val builder = Cookie.Builder()
                .name(cookie.name)
                .value(cookie.value)
                .domain((cookie.domain ?: defaultHost).removePrefix("."))
                .path(cookie.path ?: "/")
            if (cookie.maxAge > 0) {
                builder.expiresAt(System.currentTimeMillis() + cookie.maxAge * 1000L)
            }
            if (cookie.secure) builder.secure()
            if (cookie.isHttpOnly) builder.httpOnly()
            builder.build()
        }.getOrNull()
    }

    private fun toHttpCookie(cookie: Cookie): HttpCookie {
        return HttpCookie(cookie.name, cookie.value).apply {
            domain = cookie.domain
            path = cookie.path
            secure = cookie.secure
            isHttpOnly = cookie.httpOnly
            val remainingSec = (cookie.expiresAt - System.currentTimeMillis()) / 1000L
            if (remainingSec > 0) maxAge = remainingSec
        }
    }
}

class PersistentCookieJar(val store: PersistentCookieStore) : CookieJar {
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        store.addAll(url, cookies)
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        return store.get(url)
    }
}

class MemoryCookieJar : CookieJar {
    private val cache = LinkedHashSet<Cookie>()

    @Synchronized
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        for (c in cookies) {
            cache.removeAll { it.name == c.name && it.domain == c.domain && it.path == c.path }
            if (c.expiresAt > System.currentTimeMillis()) {
                cache.add(c)
            }
        }
    }

    @Synchronized
    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val now = System.currentTimeMillis()
        cache.removeAll { it.expiresAt <= now }
        return cache.filter { it.matches(url) }
    }

    @Synchronized
    fun clear() {
        cache.clear()
    }
}
