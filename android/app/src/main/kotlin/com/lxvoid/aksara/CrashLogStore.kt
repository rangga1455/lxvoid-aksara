package com.lxvoid.aksara

import android.content.Context
import android.util.Log
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Lightweight rotating crash & diagnostic log persisted inside app filesDir.
 * Captures uncaught JVM/Android crashes as well as handled extension errors
 * so users can inspect or share them from Settings -> Advanced -> Crash Logs.
 */
object CrashLogStore {
    private const val TAG = "CrashLogStore"
    private const val FILE_NAME = "native_crash_logs.txt"
    private const val MAX_BYTES = 256 * 1024L
    private const val TRIM_BYTES = 128 * 1024

    private val lock = Any()
    @Volatile
    private var appContext: Context? = null
    @Volatile
    private var installed = false

    fun install(context: Context) {
        appContext = context.applicationContext
        synchronized(lock) {
            if (installed) return
            installed = true
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
                try {
                    append(
                        tag = "UncaughtThread:${thread.name}",
                        message = throwable.message ?: throwable.javaClass.simpleName,
                        throwable = throwable,
                    )
                } catch (_: Throwable) {
                }
                previous?.uncaughtException(thread, throwable)
            }
        }
    }

    private fun resolveFile(): File? {
        val ctx = appContext ?: return null
        return File(ctx.filesDir, FILE_NAME)
    }

    private fun nowIso(): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        fmt.timeZone = TimeZone.getTimeZone("UTC")
        return fmt.format(Date())
    }

    fun append(tag: String, message: String, throwable: Throwable? = null) {
        val file = resolveFile() ?: return
        val entry = buildString {
            append("=== [").append(nowIso()).append("] [").append(tag).append("] ===\n")
            append(message.trim()).append('\n')
            if (throwable != null) {
                val sw = StringWriter()
                throwable.printStackTrace(PrintWriter(sw))
                val lines = sw.toString().lines().take(24)
                for (line in lines) {
                    append(line).append('\n')
                }
            }
            append('\n')
        }
        synchronized(lock) {
            try {
                file.parentFile?.mkdirs()
                file.appendText(entry, Charsets.UTF_8)
                if (file.length() > MAX_BYTES) {
                    val content = file.readText(Charsets.UTF_8)
                    val cutStart = (content.length - TRIM_BYTES).coerceAtLeast(0)
                    val boundary = content.indexOf("=== [", cutStart)
                    val trimmed = if (boundary >= 0) content.substring(boundary) else content.substring(cutStart)
                    file.writeText(trimmed, Charsets.UTF_8)
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Failed writing crash log: ${t.message}")
            }
        }
    }

    fun readLogs(): String {
        val file = resolveFile() ?: return ""
        return synchronized(lock) {
            if (!file.exists()) "" else runCatching { file.readText(Charsets.UTF_8) }.getOrDefault("")
        }
    }

    fun clearLogs() {
        val file = resolveFile() ?: return
        synchronized(lock) {
            runCatching { if (file.exists()) file.delete() }
        }
    }
}
