package app.quiet.data

import java.io.Closeable
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/**
 * Hands the Kindle its sealed answer over the home Wi-Fi. It runs only while the code is on
 * the screen, and knows one page. Anyone may fetch it: without the code it's noise.
 */
class PairServer(address: InetAddress, private val answer: String, private val onFetched: () -> Unit, port: Int = PORT) : Closeable {
    private val server = ServerSocket().apply {
        reuseAddress = true
        bind(InetSocketAddress(address, port), 4)
    }
    val port get() = server.localPort

    init {
        thread(isDaemon = true, name = "pair") {
            while (!server.isClosed) runCatching { server.accept().use(::serve) }
        }
    }

    private fun serve(s: Socket) {
        s.soTimeout = 3_000
        val line = StringBuilder()
        val input = s.getInputStream()
        while (line.length < 200) {
            val c = input.read()
            if (c < 0 || c == '\n'.code) break
            line.append(c.toChar())
        }
        // Read the rest of the request, or closing would cut the answer off
        var end = 0
        for (i in 0 until 8_000) {
            when (input.read()) { -1 -> break; '\n'.code -> if (++end == 2) break; '\r'.code -> Unit; else -> end = 0 }
            if (end == 1 && input.available() == 0) break
        }
        val ok = line.startsWith("GET /pair ")
        val body = if (ok) answer else ""
        s.getOutputStream().apply {
            write(("HTTP/1.1 ${if (ok) "200 OK" else "404 Not Found"}\r\nContent-Type: text/plain\r\n" +
                "Cache-Control: no-store\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body").toByteArray())
            flush()
        }
        if (ok) onFetched()
    }

    override fun close() = server.close()

    companion object { const val PORT = 47823 }
}
