package eu.kanade.tachiyomi.source

import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import kotlinx.coroutines.suspendCancellableCoroutine
import rx.Observable
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

interface Source {
    val id: Long
    val name: String
    val lang: String
        get() = ""
    val supportsLatest: Boolean
        get() = false

    fun getFilterList(): FilterList = FilterList()

    suspend fun getPopularManga(page: Int): MangasPage {
        throw UnsupportedOperationException("getPopularManga not implemented")
    }

    suspend fun getLatestUpdates(page: Int): MangasPage {
        throw UnsupportedOperationException("getLatestUpdates not implemented")
    }

    suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage {
        throw UnsupportedOperationException("getSearchManga not implemented")
    }

    @Suppress("DEPRECATION")
    suspend fun getMangaDetails(manga: SManga): SManga {
        return fetchMangaDetails(manga).awaitFirstValue()
    }

    @Suppress("DEPRECATION")
    suspend fun getChapterList(manga: SManga): List<SChapter> {
        return fetchChapterList(manga).awaitFirstValue()
    }

    suspend fun getMangaUpdate(
        manga: SManga,
        chapters: List<SChapter>,
        fetchManga: Boolean,
        fetchChapters: Boolean,
    ): SMangaUpdate {
        val updatedManga = if (fetchManga) getMangaDetails(manga) else null
        val updatedChapters = if (fetchChapters) getChapterList(manga) else null
        return SMangaUpdate(updatedManga, updatedChapters)
    }

    @Suppress("DEPRECATION")
    suspend fun getPageList(chapter: SChapter): List<Page> {
        return fetchPageList(chapter).awaitFirstValue()
    }

    @Deprecated("Use getMangaDetails instead")
    fun fetchMangaDetails(manga: SManga): Observable<SManga> =
        Observable.error(UnsupportedOperationException("fetchMangaDetails not implemented"))

    @Deprecated("Use getChapterList instead")
    fun fetchChapterList(manga: SManga): Observable<List<SChapter>> =
        Observable.error(UnsupportedOperationException("fetchChapterList not implemented"))

    @Deprecated("Use getPageList instead")
    fun fetchPageList(chapter: SChapter): Observable<List<Page>> =
        Observable.error(UnsupportedOperationException("fetchPageList not implemented"))
}

internal suspend fun <T> Observable<T>.awaitFirstValue(): T =
    suspendCancellableCoroutine { cont ->
        val settled = AtomicBoolean(false)
        val sub = first().subscribe(
            { value ->
                if (settled.compareAndSet(false, true) && cont.isActive) {
                    cont.resume(value)
                }
            },
            { err ->
                if (settled.compareAndSet(false, true) && cont.isActive) {
                    cont.resumeWithException(err)
                }
            },
        )
        cont.invokeOnCancellation { sub.unsubscribe() }
    }
