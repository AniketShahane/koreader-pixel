package app.quiet.data

import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import javax.net.ssl.HttpsURLConnection

/** Talks to the script in your Google account (pixel/relay), and to nothing else. */
object Relay {
    private val ADDRESS = Regex("https://script\\.google\\.com/macros/s/[A-Za-z0-9_-]+/exec")
    private val HOSTS = setOf("script.google.com", "script.googleusercontent.com")
    private const val MAX = 64 * 1024

    /** The script's address in whatever was pasted, or null. */
    fun address(pasted: String): String? = ADDRESS.find(pasted)?.value

    fun post(address: String, json: String): JSONObject {
        require(ADDRESS.matches(address))
        var url = address
        var body: String? = json
        repeat(4) {
            if (!allowed(url)) throw IOException("unexpected address")
            val c = URL(url).openConnection() as HttpsURLConnection
            try {
                c.instanceFollowRedirects = false // so every step is checked
                c.connectTimeout = 15_000
                c.readTimeout = 30_000
                c.useCaches = false
                body?.let {
                    c.requestMethod = "POST"
                    c.doOutput = true
                    c.setRequestProperty("Content-Type", "application/json")
                    c.outputStream.use { out -> out.write(it.toByteArray()) }
                }
                when (val code = c.responseCode) {
                    HttpURLConnection.HTTP_OK -> {
                        val text = c.inputStream.use { it.readNBytes(MAX) }.decodeToString()
                        return try { JSONObject(text) } catch (_: JSONException) { throw IOException("not our script") }
                    }
                    // Google hands the answer over at a second address
                    301, 302, 303, 307 -> { url = c.getHeaderField("Location").orEmpty(); body = null }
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
        return u.scheme == "https" && u.host in HOSTS && u.port == -1 && u.userInfo == null
    }
}
