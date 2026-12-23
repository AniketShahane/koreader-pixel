package app.quiet.data

import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/**
 * Hands the Kindle its sealed answer over the home Wi-Fi. It runs only while the code is on
 * the screen, and knows one page. Anyone may fetch it: without the code it's noise.
 */
class PairServer(address: InetAddress, private val answer: String, port: Int = PORT) : Closeable {
    private val server = ServerSocket().apply {
        reuseAddress = true
        bind(InetSocketAddress(address, port), 4)
    }
    val port get() = server.localPort

    init {
        thread(isDaemon = true, name = "pair") {
            while (!server.isClosed) try { server.accept().use(::serve) } catch (_: IOException) { }
        }
    }

    private fun serve(s: Socket) {
        s.soTimeout = 2_000
        val end = System.nanoTime() + 5_000_000_000 // nobody holds the line for long
        fun late() = System.nanoTime() > end
        val line = StringBuilder()
        val input = s.getInputStream()
        while (line.length < 200 && !late()) {
            val c = input.read()
            if (c < 0 || c == '\n'.code) break
            line.append(c.toChar())
        }
        // Read the rest of the request, or closing would cut the answer off
        var breaks = 1
        for (i in 0 until 8_000) {
            if (breaks == 2 || late()) break
            when (input.read()) { -1 -> break; '\n'.code -> breaks++; '\r'.code -> Unit; else -> breaks = 0 }
        }
        val ok = line.startsWith("GET /pair ")
        val body = if (ok) answer else ""
        s.getOutputStream().apply {
            write(("HTTP/1.1 ${if (ok) "200 OK" else "404 Not Found"}\r\nContent-Type: text/plain\r\n" +
                "Cache-Control: no-store\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body").toByteArray())
            flush()
        }
    }

    override fun close() = server.close()

    companion object { const val PORT = 47823 }
}
