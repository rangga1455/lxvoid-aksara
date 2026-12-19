package com.lxvoid.aksara.mihon

import android.app.Application
import android.util.Log
import android.util.LruCache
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
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import java.net.URLEncoder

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
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mangaMemoCache = LruCache<String, JsonObject>(512)
    private val chapterMemoCache = LruCache<String, JsonObject>(1024)

    init {
        NativeMihonLoader.ensureInitialized(application)
        scope.launch {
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
                        val filterList = source.getFilterList()
                        if (!changes.isNullOrEmpty()) {
                            applyFilterChanges(filterList, changes)
                        }
                        serializeMangasPage(source, source.getSearchManga(page, query, filterList))
                    }
                    "getFilters" -> {
                        val source = requireSource(call)
                        serializeFilterList(source.getFilterList())
                    }
                    "fetchMangaDetails" -> {
                        val source = requireSource(call)
                        val mUrl = call.argument<String>("mangaUrl") ?: ""
                        val smanga = SManga.create().apply {
                            url = mUrl
                            title = call.argument<String>("title") ?: ""
                            thumbnail_url = call.argument<String>("thumbnailUrl")
                            mangaMemoCache.get("${source.id}::$mUrl")?.let { memo = it }
                        }
                        val update = source.getMangaUpdate(
                            manga = smanga,
                            chapters = emptyList(),
                            fetchManga = true,
                            fetchChapters = false,
                        )
                        val detailed = update.manga ?: source.getMangaDetails(smanga)
                        serializeManga(source, detailed, fallbackUrl = smanga.url, fallbackTitle = smanga.title)
                    }
                    "fetchChapters" -> {
                        val source = requireSource(call)
                        val mUrl = call.argument<String>("mangaUrl") ?: ""
                        val smanga = SManga.create().apply {
                            url = mUrl
                            title = call.argument<String>("title") ?: ""
                            mangaMemoCache.get("${source.id}::$mUrl")?.let { memo = it }
                        }
                        val update = source.getMangaUpdate(
                            manga = smanga,
                            chapters = emptyList(),
                            fetchManga = false,
                            fetchChapters = true,
                        )
                        val chapters = update.chapters ?: source.getChapterList(smanga)
                        chapters.map { ch -> serializeChapter(source, ch) }
                    }
                    "fetchChapterPages" -> {
                        val source = requireSource(call)
                        val chUrl = call.argument<String>("chapterUrl") ?: ""
                        val chapter = SChapter.create().apply {
                            url = chUrl
                            name = call.argument<String>("chapterName") ?: ""
                            chapterMemoCache.get("${source.id}::$chUrl")?.let { memo = it }
                        }
                        val pages = source.getPageList(chapter)
                        resolveAndSerializePages(source, pages)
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
            mangaMemoCache.put("${source.id}::$rawUrl", manga.memo)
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
            chapterMemoCache.put("${source.id}::$chUrl", ch.memo)
        }
        return mapOf(
            "url" to chUrl,
            "name" to runCatching { ch.name }.getOrDefault(""),
            "chapterNumber" to ch.chapter_number.toDouble(),
            "scanlator" to (ch.scanlator ?: ""),
            "dateUpload" to ch.date_upload,
        )
    }

    private suspend fun resolveAndSerializePages(
        source: Source,
        pages: List<Page>,
    ): List<Map<String, Any?>> {
        val httpSource = source as? HttpSource
        val sourceId = source.id.toString()

        // If pages only contain page.url (lazy imageUrl resolution), resolve them
        // concurrently with a small semaphore so reader pages load swiftly.
        val resolvedUrls: List<String> = if (httpSource != null) {
            val sem = Semaphore(4)
            withContext(Dispatchers.IO) {
                pages.map { page ->
                    async {
                        val direct = page.imageUrl
                        if (!direct.isNullOrBlank()) {
                            direct
                        } else if (page.url.isNotBlank()) {
                            sem.withPermit {
                                runCatching { httpSource.getImageUrl(page) }.getOrDefault("")
                            }
                        } else {
                            ""
                        }
                    }
                }.awaitAll()
            }
        } else {
            pages.map { it.imageUrl ?: it.url }
        }

        return pages.mapIndexed { idx, page ->
            val imgUrl = resolvedUrls[idx]
            val finalUrl = if (httpSource != null && (imgUrl.isNotBlank() || page.url.isNotBlank())) {
                buildPageProxyUrl(sourceId, idx, imgUrl, page.url)
            } else {
                imgUrl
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

    private fun serializeFilterList(filters: List<Filter<*>>): List<Map<String, Any?>> {
        return filters.mapNotNull { f ->
            when (f) {
                is Filter.Header -> mapOf(
                    "__typename" to "HeaderFilter",
                    "name" to f.name,
                )
                is Filter.Separator -> mapOf(
                    "__typename" to "SeparatorFilter",
                    "name" to f.name,
                )
                is Filter.Text -> mapOf(
                    "__typename" to "TextFilter",
                    "name" to f.name,
                    "textDefault" to f.state,
                )
                is Filter.CheckBox -> mapOf(
                    "__typename" to "CheckBoxFilter",
                    "name" to f.name,
                    "checkBoxDefault" to f.state,
                )
                is Filter.TriState -> mapOf(
                    "__typename" to "TriStateFilter",
                    "name" to f.name,
                    "triStateDefault" to when (f.state) {
                        Filter.TriState.STATE_INCLUDE -> "INCLUDE"
                        Filter.TriState.STATE_EXCLUDE -> "EXCLUDE"
                        else -> "IGNORE"
                    },
                )
                is Filter.Select<*> -> mapOf(
                    "__typename" to "SelectFilter",
                    "name" to f.name,
                    "values" to f.displayValues,
                    "selectDefault" to f.state,
                )
                is Filter.Sort -> mapOf(
                    "__typename" to "SortFilter",
                    "name" to f.name,
                    "values" to f.values.toList(),
                    "sortDefault" to f.state?.let {
                        mapOf("index" to it.index, "ascending" to it.ascending)
                    },
                )
                is Filter.Group<*> -> {
                    val childFilters = f.state.filterIsInstance<Filter<*>>()
                    mapOf(
                        "__typename" to "GroupFilter",
                        "name" to f.name,
                        "filters" to serializeFilterList(childFilters),
                    )
                }
                else -> null
            }
        }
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
