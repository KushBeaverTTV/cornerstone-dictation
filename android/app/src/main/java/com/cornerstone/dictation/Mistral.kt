package com.cornerstone.dictation

import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** The three Mistral calls the app makes. Blocking; call off the main thread. */
class Mistral(private val key: String, private val base: String = "https://api.mistral.ai/v1") {

    class ApiError(val code: Int, message: String) : IOException(message)

    private fun open(path: String, timeoutMs: Int): HttpURLConnection {
        val c = URL(base + path).openConnection() as HttpURLConnection
        c.connectTimeout = 15_000
        c.readTimeout = timeoutMs
        c.setRequestProperty("Authorization", "Bearer $key")
        return c
    }

    private fun read(c: HttpURLConnection): JSONObject {
        val code = c.responseCode
        val body = (if (code in 200..299) c.inputStream else c.errorStream)?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
        if (code !in 200..299) {
            val detail = try { JSONObject(body).let { it.optString("message").ifEmpty { it.optString("detail") } } } catch (e: Exception) { "" }
            throw ApiError(code, when (code) {
                401, 403 -> "Mistral rejected the key."
                429 -> "Mistral rate limit reached. Try again in a moment."
                else -> "Mistral error $code. ${detail.take(160)}".trim()
            })
        }
        return JSONObject(body)
    }

    /** Speech to text. [wav] is a complete WAV file. */
    fun transcribe(wav: ByteArray, model: String, language: String, bias: List<String> = emptyList()): String {
        val boundary = "----cornerstone" + System.nanoTime()
        val out = ByteArrayOutputStream()
        fun field(name: String, value: String) =
            out.write("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n".toByteArray())
        field("model", model)
        if (language.isNotBlank()) field("language", language.trim())
        // Names and terms the speech model should spell this way; one field per term.
        for (term in bias) field("context_bias", term.replace("\r", " ").replace("\n", " "))
        out.write("--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"take.wav\"\r\nContent-Type: audio/wav\r\n\r\n".toByteArray())
        out.write(wav)
        out.write("\r\n--$boundary--\r\n".toByteArray())
        val c = open("/audio/transcriptions", 120_000)
        try {
            c.requestMethod = "POST"; c.doOutput = true
            c.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
            c.setFixedLengthStreamingMode(out.size())
            c.outputStream.use { out.writeTo(it) }
            return read(c).optString("text").trim()
        } finally { c.disconnect() }
    }

    /**
     * Cleanup of a transcript in the given style. Returns the model's text, unchecked.
     * [before] is what is already written ahead of the cursor: read by the model, never returned.
     */
    fun polish(raw: String, model: String, system: String, styleName: String, styleText: String, vocabulary: String, before: String = ""): String {
        var sys = system
        if (vocabulary.isNotBlank()) sys += "\n\n## Vocabulary list\n" + vocabularyTerms(vocabulary).joinToString(", ")
        sys += "\n\n## Output\nReply with a JSON object and nothing else: {\"text\": \"<the final text to insert>\"}." +
            "\nThe text is only the new dictation. Never repeat or rewrite anything from <already_written>."
        var user = "Style: $styleName. $styleText\n\n"
        if (before.isNotBlank()) user += "<already_written>\n${before.takeLast(600)}\n</already_written>\n\n"
        user += "<transcript>\n$raw\n</transcript>"
        val payload = JSONObject()
            .put("model", model).put("temperature", 0)
            .put("response_format", JSONObject().put("type", "json_object"))
            .put("messages", JSONArray()
                .put(JSONObject().put("role", "system").put("content", sys))
                .put(JSONObject().put("role", "user").put("content", user)))
        val c = open("/chat/completions", 45_000)
        try {
            c.requestMethod = "POST"; c.doOutput = true
            c.setRequestProperty("Content-Type", "application/json")
            c.outputStream.use { it.write(payload.toString().toByteArray()) }
            val content = read(c).optJSONArray("choices")?.optJSONObject(0)?.optJSONObject("message")?.optString("content") ?: ""
            // A reply that is not the asked-for object is refused: the caller types what was heard.
            val text = try { JSONObject(content).let { if (it.isNull("text")) "" else it.optString("text") } } catch (e: Exception) { "" }
            return text.replace(Regex("</?(transcript|already_written)>"), "").trim()
        } finally { c.disconnect() }
    }

    data class Budget(val initial: Double, val usedPercent: Double, val resetAt: String)
    data class Account(val models: List<String>, val vibe: Budget?, val api: Budget?) {
        val speechModels get() = models.filter { it.contains("voxtral", true) && it.contains("transcribe", true) }
        fun bestOfflineSpeech(current: String): String? {
            val offline = speechModels.filterNot { it.contains("realtime", true) }
            if (current in offline) return current
            return offline.firstOrNull { it.contains("small", true) }
                ?: offline.firstOrNull { it.contains("mini", true) }
                ?: offline.firstOrNull()
        }
        fun message(selected: String?): String {
            val speech = if (speechModels.isEmpty()) "No Voxtral speech model is exposed to this key."
                else "Speech: " + speechModels.take(5).joinToString(", ")
            val budget = vibe?.let { " Vibe usage: ${formatPercent(it.usedPercent)}%, resets ${it.resetAt.take(10)}." }
                ?: " Vibe budget detail is not exposed to this key."
            val choice = selected?.let { " Using $it." } ?: ""
            return "Mistral key works. Key type cannot be verified from this endpoint.$budget $speech$choice"
        }
    }

    /** Models exposed to this key, plus budgets when it has the billing permission. */
    fun inspectAccount(): Account {
        val c = open("/models", 15_000)
        val ids = try {
            val data = read(c).optJSONArray("data") ?: JSONArray()
            (0 until data.length()).mapNotNull { data.optJSONObject(it)?.optString("id")?.takeIf(String::isNotEmpty) }
        } finally { c.disconnect() }
        var vibe: Budget? = null
        var api: Budget? = null
        val b = open("/billing/budget", 15_000)
        try {
            val json = read(b)
            vibe = parseBudget(json.optJSONObject("vibe_budget"))
            api = parseBudget(json.optJSONObject("api_budget"))
        } catch (e: ApiError) {
            // Most inference keys cannot read Organization billing. The key itself still works.
            if (e.code !in listOf(401, 403, 404)) throw e
        } finally { b.disconnect() }
        return Account(ids, vibe, api)
    }

    companion object {
        private fun parseBudget(o: JSONObject?): Budget? = o?.let {
            Budget(it.optDouble("initial_budget"), it.optDouble("usage_percentage"), it.optString("reset_at"))
        }
        private fun formatPercent(x: Double) = if (x == x.toInt().toDouble()) x.toInt().toString() else "%.1f".format(x)

        /** Terms from the dictionary text: comma or line separated, # comments skipped, at most 100. */
        fun vocabularyTerms(text: String): List<String> = text.lines()
            .filterNot { it.trimStart().startsWith("#") }
            .flatMap { it.split(",") }.map { it.trim() }.filter { it.isNotEmpty() }.distinct().take(100)

        /** A complete 16 kHz mono 16-bit WAV file around raw PCM. */
        fun wav(pcm: ByteArray, rate: Int = 16000): ByteArray {
            val out = ByteArrayOutputStream(pcm.size + 44)
            fun le32(v: Int) = out.write(byteArrayOf(v.toByte(), (v shr 8).toByte(), (v shr 16).toByte(), (v shr 24).toByte()))
            fun le16(v: Int) = out.write(byteArrayOf(v.toByte(), (v shr 8).toByte()))
            out.write("RIFF".toByteArray()); le32(36 + pcm.size); out.write("WAVEfmt ".toByteArray())
            le32(16); le16(1); le16(1); le32(rate); le32(rate * 2); le16(2); le16(16)
            out.write("data".toByteArray()); le32(pcm.size); out.write(pcm)
            return out.toByteArray()
        }
    }
}
