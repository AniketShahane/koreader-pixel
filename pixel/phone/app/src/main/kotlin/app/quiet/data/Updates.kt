package app.quiet.data

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import javax.net.ssl.HttpsURLConnection

/**
 * Gets new versions from this project's GitHub releases. Nothing that comes from here is trusted:
 * Updater and Android both check that an app was signed with the same key as this one.
 */
object Updates {
    const val PAGE = "https://github.com/AniketShahane/koreader-pixel/releases/download/quiet-app"
    private val FILES = setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com")
    private const val MAX = 40L * 1024 * 1024

    fun app(version: Int) = "$PAGE/Quiet-1.$version.apk"

    /** The number of the newest version. */
    fun newest(): Int = get("$PAGE/version.txt") { version(it.readNBytes(16).decodeToString()) }

    fun version(text: String): Int =
        text.trim().takeIf { Regex("[1-9][0-9]{0,8}").matches(it) }?.toInt() ?: throw IOException("not a version")

    fun download(version: Int, to: File) = get(app(version)) { from ->
        to.outputStream().use { out ->
            val part = ByteArray(64 * 1024)
            var size = 0L
            while (true) {
                val n = from.read(part)
                if (n < 0) break
                size += n
                if (size > MAX) throw IOException("too big")
                out.write(part, 0, n)
            }
        }
    }

    private fun <T> get(address: String, read: (InputStream) -> T): T {
        var url = address
        repeat(4) {
            if (!allowed(url)) throw IOException("unexpected address")
            val c = URL(url).openConnection() as HttpsURLConnection
            try {
                c.instanceFollowRedirects = false // so every step is checked
                c.connectTimeout = 15_000
                c.readTimeout = 30_000
                c.useCaches = false
                c.setRequestProperty("User-Agent", "Quiet") // else it names the phone's model
                when (val code = c.responseCode) {
                    HttpURLConnection.HTTP_OK -> return c.inputStream.use(read)
                    301, 302, 303, 307 -> url = c.getHeaderField("Location").orEmpty()
                    else -> throw IOException("HTTP $code")
                }
            } finally {
                c.disconnect()
            }
        }
        throw IOException("too many redirects")
    }

    fun allowed(url: String): Boolean {
        val u = runCatching { URI(url) }.getOrNull() ?: return false
        if (u.scheme != "https" || u.port != -1 || u.userInfo != null) return false
        return u.host in FILES || u.host == "github.com" && url.startsWith("$PAGE/") && ".." !in url
    }
}
