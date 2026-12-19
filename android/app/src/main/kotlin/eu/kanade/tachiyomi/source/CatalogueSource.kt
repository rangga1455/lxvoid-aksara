package eu.kanade.tachiyomi.source

import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import rx.Observable

interface CatalogueSource : Source {
    override val lang: String
    override val supportsLatest: Boolean

    @Suppress("DEPRECATION")
    override suspend fun getPopularManga(page: Int): MangasPage =
        fetchPopularManga(page).awaitFirstValue()

    @Suppress("DEPRECATION")
    override suspend fun getLatestUpdates(page: Int): MangasPage =
        fetchLatestUpdates(page).awaitFirstValue()

    @Suppress("DEPRECATION")
    override suspend fun getSearchManga(
        page: Int,
        query: String,
        filters: FilterList,
    ): MangasPage = fetchSearchManga(page, query, filters).awaitFirstValue()

    override suspend fun getMangaUpdate(
        manga: SManga,
        chapters: List<SChapter>,
        fetchManga: Boolean,
        fetchChapters: Boolean,
    ): SMangaUpdate = super.getMangaUpdate(manga, chapters, fetchManga, fetchChapters)

    override suspend fun getPageList(chapter: SChapter): List<Page> =
        super.getPageList(chapter)

    @Deprecated("Use getPopularManga instead")
    fun fetchPopularManga(page: Int): Observable<MangasPage> =
        Observable.error(UnsupportedOperationException("fetchPopularManga not implemented"))

    @Deprecated("Use getSearchManga instead")
    fun fetchSearchManga(
        page: Int,
        query: String,
        filters: FilterList,
    ): Observable<MangasPage> =
        Observable.error(UnsupportedOperationException("fetchSearchManga not implemented"))

    @Deprecated("Use getLatestUpdates instead")
    fun fetchLatestUpdates(page: Int): Observable<MangasPage> =
        Observable.error(UnsupportedOperationException("fetchLatestUpdates not implemented"))
}
