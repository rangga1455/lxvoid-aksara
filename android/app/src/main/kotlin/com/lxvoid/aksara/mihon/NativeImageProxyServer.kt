package com.lxvoid.aksara.mihon

import android.util.Log
import android.util.LruCache
import eu.kanade.tachiyomi.network.GET
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.runBlocking
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.security.SecureRandom
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Loopback-only (`127.0.0.1`) token-authenticated HTTP image proxy that routes
 * manga covers and chapter pages through each Mihon `HttpSource`'s own
 * `OkHttpClient` (preserving custom headers, cookies, DoH, Brotli/Zstd, and
 * image-descrambling interceptors) so Flutter's `UniversalImage` / `libavif`
 * and `DownloadService` work identically to Windows Suwayomi.
 */
object NativeImageProxyServer {
    private const val TAG = "NativeImageProxy"
    private const val MAX_REQUEST_LINE_BYTES = 16 * 1024

    private val started = AtomicBoolean(false)
    private val token: String = ByteArray(24).also { SecureRandom().nextBytes(it) }
        .joinToString("") { "%02x".format(it) }

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var port: Int = 0

    private val workerPool = Executors.newFixedThreadPool(12)

    // Caches lazy `source.getImageUrl(page)` results so huge single-chapter
    // comics resolve pages on demand instead of blocking chapter open.
    private val resolvedPageUrlCache = LruCache<String, String>(512)

    @Synchronized
    fun ensureStarted(): String {
        if (!started.get()) {
            val ipv4Loopback = InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))
            val socket = ServerSocket(0, 64, ipv4Loopback)
            serverSocket = socket
            port = socket.localPort
            started.set(true)
            Thread({ acceptLoop(socket) }, "LxvoidMihonImgProxy").apply {
                isDaemon = true
                start()
            }
            Log.i(TAG, "Loopback image proxy listening on 127.0.0.1:$port")
        }
        return baseUrl()
    }

    fun origin(): String = "http://127.0.0.1:$port"

    fun baseUrl(): String = "http://127.0.0.1:$port/mihon-proxy/$token"

    private fun acceptLoop(server: ServerSocket) {
        while (!server.isClosed) {
            try {
                val client = server.accept()
                client.soTimeout = 30_000
                workerPool.execute { handleClient(client) }
            } catch (_: Throwable) {
                if (server.isClosed) break
            }
        }
    }

    private fun handleClient(socket: Socket) {
        socket.use { sock ->
            try {
                val input = BufferedInputStream(sock.getInputStream())
                val output = BufferedOutputStream(sock.getOutputStream())

                val requestLine = readLineAscii(input) ?: return
                // Drain remaining request headers
                while (true) {
                    val hdr = readLineAscii(input) ?: break
                    if (hdr.isEmpty()) break
                }

                val parts = requestLine.split(" ")
                if (parts.size < 2) {
                    writeSimpleError(output, 400, "Bad Request")
                    return
                }
                val method = parts[0].uppercase()
                if (method != "GET" && method != "HEAD") {
                    writeSimpleError(output, 405, "Method Not Allowed")
                    return
                }

                val rawTarget = parts[1]
                val qIdx = rawTarget.indexOf('?')
                val path = if (qIdx >= 0) rawTarget.substring(0, qIdx) else rawTarget
                val queryStr = if (qIdx >= 0) rawTarget.substring(qIdx + 1) else ""

                val expectedPrefix = "/mihon-proxy/$token/"
                if (!path.startsWith(expectedPrefix)) {
                    writeSimpleError(output, 403, "Forbidden")
                    return
                }
                val route = path.substring(expectedPrefix.length)
                val params = parseQueryParams(queryStr)
                val sourceId = params["sourceId"].orEmpty()
                runBlocking { NativeMihonLoader.awaitReady() }
                val source = NativeMihonLoader.getSource(sourceId) as? HttpSource
                if (source == null) {
                    writeSimpleError(output, 404, "Source not loaded")
                    return
                }

                when (route) {
                    "cover" -> {
                        val rawUrl = resolveAbsoluteUrl(source, params["url"].orEmpty())
                        if (rawUrl.isBlank()) {
                            writeSimpleError(output, 400, "Missing url")
                            return
                        }
                        // Matches Mihon's MangaCoverFetcher: covers use GET(url, source.headers)
                        // on source.client so custom OkHttp interceptors (e.g. Hitomi's
                        // imageUrlInterceptor) run while preserving source.headers' Referer
                        // instead of overwriting it with an empty Page.url.
                        val req = GET(rawUrl, source.headers)
                        streamOkHttpResponse(source, req, output, route = "cover", headOnly = method == "HEAD")
                    }
                    "page" -> {
                        var imageUrl = resolveAbsoluteUrl(source, params["url"].orEmpty())
                        val pageUrl = params["pageUrl"].orEmpty()
                        val pageIndex = params["index"]?.toIntOrNull() ?: 0
                        val page = Page(
                            index = pageIndex,
                            url = pageUrl,
                            imageUrl = imageUrl.ifBlank { null },
                        )
                        var lazyCacheKey: String? = null
                        if (page.imageUrl.isNullOrBlank() && pageUrl.isNotBlank()) {
                            val cacheKey = "$sourceId::$pageUrl"
                            lazyCacheKey = cacheKey
                            imageUrl = resolvedPageUrlCache.get(cacheKey)
                                ?: resolveAbsoluteUrl(
                                    source,
                                    runBlocking { source.getImageUrl(page) },
                                ).also { resolved ->
                                    if (resolved.isNotBlank()) {
                                        resolvedPageUrlCache.put(cacheKey, resolved)
                                    }
                                }
                            page.imageUrl = imageUrl
                        }
                        if (page.imageUrl.isNullOrBlank()) {
                            writeSimpleError(output, 404, "No imageUrl resolved")
                            return
                        }
                        var req = source.buildNativeImageRequest(page)
                        val defaultReferer = source.headers["Referer"]
                        if (req.header("Referer").isNullOrBlank() && !defaultReferer.isNullOrBlank()) {
                            req = req.newBuilder().header("Referer", defaultReferer).build()
                        }
                        val statusCode = streamOkHttpResponse(
                            source,
                            req,
                            output,
                            route = "page",
                            headOnly = method == "HEAD",
                        )
                        // Evict cached lazy URL on upstream error so a retry re-resolves fresh signed links.
                        if (statusCode >= 400 && lazyCacheKey != null) {
                            resolvedPageUrlCache.remove(lazyCacheKey)
                        }
                    }
                    else -> writeSimpleError(output, 404, "Not Found")
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Proxy request failed: ${t.message}")
                runCatching {
                    val out = BufferedOutputStream(sock.getOutputStream())
                    writeSimpleError(out, 502, "Bad Gateway")
                }
            }
        }
    }

    private fun resolveAbsoluteUrl(source: HttpSource, raw: String): String {
        val cleaned = raw
            .trim()
            .replace("\\", "")
            .replace("\r", "")
            .replace("\n", "")
            .replace("\t", "")
            .replace(" ", "%20")
        if (cleaned.isEmpty()) return ""
        if (cleaned.startsWith("http://") || cleaned.startsWith("https://")) return cleaned
        if (cleaned.startsWith("//")) return "https:$cleaned"
        val base = source.baseUrl.trimEnd('/')
        if (base.isEmpty()) return cleaned
        return if (cleaned.startsWith("/")) "$base$cleaned" else "$base/$cleaned"
    }

    private fun streamOkHttpResponse(
        source: HttpSource,
        request: okhttp3.Request,
        output: BufferedOutputStream,
        route: String,
        headOnly: Boolean,
    ): Int {
        fun executeWithIoRetry(req: okhttp3.Request): okhttp3.Response {
            return try {
                source.client.newCall(req).execute()
            } catch (firstErr: java.io.IOException) {
                // Retry once on transient HTTP/2 stream resets (common on image CDNs).
                Log.d(TAG, "Retrying $route after transient IO error: ${firstErr.message}")
                source.client.newCall(req).execute()
            }
        }

        var response = executeWithIoRetry(request)
        // If an external image CDN rejects a cross-origin Referer (403) or redirects to
        // an HTML error/hotlink page, retry once with toggled Referer before failing.
        val firstCt = response.header("Content-Type").orEmpty().lowercase()
        val looksHtml = response.code in 200..299 &&
            (firstCt.startsWith("text/html") || firstCt.startsWith("application/xhtml"))
        if (route == "page" && (response.code == 403 || looksHtml)) {
            val origReferer = request.header("Referer")
            val altReq = if (!origReferer.isNullOrBlank()) {
                request.newBuilder().removeHeader("Referer").build()
            } else {
                val base = source.baseUrl.trimEnd('/')
                if (base.isNotEmpty()) {
                    request.newBuilder().header("Referer", "$base/").build()
                } else {
                    null
                }
            }
            if (altReq != null) {
                val retryResp = runCatching { executeWithIoRetry(altReq) }.getOrNull()
                if (retryResp != null) {
                    val retryCt = retryResp.header("Content-Type").orEmpty().lowercase()
                    val retryHtml = retryResp.code in 200..299 &&
                        (retryCt.startsWith("text/html") || retryCt.startsWith("application/xhtml"))
                    if (retryResp.isSuccessful && !retryHtml) {
                        response.close()
                        response = retryResp
                    } else {
                        retryResp.close()
                    }
                }
            }
        }

        return response.use { resp ->
            val code = resp.code
            val contentType = resp.header("Content-Type") ?: "application/octet-stream"
            val lowerCt = contentType.lowercase()
            // Never stream an HTML login/Cloudflare page as HTTP 200 image bytes,
            // otherwise Flutter's image cache will persist corrupt HTML for hours.
            if (code in 200..299 &&
                (lowerCt.startsWith("text/html") || lowerCt.startsWith("application/xhtml"))
            ) {
                Log.w(TAG, "Upstream $route returned HTML ($contentType) instead of image for ${request.url}")
                writeSimpleError(output, 502, "Upstream returned HTML instead of image")
                return 502
            }

            val reason = resp.message.ifBlank { if (code == 200) "OK" else "Error" }
            val body = resp.body
            val contentLength = body.contentLength()
            if (code >= 400) {
                Log.w(TAG, "Upstream $route HTTP $code ($contentType) for ${request.url}")
            }

            val headerSb = StringBuilder()
            headerSb.append("HTTP/1.1 ").append(code).append(' ').append(reason).append("\r\n")
            headerSb.append("Content-Type: ").append(contentType).append("\r\n")
            if (contentLength >= 0L) {
                headerSb.append("Content-Length: ").append(contentLength).append("\r\n")
            }
            if (code in 200..299) {
                headerSb.append("Cache-Control: private, max-age=3600\r\n")
            } else {
                headerSb.append("Cache-Control: no-store\r\n")
            }
            headerSb.append("Connection: close\r\n\r\n")
            output.write(headerSb.toString().toByteArray(Charsets.ISO_8859_1))

            if (!headOnly) {
                body.byteStream().use { stream ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val n = stream.read(buf)
                        if (n <= 0) break
                        output.write(buf, 0, n)
                    }
                }
            }
            output.flush()
            code
        }
    }

    private fun writeSimpleError(output: BufferedOutputStream, code: Int, message: String) {
        val body = message.toByteArray(Charsets.UTF_8)
        val hdr = "HTTP/1.1 $code $message\r\n" +
            "Content-Type: text/plain; charset=utf-8\r\n" +
            "Content-Length: ${body.size}\r\n" +
            "Connection: close\r\n\r\n"
        output.write(hdr.toByteArray(Charsets.ISO_8859_1))
        output.write(body)
        output.flush()
    }

    private fun readLineAscii(input: BufferedInputStream): String? {
        val baos = ByteArrayOutputStream(128)
        var prev = -1
        while (baos.size() < MAX_REQUEST_LINE_BYTES) {
            val b = input.read()
            if (b == -1) {
                return if (baos.size() == 0) null else baos.toString("ISO-8859-1")
            }
            if (b == '\n'.code) {
                val bytes = baos.toByteArray()
                val len = if (prev == '\r'.code && bytes.isNotEmpty()) bytes.size - 1 else bytes.size
                return String(bytes, 0, len, Charsets.ISO_8859_1)
            }
            baos.write(b)
            prev = b
        }
        return baos.toString("ISO-8859-1")
    }

    private fun parseQueryParams(query: String): Map<String, String> {
        if (query.isEmpty()) return emptyMap()
        val map = LinkedHashMap<String, String>()
        for (pair in query.split('&')) {
            if (pair.isEmpty()) continue
            val eq = pair.indexOf('=')
            val k = if (eq >= 0) pair.substring(0, eq) else pair
            val v = if (eq >= 0) pair.substring(eq + 1) else ""
            map[urlDecode(k)] = urlDecode(v)
        }
        return map
    }

    private fun urlDecode(raw: String): String =
        runCatching { URLDecoder.decode(raw, "UTF-8") }.getOrElse { raw }
}
