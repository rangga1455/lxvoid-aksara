package com.lxvoid.aksara.mihon

import android.util.Log
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.util.concurrent.Executors

/**
 * Lightweight loopback-only HTTP / HTTPS CONNECT proxy (`127.0.0.1:<port>`)
 * that resolves hostnames through [NativeMihonLoader.networkHelper.dohDns].
 *
 * Used by [com.lxvoid.aksara.WebViewActivity] via AndroidX `ProxyController`
 * so the in-app WebView respects the app's built-in DNS-over-HTTPS setting
 * and bypasses ISP DNS blocks even when Android Private DNS is off, while
 * keeping Chromium's native TLS/HTTP2/Cloudflare stack untouched end-to-end.
 */
object WebViewDohProxyServer {
    private const val TAG = "WebViewDohProxy"
    private const val CONNECT_TIMEOUT_MS = 12_000
    private const val READ_TIMEOUT_MS = 60_000
    private const val BUFFER_SIZE = 16 * 1024

    private val lock = Any()
    private val executor = Executors.newCachedThreadPool { r ->
        Thread(r, "webview-doh-proxy").apply { isDaemon = true }
    }

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var boundPort: Int = -1

    fun ensureStarted(): Int {
        val current = boundPort
        if (current > 0 && serverSocket?.isClosed == false) {
            return current
        }
        synchronized(lock) {
            val existing = boundPort
            if (existing > 0 && serverSocket?.isClosed == false) {
                return existing
            }
            val server = ServerSocket(0, 64, InetAddress.getByName("127.0.0.1"))
            serverSocket = server
            boundPort = server.localPort
            Log.i(TAG, "Started WebView DoH proxy on 127.0.0.1:$boundPort")
            executor.execute { acceptLoop(server) }
            return boundPort
        }
    }

    private fun acceptLoop(server: ServerSocket) {
        while (!server.isClosed) {
            try {
                val client = server.accept()
                if (!client.inetAddress.isLoopbackAddress) {
                    runCatching { client.close() }
                    continue
                }
                executor.execute { handleClient(client) }
            } catch (t: Throwable) {
                if (!server.isClosed) {
                    Log.w(TAG, "Accept error: ${t.message}")
                }
            }
        }
    }

    private fun handleClient(client: Socket) {
        try {
            client.tcpNoDelay = true
            client.soTimeout = READ_TIMEOUT_MS
            val input = BufferedInputStream(client.getInputStream(), BUFFER_SIZE)
            val output = client.getOutputStream()

            val headerBlock = readHeaderBlock(input)
            if (headerBlock.isEmpty()) {
                return
            }

            val lines = headerBlock.split("\r\n")
            val requestLine = lines.firstOrNull()?.trim().orEmpty()
            val parts = requestLine.split(" ")
            if (parts.size < 3) {
                sendSimpleError(output, 400, "Bad Request")
                return
            }
            val method = parts[0].uppercase()
            val target = parts[1]
            val version = parts[2]

            if (method == "CONNECT") {
                handleConnectTunnel(client, input, output, target)
            } else {
                handlePlainHttpForward(client, input, output, method, target, version, lines.drop(1))
            }
        } catch (_: Throwable) {
            // Normal client cancel/disconnect during page navigation.
        } finally {
            runCatching { client.close() }
        }
    }

    private fun handleConnectTunnel(
        client: Socket,
        clientIn: InputStream,
        clientOut: OutputStream,
        authority: String,
    ) {
        val (host, port) = parseHostPort(authority, defaultPort = 443)
        if (host.isBlank() || port !in 1..65535) {
            sendSimpleError(clientOut, 400, "Bad Request")
            return
        }

        val upstream = openDohSocket(host, port)
        if (upstream == null) {
            sendSimpleError(clientOut, 502, "Bad Gateway")
            return
        }

        try {
            clientOut.write("HTTP/1.1 200 Connection Established\r\n\r\n".toByteArray(Charsets.US_ASCII))
            clientOut.flush()

            val upIn = upstream.getInputStream()
            val upOut = upstream.getOutputStream()

            val c2u = executor.submit {
                pipeStream(clientIn, upOut)
                runCatching { upstream.shutdownOutput() }
            }
            try {
                pipeStream(upIn, clientOut)
                runCatching { client.shutdownOutput() }
            } finally {
                runCatching { c2u.get() }
            }
        } finally {
            runCatching { upstream.close() }
        }
    }

    private fun handlePlainHttpForward(
        client: Socket,
        clientIn: InputStream,
        clientOut: OutputStream,
        method: String,
        rawTarget: String,
        version: String,
        headerLines: List<String>,
    ) {
        val uri = runCatching { URI(rawTarget) }.getOrNull()
        val host = uri?.host?.takeIf { it.isNotBlank() } ?: run {
            headerLines.firstOrNull { it.startsWith("Host:", ignoreCase = true) }
                ?.substringAfter(':')
                ?.trim()
                ?.let { parseHostPort(it, 80).first }
                .orEmpty()
        }
        val port = when {
            uri != null && uri.port > 0 -> uri.port
            else -> headerLines.firstOrNull { it.startsWith("Host:", ignoreCase = true) }
                ?.substringAfter(':')
                ?.trim()
                ?.let { parseHostPort(it, 80).second }
                ?: 80
        }
        if (host.isBlank() || port !in 1..65535) {
            sendSimpleError(clientOut, 400, "Bad Request")
            return
        }

        val pathAndQuery = buildString {
            val p = uri?.rawPath
            append(if (p.isNullOrEmpty()) "/" else p)
            val q = uri?.rawQuery
            if (!q.isNullOrEmpty()) {
                append('?').append(q)
            }
        }

        val upstream = openDohSocket(host, port)
        if (upstream == null) {
            sendSimpleError(clientOut, 502, "Bad Gateway")
            return
        }

        try {
            val upOut = upstream.getOutputStream()
            val upIn = upstream.getInputStream()

            val reqBuf = StringBuilder()
            reqBuf.append(method).append(' ').append(pathAndQuery).append(' ').append(version).append("\r\n")
            var hasHost = false
            var contentLength = 0L
            for (line in headerLines) {
                if (line.isBlank()) continue
                val lower = line.lowercase()
                if (lower.startsWith("proxy-connection:") || lower.startsWith("connection:")) {
                    continue
                }
                if (lower.startsWith("host:")) hasHost = true
                if (lower.startsWith("content-length:")) {
                    contentLength = line.substringAfter(':').trim().toLongOrNull() ?: 0L
                }
                reqBuf.append(line).append("\r\n")
            }
            if (!hasHost) {
                reqBuf.append("Host: ").append(if (port == 80) host else "$host:$port").append("\r\n")
            }
            reqBuf.append("Connection: close\r\n\r\n")

            upOut.write(reqBuf.toString().toByteArray(Charsets.ISO_8859_1))
            if (contentLength > 0) {
                copyFixedBytes(clientIn, upOut, contentLength)
            }
            upOut.flush()

            pipeStream(upIn, clientOut)
            runCatching { client.shutdownOutput() }
        } finally {
            runCatching { upstream.close() }
        }
    }

    private fun openDohSocket(host: String, port: Int): Socket? {
        val addresses = runCatching {
            NativeMihonLoader.networkHelper.dohDns.lookup(host)
        }.onFailure { err ->
            Log.w(TAG, "DoH lookup failed for $host: ${err.message}")
        }.getOrNull().orEmpty()

        for (addr in addresses) {
            val s = Socket()
            try {
                s.tcpNoDelay = true
                s.soTimeout = READ_TIMEOUT_MS
                s.connect(InetSocketAddress(addr, port), CONNECT_TIMEOUT_MS)
                return s
            } catch (_: Throwable) {
                runCatching { s.close() }
            }
        }
        return null
    }

    private fun parseHostPort(authority: String, defaultPort: Int): Pair<String, Int> {
        val trimmed = authority.trim()
        if (trimmed.startsWith("[")) {
            val closeBracket = trimmed.indexOf(']')
            if (closeBracket > 1) {
                val host = trimmed.substring(1, closeBracket)
                val rest = trimmed.substring(closeBracket + 1)
                val port = if (rest.startsWith(":")) {
                    rest.substring(1).toIntOrNull() ?: defaultPort
                } else {
                    defaultPort
                }
                return host to port
            }
        }
        val colon = trimmed.lastIndexOf(':')
        return if (colon > 0) {
            val host = trimmed.substring(0, colon)
            val port = trimmed.substring(colon + 1).toIntOrNull() ?: defaultPort
            host to port
        } else {
            trimmed to defaultPort
        }
    }

    private fun readHeaderBlock(input: InputStream): String {
        val buf = ByteArrayOutputStream(512)
        var state = 0
        var count = 0
        while (count < 32 * 1024) {
            val b = input.read()
            if (b == -1) break
            buf.write(b)
            count++
            state = when {
                state == 0 && b == '\r'.code -> 1
                state == 1 && b == '\n'.code -> 2
                state == 2 && b == '\r'.code -> 3
                state == 3 && b == '\n'.code -> return buf.toString(Charsets.ISO_8859_1.name())
                b == '\r'.code -> 1
                else -> 0
            }
        }
        return ""
    }

    private fun pipeStream(input: InputStream, output: OutputStream) {
        val buffer = ByteArray(BUFFER_SIZE)
        try {
            while (true) {
                val n = input.read(buffer)
                if (n <= 0) break
                output.write(buffer, 0, n)
                output.flush()
            }
        } catch (_: Throwable) {
            // Stream closed by peer.
        }
    }

    private fun copyFixedBytes(input: InputStream, output: OutputStream, length: Long) {
        val buffer = ByteArray(BUFFER_SIZE)
        var remaining = length
        while (remaining > 0) {
            val toRead = minOf(remaining, buffer.size.toLong()).toInt()
            val n = input.read(buffer, 0, toRead)
            if (n <= 0) break
            output.write(buffer, 0, n)
            remaining -= n
        }
    }

    private fun sendSimpleError(output: OutputStream, code: Int, reason: String) {
        runCatching {
            val msg = "HTTP/1.1 $code $reason\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            output.write(msg.toByteArray(Charsets.US_ASCII))
            output.flush()
        }
    }
}
