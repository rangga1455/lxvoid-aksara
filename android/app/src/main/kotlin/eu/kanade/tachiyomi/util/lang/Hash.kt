package eu.kanade.tachiyomi.util.lang

import java.security.MessageDigest

object Hash {
    private val chars = "0123456789abcdef".toCharArray()

    fun sha256(bytes: ByteArray): String =
        encodeHex(MessageDigest.getInstance("SHA-256").digest(bytes))

    fun sha256(str: String): String = sha256(str.toByteArray(Charsets.UTF_8))

    fun md5(bytes: ByteArray): String =
        encodeHex(MessageDigest.getInstance("MD5").digest(bytes))

    fun md5(str: String): String = md5(str.toByteArray(Charsets.UTF_8))

    private fun encodeHex(bytes: ByteArray): String {
        val out = CharArray(bytes.size * 2)
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            out[i * 2] = chars[v ushr 4]
            out[i * 2 + 1] = chars[v and 0x0F]
        }
        return String(out)
    }
}
