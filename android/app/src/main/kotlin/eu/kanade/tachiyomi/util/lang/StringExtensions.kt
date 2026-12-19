@file:JvmName("StringExtensionsKt")

package eu.kanade.tachiyomi.util.lang

import java.nio.charset.StandardCharsets

fun String.chop(count: Int, replacement: String = "…"): String {
    return if (length > count) {
        take(count - replacement.length.coerceAtMost(count)) + replacement
    } else {
        this
    }
}

fun String.truncateCenter(maxLength: Int, replacement: String = "…"): String {
    if (length <= maxLength) return this
    val part = ((maxLength - replacement.length) / 2).coerceAtLeast(1)
    return take(part) + replacement + takeLast(part)
}

fun String.compareToCaseInsensitiveNaturalOrder(other: String): Int {
    return lowercase().compareTo(other.lowercase())
}

fun String.byteSize(): Int = toByteArray(StandardCharsets.UTF_8).size

fun String.takeBytes(maxBytes: Int): String {
    if (byteSize() <= maxBytes) return this
    val sb = StringBuilder()
    var used = 0
    for (ch in this) {
        val b = ch.toString().toByteArray(StandardCharsets.UTF_8).size
        if (used + b > maxBytes) break
        sb.append(ch)
        used += b
    }
    return sb.toString()
}
