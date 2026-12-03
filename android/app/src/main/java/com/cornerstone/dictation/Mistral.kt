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
    fun transcribe(wav: ByteArray, model: String, language: String): String {
        val boundary = "----cornerstone" + System.nanoTime()
        val out = ByteArrayOutputStream()
        fun field(name: String, value: String) =
            out.write("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n".toByteArray())
        field("model", model)
        if (language.isNotBlank()) field("language", language.trim())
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

    /** Cleanup of a transcript in the given style. Returns the model's text, unchecked. */
    fun polish(raw: String, model: String, system: String, styleName: String, styleText: String, vocabulary: String): String {
        var sys = system
        if (vocabulary.isNotBlank()) sys += "\n\n## Vocabulary list\n" + vocabularyTerms(vocabulary).joinToString(", ")
        val payload = JSONObject()
            .put("model", model).put("temperature", 0)
            .put("messages", JSONArray()
                .put(JSONObject().put("role", "system").put("content", sys))
                .put(JSONObject().put("role", "user").put("content", "Style: $styleName. $styleText\n\n<transcript>\n$raw\n</transcript>")))
        val c = open("/chat/completions", 45_000)
        try {
            c.requestMethod = "POST"; c.doOutput = true
            c.setRequestProperty("Content-Type", "application/json")
            c.outputStream.use { it.write(payload.toString().toByteArray()) }
            val text = read(c).optJSONArray("choices")?.optJSONObject(0)?.optJSONObject("message")?.optString("content") ?: ""
            return text.replace(Regex("</?transcript>"), "").trim()
        } finally { c.disconnect() }
    }

    /** Checks the key. Returns a sentence for the user; throws [ApiError] or IOException on failure. */
    fun test(): String {
        val c = open("/models", 15_000)
        try {
            val data = read(c).optJSONArray("data") ?: JSONArray()
            val ids = (0 until data.length()).map { data.optJSONObject(it)?.optString("id") ?: "" }
            return if (ids.any { it.contains("voxtral") }) "Key works. Voxtral speech models are available."
            else "Key works, but this plan lists no Voxtral speech model."
        } finally { c.disconnect() }
    }

    companion object {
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
