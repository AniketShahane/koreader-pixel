package app.quiet.data

import app.quiet.domain.Choices
import app.quiet.domain.Note
import app.quiet.domain.Question
import com.anthropic.client.okhttp.AnthropicOkHttpClient
import com.anthropic.core.JsonValue
import com.anthropic.models.messages.JsonOutputFormat
import com.anthropic.models.messages.MessageCreateParams
import com.anthropic.models.messages.OutputConfig
import com.anthropic.models.messages.StopReason
import org.json.JSONObject
import java.time.Duration

/** Asks Claude one yes-or-no question. Whatever a message says, it can't get more than a "yes" out of it. */
class Claude(key: String, private val model: String, baseUrl: String? = null) : AutoCloseable {
    private val client = AnthropicOkHttpClient.builder().apiKey(key)
        .apply { baseUrl?.let(::baseUrl) }
        .timeout(Duration.ofSeconds(25)).maxRetries(0).build()

    /** Null when there's no usable answer. */
    fun needsYou(n: Note, c: Choices = Choices(), now: String = ""): Boolean? {
        val answer = client.messages().create(
            MessageCreateParams.builder()
                .model(model)
                .maxTokens(2048L)
                .system(Question.SYSTEM)
                .addUserMessage(Question.ask(n, c, now))
                .outputConfig(OutputConfig.builder().effort(OutputConfig.Effort.LOW).format(FORMAT).build())
                .build()
        )
        if (answer.stopReason().orElse(null) != StopReason.END_TURN) return null
        val text = answer.content().mapNotNull { it.text().orElse(null)?.text() }.joinToString("")
        return runCatching { JSONObject(text).getBoolean("needs_them") }.getOrNull()
    }

    override fun close() = client.close()

    companion object {
        const val SONNET = "claude-sonnet-5-6"
        const val HAIKU = "claude-haiku-5-5"

        private val FORMAT = JsonOutputFormat.builder().schema(
            JsonOutputFormat.Schema.builder()
                .putAdditionalProperty("type", JsonValue.from("object"))
                .putAdditionalProperty("properties", JsonValue.from(mapOf("needs_them" to mapOf("type" to "boolean"))))
                .putAdditionalProperty("required", JsonValue.from(listOf("needs_them")))
                .putAdditionalProperty("additionalProperties", JsonValue.from(false))
                .build()
        ).build()
    }
}
