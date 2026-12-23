package app.quiet

import app.quiet.data.Claude
import app.quiet.domain.Note
import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetSocketAddress

/** The real SDK against a stand-in for the API. */
class ClaudeTest {
    private var asked = ""
    private var reply = ""
    private var stop = "end_turn"
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply {
        createContext("/v1/messages") { x ->
            asked = x.requestBody.readBytes().decodeToString()
            val body = JSONObject("""{"id":"m","type":"message","role":"assistant","model":"claude-sonnet-5-6","stop_sequence":null,
                "usage":{"input_tokens":1,"output_tokens":1},"content":[{"type":"text","text":""}]}""").put("stop_reason", stop)
            body.getJSONArray("content").getJSONObject(0).put("text", reply)
            val out = body.toString().toByteArray()
            x.responseHeaders.add("Content-Type", "application/json")
            x.sendResponseHeaders(200, out.size.toLong())
            x.responseBody.use { it.write(out) }
        }
        start()
    }
    @After fun stop() = server.stop(0)

    @Test fun `a yes, a no, and anything else`() {
        val n = Note("secret-key", "com.whatsapp", "WhatsApp", "Maya Lopez", "Maya here, dinner Friday?", 5, person = true)
        Claude("test", Claude.SONNET, "http://127.0.0.1:${server.address.port}").use { c ->
            reply = """{"needs_them":true}"""; assertEquals(true, c.needsYou(n))
            val sent = JSONObject(asked)
            assertEquals("claude-sonnet-5-6", sent.getString("model"))
            assertEquals("low", sent.getJSONObject("output_config").getString("effort"))
            assertEquals("json_schema", sent.getJSONObject("output_config").getJSONObject("format").getString("type"))
            assertTrue(asked.contains("dinner Friday"))
            for (bad in listOf("Maya", "Lopez", "WhatsApp", "secret-key")) assertFalse(bad, asked.contains(bad))
            reply = """{"needs_them":false}"""; assertEquals(false, c.needsYou(n))
            reply = "Sure! Yes"; assertNull(c.needsYou(n))
            reply = """{"needs_them":true}"""; stop = "refusal"; assertNull(c.needsYou(n))
        }
    }
}
