package com.lxvoid.aksara.mihon

import android.app.Application
import android.content.Context
import android.util.Log
import android.util.LruCache
import com.lxvoid.aksara.CrashLogStore
import eu.kanade.tachiyomi.network.GET
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.online.HttpSource
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import okhttp3.CacheControl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import org.jsoup.Jsoup
import org.jsoup.parser.Parser
import java.io.File
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Flutter `MethodChannel` bridge (`com.lxvoid.aksara/mihon`) connecting Dart
 * (`NativeMihonBridgeService` / `NativeMihonSource`) with the native Android
 * Mihon extension runtime (`NativeMihonLoader`, `NativeImageProxyServer`,
 * `NativePreferenceHelper`).
 */
class NativeMihonBridge(private val application: Application) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "com.lxvoid.aksara/mihon"
        private const val TAG = "NativeMihonBridge"
        private const val WP_TAXONOMY_TTL_MS = 30L * 60L * 1000L
        private const val WP_MAX_PAGES_PER_TAXONOMY = 4
        private const val PREFETCH_CHAPTERS_TTL_MS = 25_000L
        private const val MEMO_PREFS_NAME = "mihon_memo_cache"
        private const val MEMO_MANGA_KEY = "manga_memos"
        private const val MEMO_CHAPTER_KEY = "chapter_memos"
        private const val MAX_PERSISTED_MANGA_MEMOS = 256
        private const val MAX_PERSISTED_CHAPTER_MEMOS = 512

        // Shared across foreground & background WorkManager engines so SManga/SChapter
        // memos and per-manga update locks stay consistent process-wide.
        private val mangaMemoCache = LruCache<String, JsonObject>(512)
        private val chapterMemoCache = LruCache<String, JsonObject>(1024)
        private val mangaUpdateLocks = ConcurrentHashMap<String, Mutex>()
        private val memoDiskLock = Any()
        @Volatile
        private var memoLoadedFromDisk = false
        private val memoJson = Json { ignoreUnknownKeys = true; isLenient = true }
    }

    private data class PrefetchedChapters(
        val fetchedAtMs: Long,
        val chapters: List<SChapter>,
    )

    private data class WpTerm(
        val id: Int,
        val name: String,
        val link: String,
        val count: Int,
    )

    private data class WpTaxonomyCache(
        val fetchedAtMs: Long,
        val categories: List<WpTerm>,
        val tags: List<WpTerm>,
        val categoryById: Map<Int, WpTerm>,
        val tagById: Map<Int, WpTerm>,
    )

    private data class WpFilterPlan(
        val sortPos: Int?,
        val categoryGroupPos: Int?,
        val categoryByChildPos: Map<Int, WpTerm>,
        val tagGroupPos: Int?,
        val tagByChildPos: Map<Int, WpTerm>,
    )

    private data class WpSearchSelection(
        val includeCategories: List<WpTerm>,
        val excludeCategories: List<WpTerm>,
        val includeTags: List<WpTerm>,
        val excludeTags: List<WpTerm>,
        val sortIndex: Int?,
        val sortAscending: Boolean,
    ) {
        val hasTaxonomy: Boolean
            get() = includeCategories.isNotEmpty() ||
                excludeCategories.isNotEmpty() ||
                includeTags.isNotEmpty() ||
                excludeTags.isNotEmpty()

        val hasCustomSort: Boolean
            get() = sortIndex != null && !(sortIndex == 0 && !sortAscending)

        val isActive: Boolean get() = hasTaxonomy || hasCustomSort

        val singleSimpleTerm: WpTerm?
            get() {
                if (hasCustomSort) return null
                if (excludeCategories.isNotEmpty() || excludeTags.isNotEmpty()) return null
                if (includeCategories.size == 1 && includeTags.isEmpty()) {
                    return includeCategories.first()
                }
                if (includeTags.size == 1 && includeCategories.isEmpty()) {
                    return includeTags.first()
                }
                return null
            }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val prefetchedChaptersCache = ConcurrentHashMap<String, PrefetchedChapters>()
    private val wpTaxonomyCache = ConcurrentHashMap<String, WpTaxonomyCache>()
    private val wpFilterPlans = ConcurrentHashMap<String, WpFilterPlan>()
    private val wpEnrichableCache = ConcurrentHashMap<String, Boolean>()

    init {
        NativeMihonLoader.ensureInitialized(application)
        scope.launch {
            runCatching { loadPersistedMemosIfNeeded() }
            runCatching { NativeImageProxyServer.ensureStarted() }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        scope.launch {
            try {
                NativeMihonLoader.awaitReady()
                val response: Any? = when (call.method) {
                    "syncNetworkConfig" -> {
                        val doh = call.argument<String>("dohProvider")
                        val ua = call.argument<String>("userAgent")
                        NativeMihonLoader.updateNetworkConfig(doh, ua)
                        null
                    }
                    "getProxyInfo" -> {
                        val base = NativeImageProxyServer.ensureStarted()
                        mapOf(
                            "origin" to NativeImageProxyServer.origin(),
                            "baseUrl" to base,
                        )
                    }
                    "listLoadedSources" -> NativeMihonLoader.listLoadedSources()
                    "installExtension" -> {
                        val pkgName = call.argument<String>("pkgName")
                            ?: throw IllegalArgumentException("pkgName wajib diisi")
                        val apkBytes = call.argument<ByteArray>("apkBytes")
                            ?: throw IllegalArgumentException("apkBytes wajib diisi")
                        NativeMihonLoader.installExtensionApk(pkgName, apkBytes)
                    }
                    "uninstallExtension" -> {
                        val pkgName = call.argument<String>("pkgName")
                            ?: throw IllegalArgumentException("pkgName wajib diisi")
                        NativeMihonLoader.uninstallExtension(pkgName)
                        null
                    }
                    "fetchPopular" -> {
                        val source = requireSource(call)
                        val page = call.argument<Int>("page") ?: 1
                        serializeMangasPage(source, source.getPopularManga(page))
                    }
                    "fetchLatest" -> {
                        val source = requireSource(call)
                        val page = call.argument<Int>("page") ?: 1
                        serializeMangasPage(source, source.getLatestUpdates(page))
                    }
                    "search" -> {
                        val source = requireSource(call)
                        val query = call.argument<String>("query") ?: ""
                        val page = call.argument<Int>("page") ?: 1
                        @Suppress("UNCHECKED_CAST")
                        val changes = call.argument<List<Map<String, Any?>>>("filters")

                        val wpSelection = if (source is HttpSource && !changes.isNullOrEmpty()) {
                            parseWpSearchSelection(source.id.toString(), changes)
                        } else {
                            null
                        }

                        if (wpSelection != null && wpSelection.isActive && source is HttpSource) {
                            val singleTerm = if (query.isBlank()) wpSelection.singleSimpleTerm else null
                            val resultPage = if (singleTerm != null) {
                                fetchOceanWpTaxonomyPage(source, page, singleTerm)
                            } else {
                                fetchWpPostsApiPage(source, page, query, wpSelection)
                            }
                            serializeMangasPage(source, resultPage)
                        } else {
                            val filterList = fetchReadyFilterList(source, maxWaitMs = 2_500L)
                            if (!changes.isNullOrEmpty()) {
                                applyFilterChanges(filterList, changes)
                            }
                            serializeMangasPage(source, source.getSearchManga(page, query, filterList))
                        }
                    }
                    "getFilters" -> {
                        val source = requireSource(call)
                        val forceRefresh = call.argument<Boolean>("forceRefresh") == true
                        val filterList = fetchReadyFilterList(
                            source,
                            forceRefresh = forceRefresh,
                            maxWaitMs = 5_000L,
                        )
                        val serialized = serializeFilterList(filterList).toMutableList()
                        val wpCandidate = source is HttpSource &&
                            isWpTaxonomyCandidate(source, filterList)
                        Log.i(
                            TAG,
                            "getFilters source=${source.name} (${source.id}) class=${source.javaClass.name} nativeCount=${filterList.size} wpCandidate=$wpCandidate",
                        )
                        if (wpCandidate && source is HttpSource) {
                            enrichOceanWpFilters(
                                source = source,
                                serialized = serialized,
                                nativeCount = filterList.size,
                                forceRefresh = forceRefresh,
                            )
                        }
                        serialized
                    }
                    "fetchMangaDetails" -> {
                        val source = requireSource(call)
                        val mUrl = call.argument<String>("mangaUrl") ?: ""
                        val forceRefresh = call.argument<Boolean>("forceRefresh") == true
                        val host = sourceHost(source)
                        if (forceRefresh && host.isNotEmpty()) {
                            NativeMihonLoader.networkHelper.markHostBypassCache(host, 12_000L)
                        }
                        if (host.isNotEmpty()) {
                            NativeMihonLoader.networkHelper.clearAuthSignal(host)
                        }
                        val smanga = SManga.create().apply {
                            url = mUrl
                            title = call.argument<String>("title") ?: ""
                            thumbnail_url = call.argument<String>("thumbnailUrl")
                            getMangaMemo("${source.id}::$mUrl")?.let { memo = it }
                        }
                        val isWp = source is HttpSource && isKnownOrCandidateWpSource(source)
                        val extraWpGenresDeferred = if (isWp && source is HttpSource) {
                            scope.async {
                                withTimeoutOrNull(3_500L) {
                                    fetchOceanWpPostTermNames(source, mUrl)
                                } ?: emptyList()
                            }
                        } else {
                            null
                        }
                        val lockKey = "${source.id}::$mUrl"
                        val mutex = mangaUpdateLocks.computeIfAbsent(lockKey) { Mutex() }
                        val detailed = mutex.withLock {
                            val update = source.getMangaUpdate(
                                manga = smanga,
                                chapters = emptyList(),
                                fetchManga = true,
                                fetchChapters = true,
                            )
                            val chList = update.chapters
                            if (chList != null) {
                                prefetchedChaptersCache[lockKey] = PrefetchedChapters(
                                    fetchedAtMs = System.currentTimeMillis(),
                                    chapters = chList,
                                )
                            } else {
                                prefetchedChaptersCache.remove(lockKey)
                            }
                            update.manga ?: source.getMangaDetails(smanga)
                        }
                        val extraWpGenres = extraWpGenresDeferred?.let {
                            runCatching { it.await() }.getOrDefault(emptyList())
                        }.orEmpty()
                        if (extraWpGenres.isNotEmpty()) {
                            mergeGenresIntoManga(detailed, extraWpGenres)
                        }
                        serializeManga(source, detailed, fallbackUrl = smanga.url, fallbackTitle = smanga.title)
                    }
                    "fetchChapters" -> {
                        val source = requireSource(call)
                        val mUrl = call.argument<String>("mangaUrl") ?: ""
                        val forceRefresh = call.argument<Boolean>("forceRefresh") == true
                        val lockKey = "${source.id}::$mUrl"
                        val host = sourceHost(source)

                        val prefetched = if (!forceRefresh) {
                            prefetchedChaptersCache.remove(lockKey)?.takeIf {
                                (System.currentTimeMillis() - it.fetchedAtMs) <= PREFETCH_CHAPTERS_TTL_MS
                            }?.chapters
                        } else {
                            prefetchedChaptersCache.remove(lockKey)
                            null
                        }

                        if (prefetched != null && prefetched.isEmpty() && host.isNotEmpty()) {
                            throwIfAuthSignalPresent(host)
                        }

                        var chapters = if (prefetched != null && prefetched.isNotEmpty()) {
                            prefetched
                        } else {
                            if (forceRefresh && host.isNotEmpty()) {
                                NativeMihonLoader.networkHelper.markHostBypassCache(host, 12_000L)
                            }
                            val smanga = SManga.create().apply {
                                url = mUrl
                                title = call.argument<String>("title") ?: ""
                                getMangaMemo(lockKey)?.let { memo = it }
                            }
                            val mutex = mangaUpdateLocks.computeIfAbsent(lockKey) { Mutex() }
                            mutex.withLock {
                                val update = source.getMangaUpdate(
                                    manga = smanga,
                                    chapters = emptyList(),
                                    fetchManga = false,
                                    fetchChapters = true,
                                )
                                update.chapters ?: source.getChapterList(smanga)
                            }
                        }

                        // If empty, check if an auth/login redirect or Cloudflare challenge happened.
                        // Otherwise bypass OkHttp's 10-minute cache and retry once for freshly uploaded chapters.
                        if (chapters.isEmpty() && host.isNotEmpty()) {
                            throwIfAuthSignalPresent(host)
                            if (!forceRefresh) {
                                NativeMihonLoader.networkHelper.markHostBypassCache(host, 12_000L)
                                val smanga = SManga.create().apply {
                                    url = mUrl
                                    title = call.argument<String>("title") ?: ""
                                    getMangaMemo(lockKey)?.let { memo = it }
                                }
                                val mutex = mangaUpdateLocks.computeIfAbsent(lockKey) { Mutex() }
                                chapters = mutex.withLock {
                                    val retryUpdate = source.getMangaUpdate(
                                        manga = smanga,
                                        chapters = emptyList(),
                                        fetchManga = false,
                                        fetchChapters = true,
                                    )
                                    retryUpdate.chapters ?: source.getChapterList(smanga)
                                }
                                if (chapters.isEmpty()) {
                                    throwIfAuthSignalPresent(host)
                                }
                            }
                        }
                        if (chapters.isEmpty() && source is HttpSource) {
                            val smanga = SManga.create().apply {
                                url = mUrl
                                title = call.argument<String>("title") ?: ""
                            }
                            val webUrl = runCatching { source.getMangaUrl(smanga) }.getOrDefault("")
                            probeAuthWallIfEmpty(source, webUrl)
                        }

                        chapters.map { ch -> serializeChapter(source, ch) }
                    }
                    "fetchChapterPages" -> {
                        val source = requireSource(call)
                        val rawChUrl = call.argument<String>("chapterUrl") ?: ""
                        val forceRefresh = call.argument<Boolean>("forceRefresh") == true
                        val chUrl = normalizeChapterUrlForSource(source, rawChUrl)
                        val host = sourceHost(source)
                        if (forceRefresh && host.isNotEmpty()) {
                            NativeMihonLoader.networkHelper.markHostBypassCache(host, 12_000L)
                        }
                        if (host.isNotEmpty()) {
                            NativeMihonLoader.networkHelper.clearAuthSignal(host)
                        }
                        val chapter = SChapter.create().apply {
                            url = chUrl
                            name = call.argument<String>("chapterName") ?: ""
                            getChapterMemo("${source.id}::$chUrl")?.let { memo = it }
                                ?: getChapterMemo("${source.id}::$rawChUrl")?.let { memo = it }
                        }
                        var pages = source.getPageList(chapter)
                        if (pages.isEmpty() && host.isNotEmpty()) {
                            throwIfAuthSignalPresent(host)
                            // Retry once bypassing OkHttp disk cache so newly uploaded / post-login chapters load immediately.
                            NativeMihonLoader.networkHelper.markHostBypassCache(host, 12_000L)
                            pages = source.getPageList(chapter)
                            if (pages.isEmpty()) {
                                throwIfAuthSignalPresent(host)
                            }
                        }
                        if (pages.isEmpty() && source is HttpSource) {
                            val webUrl = runCatching { source.getChapterUrl(chapter) }.getOrDefault("")
                            probeAuthWallIfEmpty(source, webUrl)
                        }
                        resolveAndSerializePages(source, pages)
                    }
                    "clearHttpCache" -> {
                        val sourceId = call.argument<String>("sourceId")
                        if (!sourceId.isNullOrBlank()) {
                            val src = NativeMihonLoader.getSource(sourceId)
                            val host = if (src != null) sourceHost(src) else ""
                            if (host.isNotEmpty()) {
                                NativeMihonLoader.networkHelper.markHostBypassCache(host, 15_000L)
                                NativeMihonLoader.networkHelper.clearAuthSignal(host)
                            }
                            prefetchedChaptersCache.keys.removeAll { it.startsWith("$sourceId::") }
                        }
                        NativeMihonLoader.networkHelper.clearHttpCache()
                        null
                    }
                    "getMangaWebUrl" -> {
                        val source = requireSource(call)
                        val mUrl = call.argument<String>("mangaUrl") ?: ""
                        if (source is HttpSource) {
                            val smanga = SManga.create().apply {
                                url = mUrl
                                title = call.argument<String>("title") ?: ""
                                getMangaMemo("${source.id}::$mUrl")?.let { memo = it }
                            }
                            runCatching { source.getMangaUrl(smanga) }.getOrNull()
                                ?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
                                ?: resolveRelativeWebUrl(source.baseUrl, mUrl)
                        } else {
                            ""
                        }
                    }
                    "getChapterWebUrl" -> {
                        val source = requireSource(call)
                        val rawChUrl = call.argument<String>("chapterUrl") ?: ""
                        val chUrl = normalizeChapterUrlForSource(source, rawChUrl)
                        if (source is HttpSource) {
                            val chapter = SChapter.create().apply {
                                url = chUrl
                                name = call.argument<String>("chapterName") ?: ""
                                getChapterMemo("${source.id}::$chUrl")?.let { memo = it }
                            }
                            runCatching { source.getChapterUrl(chapter) }.getOrNull()
                                ?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
                                ?: resolveRelativeWebUrl(source.baseUrl, chUrl)
                        } else {
                            ""
                        }
                    }
                    "getSourcePreferences" -> {
                        val source = requireSource(call)
                        if (source !is ConfigurableSource) {
                            emptyList<Map<String, Any?>>()
                        } else {
                            NativePreferenceHelper.getPreferences(application, source)
                        }
                    }
                    "updateSourcePreference" -> {
                        val source = requireSource(call)
                        if (source !is ConfigurableSource) {
                            throw IllegalStateException("Source ini tidak memiliki pengaturan.")
                        }
                        val position = call.argument<Int>("position") ?: -1
                        val value = call.argument<Any>("value")
                        NativePreferenceHelper.updatePreference(application, source, position, value)
                    }
                    else -> {
                        withContext(Dispatchers.Main) { result.notImplemented() }
                        return@launch
                    }
                }
                withContext(Dispatchers.Main) {
                    result.success(response)
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Method ${call.method} failed", t)
                val msg = t.message?.takeIf { it.isNotBlank() } ?: t.javaClass.simpleName
                CrashLogStore.append("NativeMihonBridge:${call.method}", msg, t)
                withContext(Dispatchers.Main) {
                    result.error("MIHON_ERROR", msg, Log.getStackTraceString(t))
                }
            }
        }
    }

    private fun requireSource(call: MethodCall): Source {
        val sourceId = call.argument<String>("sourceId")
            ?: throw IllegalArgumentException("sourceId wajib diisi")
        return NativeMihonLoader.getSource(sourceId)
            ?: throw IllegalStateException(
                "Extension untuk komik ini sedang tidak aktif atau belum terpasang ($sourceId).",
            )
    }

    private fun serializeMangasPage(source: Source, page: MangasPage): Map<String, Any?> {
        return mapOf(
            "hasNextPage" to page.hasNextPage,
            "mangas" to page.mangas.map { serializeManga(source, it) },
        )
    }

    private fun serializeManga(
        source: Source,
        manga: SManga,
        fallbackUrl: String = "",
        fallbackTitle: String = "",
    ): Map<String, Any?> {
        val rawUrl = runCatching { manga.url }.getOrDefault("").ifBlank { fallbackUrl }
        val rawTitle = runCatching { manga.title }.getOrDefault("").ifBlank { fallbackTitle }
        if (rawUrl.isNotBlank() && manga.memo.isNotEmpty()) {
            putMangaMemo("${source.id}::$rawUrl", manga.memo)
        }
        val rawThumb = manga.thumbnail_url.orEmpty()
        val proxiedThumb = if (rawThumb.isNotBlank() && source is HttpSource) {
            buildCoverProxyUrl(source.id.toString(), rawThumb)
        } else {
            rawThumb
        }
        return mapOf(
            "url" to rawUrl,
            "title" to rawTitle,
            "thumbnailUrl" to proxiedThumb,
            "rawThumbnailUrl" to rawThumb,
            "author" to (manga.author ?: ""),
            "artist" to (manga.artist ?: ""),
            "description" to (manga.description ?: ""),
            "genres" to (manga.getGenres() ?: emptyList()),
            "status" to manga.status,
            "realUrl" to ((source as? HttpSource)?.let {
                runCatching { it.getMangaUrl(manga) }.getOrNull()
            } ?: ""),
        )
    }

    private fun serializeChapter(source: Source, ch: SChapter): Map<String, Any?> {
        val chUrl = runCatching { ch.url }.getOrDefault("")
        if (chUrl.isNotBlank() && ch.memo.isNotEmpty()) {
            putChapterMemo("${source.id}::$chUrl", ch.memo)
        }
        return mapOf(
            "url" to chUrl,
            "name" to runCatching { ch.name }.getOrDefault(""),
            "chapterNumber" to ch.chapter_number.toDouble(),
            "scanlator" to (ch.scanlator ?: ""),
            "dateUpload" to ch.date_upload,
        )
    }

    private fun sourceHost(source: Source): String {
        val http = source as? HttpSource ?: return ""
        return http.baseUrl.toHttpUrlOrNull()?.host.orEmpty()
    }

    private fun resolveRelativeWebUrl(baseUrl: String, pathOrUrl: String): String {
        val trimmed = pathOrUrl.trim()
        if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) return trimmed
        val base = baseUrl.trimEnd('/')
        if (base.isEmpty()) return trimmed
        if (trimmed.isEmpty()) return "$base/"
        return if (trimmed.startsWith("/")) "$base$trimmed" else "$base/$trimmed"
    }

    private fun normalizeChapterUrlForSource(source: Source, rawUrl: String): String {
        val trimmed = rawUrl.trim()
        val http = source as? HttpSource ?: return trimmed
        if (!trimmed.startsWith("http://") && !trimmed.startsWith("https://")) {
            return trimmed
        }
        val base = http.baseUrl.trimEnd('/')
        if (base.isEmpty()) return trimmed
        val probe = SChapter.create().apply {
            url = trimmed
            name = ""
        }
        val built = runCatching { http.getChapterUrl(probe) }.getOrDefault("")
        // Only strip baseUrl when the extension concatenated baseUrl + fullUrl (producing http...http).
        if (built.indexOf("http", startIndex = 8) > 0) {
            val parsed = trimmed.toHttpUrlOrNull()
            if (parsed != null) {
                val path = parsed.encodedPath
                val query = parsed.encodedQuery
                val frag = parsed.encodedFragment
                return buildString {
                    append(path)
                    if (!query.isNullOrEmpty()) append('?').append(query)
                    if (!frag.isNullOrEmpty()) append('#').append(frag)
                }
            }
        }
        return trimmed
    }

    private fun throwIfAuthSignalPresent(host: String) {
        val signal = NativeMihonLoader.networkHelper.consumeRecentAuthSignal(host) ?: return
        when (signal.type) {
            "LOGIN_REQUIRED" -> throw IllegalStateException(
                "LOGIN_REQUIRED: Situs sumber mengalihkan ke halaman login (${signal.redirectUrl}). Buka WebView untuk masuk, lalu muat ulang.",
            )
            "CLOUDFLARE" -> throw IllegalStateException(
                "CLOUDFLARE_CHALLENGE: Situs sumber memerlukan verifikasi Cloudflare (${signal.redirectUrl}). Buka WebView lalu coba lagi.",
            )
        }
    }

    private suspend fun probeAuthWallIfEmpty(source: HttpSource, targetUrl: String) {
        if (!targetUrl.startsWith("http://") && !targetUrl.startsWith("https://")) return
        val result = withContext(Dispatchers.IO) {
            runCatching {
                val req = Request.Builder()
                    .url(targetUrl)
                    .headers(source.headers)
                    .cacheControl(CacheControl.FORCE_NETWORK)
                    .build()
                val probeClient = NativeMihonLoader.networkHelper.client.newBuilder()
                    .callTimeout(8, TimeUnit.SECONDS)
                    .build()
                probeClient.newCall(req).execute().use { resp ->
                    val finalUrl = resp.request.url.toString()
                    val code = resp.code
                    val cf = resp.header("cf-mitigated").orEmpty().lowercase()
                    val srv = resp.header("server").orEmpty().lowercase()
                    if (CloudflareInterceptor.looksLikeLoginUrl(finalUrl)) {
                        return@use "LOGIN_REQUIRED:$finalUrl"
                    }
                    if (cf.contains("challenge") || ((code == 403 || code == 503) && srv.contains("cloudflare"))) {
                        return@use "CLOUDFLARE:$finalUrl"
                    }
                    if (code in 200..299) {
                        val snippet = resp.peekBody(16 * 1024).string().lowercase()
                        val hasLoginForm =
                            snippet.contains("login terlebih dahulu") ||
                                snippet.contains("wp-login.php") ||
                                (snippet.contains("name=\"log\"") && snippet.contains("name=\"pwd\"")) ||
                                (snippet.contains("type=\"password\"") && snippet.contains("login"))
                        if (hasLoginForm) {
                            return@use "LOGIN_REQUIRED:$finalUrl"
                        }
                        if (snippet.contains("just a moment...") && snippet.contains("cloudflare")) {
                            return@use "CLOUDFLARE:$finalUrl"
                        }
                    }
                    null
                }
            }.getOrNull()
        } ?: return

        if (result.startsWith("LOGIN_REQUIRED:")) {
            val url = result.removePrefix("LOGIN_REQUIRED:")
            throw IllegalStateException(
                "LOGIN_REQUIRED: Situs sumber mewajibkan login untuk membuka halaman ini ($url). Buka WebView untuk masuk, lalu coba lagi.",
            )
        }
        if (result.startsWith("CLOUDFLARE:")) {
            val url = result.removePrefix("CLOUDFLARE:")
            throw IllegalStateException(
                "CLOUDFLARE_CHALLENGE: Situs sumber memerlukan verifikasi Cloudflare ($url). Buka WebView lalu coba lagi.",
            )
        }
    }

    private fun loadPersistedMemosIfNeeded() {
        if (memoLoadedFromDisk) return
        synchronized(memoDiskLock) {
            if (memoLoadedFromDisk) return
            val prefs = application.getSharedPreferences(MEMO_PREFS_NAME, Context.MODE_PRIVATE)
            loadMemoMapIntoCache(prefs.getString(MEMO_MANGA_KEY, null), mangaMemoCache)
            loadMemoMapIntoCache(prefs.getString(MEMO_CHAPTER_KEY, null), chapterMemoCache)
            memoLoadedFromDisk = true
        }
    }

    private fun loadMemoMapIntoCache(raw: String?, cache: LruCache<String, JsonObject>) {
        if (raw.isNullOrBlank()) return
        runCatching {
            val root = JSONObject(raw)
            val keys = root.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val v = root.optString(k, "")
                if (v.isNotEmpty()) {
                    val parsed = memoJson.parseToJsonElement(v) as? JsonObject
                    if (parsed != null && parsed.isNotEmpty()) {
                        cache.put(k, parsed)
                    }
                }
            }
        }
    }

    private fun getMangaMemo(key: String): JsonObject? {
        loadPersistedMemosIfNeeded()
        return mangaMemoCache.get(key)
    }

    private fun getChapterMemo(key: String): JsonObject? {
        loadPersistedMemosIfNeeded()
        return chapterMemoCache.get(key)
    }

    private fun putMangaMemo(key: String, memo: JsonObject) {
        mangaMemoCache.put(key, memo)
        persistMemoAsync(MEMO_MANGA_KEY, mangaMemoCache, MAX_PERSISTED_MANGA_MEMOS)
    }

    private fun putChapterMemo(key: String, memo: JsonObject) {
        chapterMemoCache.put(key, memo)
        persistMemoAsync(MEMO_CHAPTER_KEY, chapterMemoCache, MAX_PERSISTED_CHAPTER_MEMOS)
    }

    private fun persistMemoAsync(
        prefKey: String,
        cache: LruCache<String, JsonObject>,
        maxEntries: Int,
    ) {
        scope.launch {
            synchronized(memoDiskLock) {
                runCatching {
                    val snapshot = cache.snapshot()
                    val obj = JSONObject()
                    val entries = snapshot.entries.toList().takeLast(maxEntries)
                    for ((k, v) in entries) {
                        if (v.isNotEmpty()) {
                            obj.put(k, v.toString())
                        }
                    }
                    application.getSharedPreferences(MEMO_PREFS_NAME, Context.MODE_PRIVATE)
                        .edit()
                        .putString(prefKey, obj.toString())
                        .apply()
                }
            }
        }
    }

    private fun resolveAndSerializePages(
        source: Source,
        pages: List<Page>,
    ): List<Map<String, Any?>> {
        val httpSource = source as? HttpSource
        val sourceId = source.id.toString()

        // Do NOT eagerly resolve `httpSource.getImageUrl(page)` for every page
        // upfront: single-chapter galleries (e.g. Hitomi/doujin sites) can have
        // 100–500 pages, and `NativeImageProxyServer` already resolves missing
        // `imageUrl` lazily on demand when each page is requested.
        return pages.mapIndexed { idx, page ->
            val direct = page.imageUrl.orEmpty()
            val finalUrl = if (httpSource != null && (direct.isNotBlank() || page.url.isNotBlank())) {
                buildPageProxyUrl(sourceId, idx, direct, page.url)
            } else {
                direct.ifBlank { page.url }
            }
            mapOf(
                "index" to idx,
                "imageUrl" to finalUrl,
            )
        }
    }

    private fun buildCoverProxyUrl(sourceId: String, coverUrl: String): String {
        val base = NativeImageProxyServer.ensureStarted()
        return "$base/cover?sourceId=${urlEncode(sourceId)}&url=${urlEncode(coverUrl)}"
    }

    private fun buildPageProxyUrl(
        sourceId: String,
        index: Int,
        imageUrl: String,
        pageUrl: String,
    ): String {
        val base = NativeImageProxyServer.ensureStarted()
        return "$base/page?sourceId=${urlEncode(sourceId)}&index=$index" +
            "&url=${urlEncode(imageUrl)}&pageUrl=${urlEncode(pageUrl)}"
    }

    private fun urlEncode(value: String): String =
        URLEncoder.encode(value, "UTF-8")

    private fun normalizeTermKey(raw: String): String =
        raw.trim().lowercase().replace(Regex("[\\s_-]+"), "")

    private fun isOceanWpSource(source: Source): Boolean {
        var cls: Class<*>? = source.javaClass
        while (cls != null && cls != Any::class.java) {
            if (cls.simpleName == "OceanWP" ||
                cls.name.endsWith(".OceanWP") ||
                cls.name.contains("oceanwp", ignoreCase = true)
            ) {
                return true
            }
            cls = cls.superclass
        }
        return false
    }

    /**
     * Inspects a live [Filter.Select] instance for a backing List/Array of
     * URL pairs (e.g. OceanWP's `SelectFilter(options: List<Pair<String, String>>)`),
     * working reliably even when Keiyoushi's R8/KSP merges classes into
     * `keiyoushi.source.Generated`.
     */
    private fun findUrlBackedOptionsField(select: Filter.Select<*>): java.lang.reflect.Field? {
        var cls: Class<*>? = select.javaClass
        while (cls != null && cls != Filter.Select::class.java && cls != Filter::class.java && cls != Any::class.java) {
            for (field in cls.declaredFields) {
                if (java.lang.reflect.Modifier.isStatic(field.modifiers)) continue
                try {
                    field.isAccessible = true
                    val v = field.get(select) ?: continue
                    val items: List<*>? = when (v) {
                        is List<*> -> v
                        is Array<*> -> v.toList()
                        else -> null
                    }
                    if (items.isNullOrEmpty()) continue
                    val hasHttpUrl = items.any { elem ->
                        when (elem) {
                            is Pair<*, *> -> {
                                val s = elem.second?.toString().orEmpty()
                                s.startsWith("http://") || s.startsWith("https://")
                            }
                            is String -> elem.startsWith("http://") || elem.startsWith("https://")
                            else -> false
                        }
                    }
                    if (hasHttpUrl) return field
                } catch (_: Throwable) {}
            }
            cls = cls.superclass
        }
        return null
    }

    private fun isWpTaxonomyCandidate(source: HttpSource, filters: List<Filter<*>>): Boolean {
        val sourceId = source.id.toString()
        val cached = wpEnrichableCache[sourceId]
        if (cached != null) return cached

        if (isOceanWpSource(source)) {
            wpEnrichableCache[sourceId] = true
            return true
        }
        if (filters.any { it.javaClass.name.contains("oceanwp", ignoreCase = true) }) {
            wpEnrichableCache[sourceId] = true
            return true
        }

        // R8-proof check: URL-backed Category/Tag SelectFilter (used by OceanWP & similar WP themes).
        val hasUrlBackedSelect = filters.filterIsInstance<Filter.Select<*>>().any { sel ->
            val n = sel.name.lowercase()
            (n.contains("category") || n.contains("kategori") || n.contains("tag") || n.contains("genre")) &&
                findUrlBackedOptionsField(sel) != null
        }
        if (hasUrlBackedSelect) {
            wpEnrichableCache[sourceId] = true
            return true
        }
        return false
    }

    private fun isKnownOrCandidateWpSource(source: HttpSource): Boolean {
        val sourceId = source.id.toString()
        wpEnrichableCache[sourceId]?.let { return it }
        val filters = runCatching { source.getFilterList() }.getOrNull() ?: return false
        return isWpTaxonomyCandidate(source, filters)
    }

    private fun executeWpJsonGet(source: HttpSource, url: String, timeoutSec: Long = 8L): Pair<Int, Pair<String, Int>> {
        val req = Request.Builder()
            .url(url)
            .headers(source.headers)
            .header("Accept", "application/json, text/plain, */*")
            .header("Accept-Language", "en-US,en;q=0.9,id;q=0.8")
            .header("Referer", "${source.baseUrl.trimEnd('/')}/")
            .build()

        // Try the app's NetworkHelper client (DoH + cookies + clean UA, without
        // KeiSource Fetch-tag interceptors) first, then fall back to source.client.
        val clients = listOf(
            NativeMihonLoader.networkHelper.client.newBuilder()
                .callTimeout(timeoutSec, TimeUnit.SECONDS)
                .build(),
            source.client.newBuilder()
                .callTimeout(timeoutSec, TimeUnit.SECONDS)
                .build(),
        )
        var lastCode = -1
        for ((idx, client) in clients.withIndex()) {
            try {
                client.newCall(req).execute().use { resp ->
                    lastCode = resp.code
                    val body = resp.body.string()
                    if (resp.isSuccessful && body.trimStart().startsWith("[")) {
                        val totalPages = (resp.header("X-WP-TotalPages")?.toIntOrNull() ?: 1)
                            .coerceIn(1, WP_MAX_PAGES_PER_TAXONOMY)
                        return TripleResult(resp.code, body, totalPages)
                    }
                    Log.w(TAG, "WP JSON client#$idx HTTP ${resp.code} for $url (len=${body.length})")
                }
            } catch (t: Throwable) {
                Log.w(TAG, "WP JSON client#$idx failed for $url: ${t.javaClass.simpleName}: ${t.message}")
            }
        }
        return TripleResult(lastCode, "", 1)
    }

    private fun TripleResult(code: Int, body: String, totalPages: Int): Pair<Int, Pair<String, Int>> =
        code to (body to totalPages)

    /**
     * Detects when an extension (e.g. KeiSource / OceanWP / Madara / MangaThemesia)
     * returned a temporary placeholder FilterList while an async background fetch
     * is still populating genres/categories.
     */
    private fun looksLikePendingFilterList(filters: List<Filter<*>>): Boolean {
        if (filters.isEmpty()) return true
        val interactive = filters.filter { it !is Filter.Header && it !is Filter.Separator }
        if (interactive.isEmpty()) return true

        val hasResetHint = filters.filterIsInstance<Filter.Header>().any { hdr ->
            val t = hdr.name.lowercase()
            t.contains("reset") ||
                t.contains("load filter") ||
                t.contains("load genre") ||
                t.contains("attempt") ||
                t.contains("muat")
        }
        if (hasResetHint) {
            val hasPopulatedTaxonomy = interactive.any { f ->
                when (f) {
                    is Filter.Group<*> -> f.state.isNotEmpty()
                    is Filter.Select<*> -> f.values.size > 1
                    else -> false
                }
            }
            if (!hasPopulatedTaxonomy) return true
        }

        // Some legacy Madara/MangaThemesia sources return an empty Genre group on first call.
        val hasEmptyGenreGroup = interactive.filterIsInstance<Filter.Group<*>>().any { g ->
            val n = g.name.lowercase()
            (n.contains("genre") || n.contains("tag") || n.contains("categor") || n.contains("kategori")) &&
                g.state.isEmpty()
        }
        return hasEmptyGenreGroup
    }

    private fun filterRichnessScore(filters: List<Filter<*>>): Int {
        var score = 0
        for (f in filters) {
            when (f) {
                is Filter.Header, is Filter.Separator -> {}
                is Filter.Group<*> -> score += 2 + f.state.size
                is Filter.Select<*> -> score += 2 + f.values.size
                else -> score += 2
            }
        }
        return score
    }

    private suspend fun fetchReadyFilterList(
        source: Source,
        forceRefresh: Boolean = false,
        maxWaitMs: Long = 5_000L,
    ): FilterList {
        if (forceRefresh) {
            // If a KeiSource filter cache file exists and is empty/corrupt, remove it
            // so KeiSource triggers a clean refresh; keep valid cache untouched otherwise.
            val cacheFile = File(application.cacheDir, "source_${source.id}/filters.json.zst")
            if (cacheFile.exists() && cacheFile.length() == 0L) {
                runCatching { cacheFile.delete() }
            }
        }

        var best = source.getFilterList()
        var bestScore = filterRichnessScore(best)
        if (!looksLikePendingFilterList(best)) {
            return best
        }

        // First call above triggers background fetch on KeiSource / Madara / MangaThemesia.
        // Poll briefly on IO until real categories/genres populate.
        val deadline = System.currentTimeMillis() + maxWaitMs
        while (System.currentTimeMillis() < deadline) {
            delay(250L)
            val candidate = runCatching { source.getFilterList() }.getOrNull() ?: continue
            val candidateScore = filterRichnessScore(candidate)
            if (candidateScore > bestScore) {
                best = candidate
                bestScore = candidateScore
            }
            if (!looksLikePendingFilterList(candidate)) {
                return candidate
            }
        }
        return best
    }

    private suspend fun getOrFetchWpTaxonomy(
        source: HttpSource,
        forceRefresh: Boolean = false,
    ): WpTaxonomyCache? {
        val sourceId = source.id.toString()
        val now = System.currentTimeMillis()
        val existing = wpTaxonomyCache[sourceId]
        if (!forceRefresh && existing != null && (now - existing.fetchedAtMs) < WP_TAXONOMY_TTL_MS) {
            return existing
        }

        val base = source.baseUrl.trimEnd('/')
        if (base.isBlank()) return existing

        suspend fun fetchAllTerms(endpoint: String): List<WpTerm> = coroutineScope {
            val firstUrl = "$base/wp-json/wp/v2/$endpoint?per_page=100&orderby=count&order=desc&_fields=id,name,link,count&page=1"
            val (code, payload) = withContext(Dispatchers.IO) {
                executeWpJsonGet(source, firstUrl, timeoutSec = 8L)
            }
            val (firstBody, totalPages) = payload
            if (code !in 200..299 || firstBody.isEmpty()) {
                return@coroutineScope emptyList()
            }
            val firstPageTerms = parseWpTermsJson(firstBody)
            if (firstPageTerms.isEmpty() || totalPages <= 1) {
                return@coroutineScope firstPageTerms
            }

            val rest = (2..totalPages).map { p ->
                async(Dispatchers.IO) {
                    val pageUrl = "$base/wp-json/wp/v2/$endpoint?per_page=100&orderby=count&order=desc&_fields=id,name,link,count&page=$p"
                    val (pCode, pPayload) = executeWpJsonGet(source, pageUrl, timeoutSec = 8L)
                    if (pCode in 200..299 && pPayload.first.isNotEmpty()) {
                        parseWpTermsJson(pPayload.first)
                    } else {
                        emptyList()
                    }
                }
            }.awaitAll().flatten()

            firstPageTerms + rest
        }

        return coroutineScope {
            val catsDeferred = async(Dispatchers.IO) { fetchAllTerms("categories") }
            val tagsDeferred = async(Dispatchers.IO) { fetchAllTerms("tags") }
            val cats = catsDeferred.await()
            val tags = tagsDeferred.await()
            Log.i(TAG, "WP taxonomy loaded for ${source.name}: categories=${cats.size}, tags=${tags.size}")
            if (cats.isEmpty() && tags.isEmpty()) {
                return@coroutineScope existing
            }
            val cache = WpTaxonomyCache(
                fetchedAtMs = System.currentTimeMillis(),
                categories = cats,
                tags = tags,
                categoryById = cats.associateBy { it.id },
                tagById = tags.associateBy { it.id },
            )
            wpTaxonomyCache[sourceId] = cache
            cache
        }
    }

    private fun parseWpTermsJson(body: String): List<WpTerm> {
        val trimmed = body.trim()
        if (!trimmed.startsWith("[")) return emptyList()
        val arr = JSONArray(trimmed)
        val out = ArrayList<WpTerm>(arr.length())
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val id = obj.optInt("id", -1)
            val rawName = obj.optString("name", "").trim()
            val link = obj.optString("link", "").trim()
            val count = obj.optInt("count", 0)
            if (id <= 0 || rawName.isEmpty() || link.isEmpty()) continue
            val cleanName = Parser.unescapeEntities(rawName, false).trim()
            if (cleanName.isEmpty()) continue
            out.add(WpTerm(id = id, name = cleanName, link = link, count = count))
        }
        return out
    }

    private suspend fun enrichOceanWpFilters(
        source: HttpSource,
        serialized: MutableList<Map<String, Any?>>,
        nativeCount: Int,
        forceRefresh: Boolean,
    ) {
        val wp = getOrFetchWpTaxonomy(source, forceRefresh = forceRefresh) ?: return
        val sourceId = source.id.toString()
        var nextPos = nativeCount

        // Remove temporary placeholder headers ("Tap Reset to load filters") and
        // single-select Category/Tag dropdowns that will be replaced by richer
        // multi-select TriState groups + Sort filter.
        serialized.removeAll { m ->
            val type = m["__typename"] as? String
            val name = (m["name"] as? String)?.lowercase().orEmpty()
            (type == "HeaderFilter" && (name.contains("reset") || name.contains("load filter") || name.contains("load genre"))) ||
                (type == "SelectFilter" && (name == "category" || name == "kategori" || name == "tag" || name == "tags"))
        }

        // 1. Add Sort filter if the source doesn't already provide one.
        val hasNativeSort = serialized.any { m ->
            m["__typename"] == "SortFilter" ||
                (m["__typename"] == "SelectFilter" && ((m["name"] as? String)?.lowercase()?.let {
                    it.contains("sort") || it.contains("urut") || it.contains("order")
                } == true))
        }
        var sortPos: Int? = null
        if (!hasNativeSort) {
            sortPos = nextPos++
            serialized.add(
                0,
                mapOf(
                    "__typename" to "SortFilter",
                    "name" to "Urutkan",
                    "values" to listOf("Terbaru", "Diperbarui", "Judul A–Z"),
                    "sortDefault" to mapOf("index" to 0, "ascending" to false),
                    "position" to sortPos,
                ),
            )
        }

        fun buildTriStateGroup(
            groupName: String,
            terms: List<WpTerm>,
        ): Pair<Int?, Map<Int, WpTerm>> {
            val nonEmptyTerms = terms.filter { it.count > 0 }.ifEmpty { terms }
            if (nonEmptyTerms.isEmpty()) return null to emptyMap()

            val pos = nextPos++
            val seen = mutableSetOf<String>()
            val childFilters = mutableListOf<Map<String, Any?>>()
            val termByChildPos = mutableMapOf<Int, WpTerm>()

            for (term in nonEmptyTerms) {
                val key = normalizeTermKey(term.name)
                if (key.isEmpty() || !seen.add(key)) continue
                val childPos = childFilters.size
                termByChildPos[childPos] = term
                childFilters.add(
                    mapOf(
                        "__typename" to "TriStateFilter",
                        "name" to term.name,
                        "triStateDefault" to "IGNORE",
                        "position" to childPos,
                    ),
                )
            }
            if (childFilters.isEmpty()) return null to emptyMap()

            serialized.add(
                mapOf(
                    "__typename" to "GroupFilter",
                    "name" to groupName,
                    "filters" to childFilters,
                    "position" to pos,
                ),
            )
            return pos to termByChildPos
        }

        val (catPos, catMap) = buildTriStateGroup("Category", wp.categories)
        val (tagPos, tagMap) = buildTriStateGroup("Tag", wp.tags)

        wpFilterPlans[sourceId] = WpFilterPlan(
            sortPos = sortPos,
            categoryGroupPos = catPos,
            categoryByChildPos = catMap,
            tagGroupPos = tagPos,
            tagByChildPos = tagMap,
        )
    }

    private fun parseWpSearchSelection(
        sourceId: String,
        changes: List<Map<String, Any?>>,
    ): WpSearchSelection? {
        val plan = wpFilterPlans[sourceId] ?: return null
        val incCats = mutableListOf<WpTerm>()
        val excCats = mutableListOf<WpTerm>()
        val incTags = mutableListOf<WpTerm>()
        val excTags = mutableListOf<WpTerm>()
        var sortIdx: Int? = null
        var sortAsc = false

        for (change in changes) {
            val pos = (change["position"] as? Number)?.toInt() ?: continue
            if (plan.sortPos != null && pos == plan.sortPos) {
                @Suppress("UNCHECKED_CAST")
                val sortMap = change["sortState"] as? Map<String, Any?>
                if (sortMap != null) {
                    sortIdx = (sortMap["index"] as? Number)?.toInt() ?: 0
                    sortAsc = sortMap["ascending"] == true
                }
                continue
            }

            @Suppress("UNCHECKED_CAST")
            val groupChange = change["groupChange"] as? Map<String, Any?> ?: continue
            val childPos = (groupChange["position"] as? Number)?.toInt() ?: continue
            val tri = (groupChange["triState"] as? String)?.uppercase() ?: continue

            if (plan.categoryGroupPos != null && pos == plan.categoryGroupPos) {
                val term = plan.categoryByChildPos[childPos] ?: continue
                when (tri) {
                    "INCLUDE" -> incCats.add(term)
                    "EXCLUDE" -> excCats.add(term)
                }
            } else if (plan.tagGroupPos != null && pos == plan.tagGroupPos) {
                val term = plan.tagByChildPos[childPos] ?: continue
                when (tri) {
                    "INCLUDE" -> incTags.add(term)
                    "EXCLUDE" -> excTags.add(term)
                }
            }
        }

        return WpSearchSelection(
            includeCategories = incCats,
            excludeCategories = excCats,
            includeTags = incTags,
            excludeTags = excTags,
            sortIndex = sortIdx,
            sortAscending = sortAsc,
        )
    }

    private suspend fun fetchWpPostsApiPage(
        source: HttpSource,
        page: Int,
        query: String,
        selection: WpSearchSelection,
    ): MangasPage {
        val base = source.baseUrl.trimEnd('/')
        if (base.isBlank()) return MangasPage(emptyList(), false)
        val wp = getOrFetchWpTaxonomy(source)

        val orderBy = when (selection.sortIndex) {
            1 -> "modified"
            2 -> "title"
            else -> "date"
        }
        val order = if (selection.sortAscending) "asc" else "desc"

        fun buildUrl(useAndOperator: Boolean): String {
            val params = mutableListOf(
                "per_page=20",
                "page=$page",
                "orderby=$orderBy",
                "order=$order",
                "_embed=wp:featuredmedia",
                "_fields=id,link,title,categories,tags,_links,_embedded",
            )
            if (query.isNotBlank()) {
                params.add("search=${urlEncode(query.trim())}")
            }
            if (selection.includeCategories.isNotEmpty()) {
                val ids = selection.includeCategories.joinToString(",") { it.id.toString() }
                if (useAndOperator && selection.includeCategories.size > 1) {
                    params.add("categories[terms]=$ids")
                    params.add("categories[operator]=AND")
                } else {
                    params.add("categories=$ids")
                }
            }
            if (selection.excludeCategories.isNotEmpty()) {
                val ids = selection.excludeCategories.joinToString(",") { it.id.toString() }
                params.add("categories_exclude=$ids")
            }
            if (selection.includeTags.isNotEmpty()) {
                val ids = selection.includeTags.joinToString(",") { it.id.toString() }
                if (useAndOperator && selection.includeTags.size > 1) {
                    params.add("tags[terms]=$ids")
                    params.add("tags[operator]=AND")
                } else {
                    params.add("tags=$ids")
                }
            }
            if (selection.excludeTags.isNotEmpty()) {
                val ids = selection.excludeTags.joinToString(",") { it.id.toString() }
                params.add("tags_exclude=$ids")
            }
            return "$base/wp-json/wp/v2/posts?${params.joinToString("&")}"
        }

        var usedFallbackOr = false
        var (code, payload) = withContext(Dispatchers.IO) {
            executeWpJsonGet(source, buildUrl(useAndOperator = true), timeoutSec = 10L)
        }
        // WP < 5.6 returns 400 for nested `categories[terms]` syntax; fall back cleanly.
        if (code == 400 && (selection.includeCategories.size > 1 || selection.includeTags.size > 1)) {
            usedFallbackOr = true
            val retry = withContext(Dispatchers.IO) {
                executeWpJsonGet(source, buildUrl(useAndOperator = false), timeoutSec = 10L)
            }
            code = retry.first
            payload = retry.second
        }
        // WP returns HTTP 400 when `page` exceeds `X-WP-TotalPages`
        if (code == 400 && page > 1) {
            return MangasPage(emptyList(), false)
        }
        if (code !in 200..299 || payload.first.isEmpty()) {
            throw IllegalStateException("HTTP $code saat memuat hasil filter multi-tag.")
        }

        val arr = JSONArray(payload.first.trim())
        val requiredCatIds = selection.includeCategories.map { it.id }.toSet()
        val requiredTagIds = selection.includeTags.map { it.id }.toSet()
        val mangas = ArrayList<SManga>(arr.length())

        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val link = obj.optString("link", "").trim()
            val rawTitle = obj.optJSONObject("title")?.optString("rendered", "").orEmpty().trim()
            if (link.isEmpty() || rawTitle.isEmpty()) continue

            val postCatIds = mutableSetOf<Int>()
            obj.optJSONArray("categories")?.let { ca ->
                for (k in 0 until ca.length()) postCatIds.add(ca.optInt(k))
            }
            val postTagIds = mutableSetOf<Int>()
            obj.optJSONArray("tags")?.let { ta ->
                for (k in 0 until ta.length()) postTagIds.add(ta.optInt(k))
            }
            if (usedFallbackOr) {
                if (requiredCatIds.isNotEmpty() && !postCatIds.containsAll(requiredCatIds)) continue
                if (requiredTagIds.isNotEmpty() && !postTagIds.containsAll(requiredTagIds)) continue
            }

            val thumb = extractWpEmbeddedThumbnail(obj)
            val genreNames = mutableListOf<String>()
            if (wp != null) {
                for (cid in postCatIds) wp.categoryById[cid]?.name?.let { genreNames.add(it) }
                for (tid in postTagIds) wp.tagById[tid]?.name?.let { genreNames.add(it) }
            }

            mangas.add(
                SManga.create().apply {
                    title = Parser.unescapeEntities(rawTitle, false).trim()
                    url = if (link.startsWith(base)) link.removePrefix(base) else link
                    thumbnail_url = thumb
                    if (genreNames.isNotEmpty()) {
                        genre = genreNames.distinct().joinToString(", ")
                    }
                },
            )
        }

        val totalPages = payload.second
        return MangasPage(mangas, page < totalPages)
    }

    private fun extractWpEmbeddedThumbnail(postObj: org.json.JSONObject): String? {
        val embedded = postObj.optJSONObject("_embedded") ?: return null
        val mediaArr = embedded.optJSONArray("wp:featuredmedia") ?: return null
        val media = mediaArr.optJSONObject(0) ?: return null
        val sizes = media.optJSONObject("media_details")?.optJSONObject("sizes")
        val sizedUrl = sizes?.optJSONObject("medium")?.optString("source_url")?.takeIf { it.isNotBlank() }
            ?: sizes?.optJSONObject("medium_large")?.optString("source_url")?.takeIf { it.isNotBlank() }
            ?: sizes?.optJSONObject("large")?.optString("source_url")?.takeIf { it.isNotBlank() }
            ?: sizes?.optJSONObject("full")?.optString("source_url")?.takeIf { it.isNotBlank() }
        return sizedUrl ?: media.optString("source_url").takeIf { it.isNotBlank() }
    }

    private suspend fun fetchOceanWpTaxonomyPage(
        source: HttpSource,
        page: Int,
        term: WpTerm,
    ): MangasPage {
        val normalizedLink = if (term.link.endsWith("/")) term.link else "${term.link}/"

        // Preferred R8-proof path: mutate the live URL-backed SelectFilter inside
        // a fresh FilterList so OceanWP's own search & pagination parser handles
        // the archive URL (works even when R8 renames CategoryFilter).
        val nativeResult = runCatching {
            val freshFilters = fetchReadyFilterList(source, maxWaitMs = 2_000L)
            val targetSelect = freshFilters.filterIsInstance<Filter.Select<*>>().firstOrNull { sel ->
                findUrlBackedOptionsField(sel) != null
            } ?: return@runCatching null
            val optionsField = findUrlBackedOptionsField(targetSelect) ?: return@runCatching null
            optionsField.isAccessible = true
            val currentVal = optionsField.get(targetSelect)
            val replaced = when (currentVal) {
                is List<*> -> {
                    val first = currentVal.firstOrNull { it != null }
                    if (first is Pair<*, *>) {
                        listOf(Pair("Default", ""), Pair(term.name, normalizedLink))
                    } else if (first is String) {
                        listOf("", normalizedLink)
                    } else {
                        null
                    }
                }
                is Array<*> -> {
                    val first = currentVal.firstOrNull { it != null }
                    if (first is Pair<*, *>) {
                        arrayOf(Pair("Default", ""), Pair(term.name, normalizedLink))
                    } else if (first is String) {
                        arrayOf("", normalizedLink)
                    } else {
                        null
                    }
                }
                else -> null
            } ?: return@runCatching null
            optionsField.set(targetSelect, replaced)
            targetSelect.state = 1
            source.getSearchManga(page, "", freshFilters)
        }.onFailure { err ->
            Log.w(TAG, "Native OceanWP select delegation failed, falling back to Jsoup: ${err.message}")
        }.getOrNull()

        if (nativeResult != null) return nativeResult

        // Fallback path: parse WordPress/OceanWP archive HTML directly with source.client.
        val targetUrl = if (page > 1) "${normalizedLink}page/$page/" else normalizedLink
        val html = withContext(Dispatchers.IO) {
            val req = Request.Builder()
                .url(targetUrl)
                .headers(source.headers)
                .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
                .build()
            NativeMihonLoader.networkHelper.client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    throw IllegalStateException("HTTP ${resp.code} saat membuka arsip tag ${term.name}")
                }
                resp.body.string()
            }
        }
        val doc = Jsoup.parse(html, targetUrl)
        val baseUrl = source.baseUrl.trimEnd('/')
        val mangas = doc.select("article").mapNotNull { el ->
            val link = el.selectFirst("h2.search-entry-title a, h2.blog-entry-title a, h2 a")
                ?: return@mapNotNull null
            val href = link.absUrl("href")
            if (href.isBlank()) return@mapNotNull null
            val img = el.selectFirst("div.thumbnail img, img")
            val thumb = img?.absUrl("src")?.ifBlank { null }
                ?: img?.absUrl("data-src")?.ifBlank { null }
                ?: img?.absUrl("data-lazy-src")
            SManga.create().apply {
                title = link.text().trim()
                url = if (baseUrl.isNotEmpty() && href.startsWith(baseUrl)) {
                    href.removePrefix(baseUrl)
                } else {
                    href
                }
                thumbnail_url = thumb
            }
        }
        val hasNext = doc.selectFirst("ul.page-numbers li a.next, a.next.page-numbers") != null
        return MangasPage(mangas, hasNext)
    }

    private suspend fun fetchOceanWpPostTermNames(
        source: HttpSource,
        mangaUrl: String,
    ): List<String> {
        val slug = mangaUrl.substringBefore('?').substringBefore('#')
            .trim('/')
            .substringAfterLast('/')
            .trim()
        if (slug.isEmpty()) return emptyList()

        val wp = getOrFetchWpTaxonomy(source) ?: return emptyList()
        val base = source.baseUrl.trimEnd('/')
        if (base.isBlank()) return emptyList()

        val postUrl = "$base/wp-json/wp/v2/posts?slug=${urlEncode(slug)}&_fields=categories,tags"
        val (code, payload) = withContext(Dispatchers.IO) {
            executeWpJsonGet(source, postUrl, timeoutSec = 3L)
        }
        val body = if (code in 200..299) payload.first.trim() else ""
        if (!body.startsWith("[")) return emptyList()

        val arr = runCatching { JSONArray(body) }.getOrNull() ?: return emptyList()
        val obj = arr.optJSONObject(0) ?: return emptyList()
        val names = mutableListOf<String>()

        val catIds = obj.optJSONArray("categories")
        if (catIds != null) {
            for (i in 0 until catIds.length()) {
                wp.categoryById[catIds.optInt(i)]?.name?.let { names.add(it) }
            }
        }
        val tagIds = obj.optJSONArray("tags")
        if (tagIds != null) {
            for (i in 0 until tagIds.length()) {
                wp.tagById[tagIds.optInt(i)]?.name?.let { names.add(it) }
            }
        }
        return names
    }

    private fun mergeGenresIntoManga(manga: SManga, extraGenres: List<String>) {
        val merged = mutableListOf<String>()
        val seen = mutableSetOf<String>()
        for (existing in manga.getGenres().orEmpty()) {
            val key = normalizeTermKey(existing)
            if (key.isNotEmpty() && seen.add(key)) {
                merged.add(existing)
            }
        }
        for (extra in extraGenres) {
            val trimmed = extra.trim()
            val key = normalizeTermKey(trimmed)
            if (key.isNotEmpty() && seen.add(key)) {
                merged.add(trimmed)
            }
        }
        if (merged.isNotEmpty()) {
            manga.genre = merged.joinToString(", ")
        }
    }

    private fun serializeFilterList(filters: List<Filter<*>>): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        for ((idx, f) in filters.withIndex()) {
            val item: Map<String, Any?>? = when (f) {
                is Filter.Header -> mapOf(
                    "__typename" to "HeaderFilter",
                    "name" to f.name,
                    "position" to idx,
                )
                is Filter.Separator -> mapOf(
                    "__typename" to "SeparatorFilter",
                    "name" to f.name,
                    "position" to idx,
                )
                is Filter.Text -> mapOf(
                    "__typename" to "TextFilter",
                    "name" to f.name,
                    "textDefault" to f.state,
                    "position" to idx,
                )
                is Filter.CheckBox -> mapOf(
                    "__typename" to "CheckBoxFilter",
                    "name" to f.name,
                    "checkBoxDefault" to f.state,
                    "position" to idx,
                )
                is Filter.TriState -> mapOf(
                    "__typename" to "TriStateFilter",
                    "name" to f.name,
                    "triStateDefault" to when (f.state) {
                        Filter.TriState.STATE_INCLUDE -> "INCLUDE"
                        Filter.TriState.STATE_EXCLUDE -> "EXCLUDE"
                        else -> "IGNORE"
                    },
                    "position" to idx,
                )
                is Filter.Select<*> -> mapOf(
                    "__typename" to "SelectFilter",
                    "name" to f.name,
                    "values" to f.displayValues,
                    "selectDefault" to f.state,
                    "position" to idx,
                )
                is Filter.Sort -> mapOf(
                    "__typename" to "SortFilter",
                    "name" to f.name,
                    "values" to f.values.toList(),
                    "sortDefault" to f.state?.let {
                        mapOf("index" to it.index, "ascending" to it.ascending)
                    },
                    "position" to idx,
                )
                is Filter.Group<*> -> {
                    val childFilters = f.state.filterIsInstance<Filter<*>>()
                    mapOf(
                        "__typename" to "GroupFilter",
                        "name" to f.name,
                        "filters" to serializeFilterList(childFilters),
                        "position" to idx,
                    )
                }
                else -> null
            }
            if (item != null) out.add(item)
        }
        return out
    }

    private fun applyFilterChanges(
        filters: List<Filter<*>>,
        changes: List<Map<String, Any?>>,
    ) {
        for (change in changes) {
            val pos = (change["position"] as? Number)?.toInt() ?: continue
            if (pos < 0 || pos >= filters.size) continue
            val target = filters[pos]

            @Suppress("UNCHECKED_CAST")
            val groupChange = change["groupChange"] as? Map<String, Any?>
            if (target is Filter.Group<*> && groupChange != null) {
                val children = target.state.filterIsInstance<Filter<*>>()
                applyFilterChanges(children, listOf(groupChange))
                continue
            }

            when (target) {
                is Filter.Text -> {
                    (change["textState"] as? String)?.let { target.state = it }
                }
                is Filter.CheckBox -> {
                    (change["checkBoxState"] as? Boolean)?.let { target.state = it }
                }
                is Filter.TriState -> {
                    val raw = (change["triState"] as? String)?.uppercase()
                    target.state = when (raw) {
                        "INCLUDE" -> Filter.TriState.STATE_INCLUDE
                        "EXCLUDE" -> Filter.TriState.STATE_EXCLUDE
                        else -> Filter.TriState.STATE_IGNORE
                    }
                }
                is Filter.Select<*> -> {
                    val idx = (change["selectState"] as? Number)?.toInt()
                    if (idx != null && idx in target.values.indices) {
                        target.state = idx
                    }
                }
                is Filter.Sort -> {
                    @Suppress("UNCHECKED_CAST")
                    val sortMap = change["sortState"] as? Map<String, Any?>
                    if (sortMap != null) {
                        val idx = (sortMap["index"] as? Number)?.toInt() ?: 0
                        val asc = sortMap["ascending"] == true
                        target.state = Filter.Sort.Selection(idx, asc)
                    }
                }
                else -> {}
            }
        }
    }
}
