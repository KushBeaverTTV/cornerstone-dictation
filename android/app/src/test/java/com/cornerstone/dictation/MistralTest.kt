package com.cornerstone.dictation

import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress

/** The three API calls against a stand-in server on this machine. */
class MistralTest {
    private lateinit var server: HttpServer
    private lateinit var base: String
    private var upload = ByteArray(0)
    private var uploadType = ""
    private var chat = JSONObject()
    private var chatReply = "{\"text\": \"<transcript>Hello from the phone.</transcript>\"}"

    @Before fun start() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        fun reply(x: com.sun.net.httpserver.HttpExchange, code: Int, body: String) {
            val b = body.toByteArray(); x.sendResponseHeaders(code, b.size.toLong()); x.responseBody.use { it.write(b) }
        }
        server.createContext("/v1") { x ->
            val body = x.requestBody.readBytes()
            if (x.requestHeaders.getFirst("Authorization") != "Bearer good-key") return@createContext reply(x, 401, "{\"message\":\"Unauthorized\"}")
            when (x.requestURI.path) {
                "/v1/models" -> reply(x, 200, "{\"data\":[{\"id\":\"voxtral-mini-transcribe-3\"},{\"id\":\"voxtral-small-transcribe-3\"},{\"id\":\"voxtral-mini-transcribe-realtime-3\"},{\"id\":\"mistral-small-latest\"}]}")
                "/v1/billing/budget" -> reply(x, 200, "{\"vibe_budget\":{\"initial_budget\":15,\"usage_percentage\":42.5,\"reset_at\":\"2027-01-01T00:00:00Z\"},\"api_budget\":{\"initial_budget\":7,\"usage_percentage\":1,\"reset_at\":\"2027-01-01T00:00:00Z\"}}")
                "/v1/audio/transcriptions" -> { upload = body; uploadType = x.requestHeaders.getFirst("Content-Type"); reply(x, 200, "{\"text\":\" hello from the phone \"}") }
                "/v1/chat/completions" -> { chat = JSONObject(String(body)); reply(x, 200, JSONObject().put("choices", org.json.JSONArray().put(JSONObject().put("message", JSONObject().put("content", chatReply)))).toString()) }
                else -> reply(x, 404, "{}")
            }
        }
        server.start()
        base = "http://127.0.0.1:${server.address.port}/v1"
    }

    @After fun stop() = server.stop(0)

    @Test fun transcribeUploadsTheWavAsMultipart() {
        val wav = Mistral.wav(ByteArray(3200) { (it % 7).toByte() })
        assertEquals("hello from the phone", Mistral("good-key", base).transcribe(wav, "voxtral-mini-transcribe-3", "en", listOf("Voxtral", "Alder Creek")))
        assertTrue(uploadType.startsWith("multipart/form-data; boundary="))
        val sent = String(upload, Charsets.ISO_8859_1)
        assertTrue(sent.contains("name=\"model\"\r\n\r\nvoxtral-mini-transcribe-3\r\n"))
        assertTrue(sent.contains("name=\"language\"\r\n\r\nen\r\n"))
        assertTrue(sent.contains("name=\"context_bias\"\r\n\r\nVoxtral\r\n"))
        assertTrue(sent.contains("name=\"context_bias\"\r\n\r\nAlder Creek\r\n"))
        assertTrue(sent.contains(String(wav, Charsets.ISO_8859_1)))
    }

    @Test fun polishSendsStyleVocabularyContextAndTranscriptAndReadsTheJsonReply() {
        val out = Mistral("good-key", base).polish("hello from the phone", "mistral-small-latest", "SYSTEM", "chat", "Short and punchy.", "Cornerstone, Voxtral", "Yo Tyrese.")
        assertEquals("Hello from the phone.", out)
        val messages = chat.getJSONArray("messages")
        assertTrue(messages.getJSONObject(0).getString("content").startsWith("SYSTEM\n\n## Vocabulary list\nCornerstone, Voxtral\n\n## Output\n"))
        assertEquals("Style: chat. Short and punchy.\n\n<already_written>\nYo Tyrese.\n</already_written>\n\n<transcript>\nhello from the phone\n</transcript>",
            messages.getJSONObject(1).getString("content"))
        assertEquals("json_object", chat.getJSONObject("response_format").getString("type"))
        assertEquals(0, chat.getInt("temperature"))
    }

    @Test fun polishWithoutContextSendsNoContextBlockAndRefusesAReplyThatIsNotTheObject() {
        chatReply = "{\"text\": null}"
        assertEquals("", Mistral("good-key", base).polish("hello", "m", "SYSTEM", "chat", "Short.", ""))
        chatReply = "Sure! Here is the cleaned text: Hello."
        assertEquals("", Mistral("good-key", base).polish("hello", "m", "SYSTEM", "chat", "Short.", ""))
        assertEquals("Style: chat. Short.\n\n<transcript>\nhello\n</transcript>", chat.getJSONArray("messages").getJSONObject(1).getString("content"))
    }

    @Test fun accountInspectionFindsModelsBudgetAndBestSpeechModel() {
        val a = Mistral("good-key", base).inspectAccount()
        assertEquals(listOf("voxtral-mini-transcribe-3", "voxtral-small-transcribe-3", "voxtral-mini-transcribe-realtime-3"), a.speechModels)
        assertEquals("voxtral-small-transcribe-3", a.bestOfflineSpeech("missing"))
        assertEquals("voxtral-mini-transcribe-3", a.bestOfflineSpeech("voxtral-mini-transcribe-3"))
        assertEquals(42.5, a.vibe?.usedPercent ?: -1.0, 0.001)
        assertTrue(a.message("voxtral-small-transcribe-3").contains("Vibe usage: 42.5%"))
        try { Mistral("bad-key", base).inspectAccount(); fail("a bad key must be refused") }
        catch (e: Mistral.ApiError) { assertEquals(401, e.code); assertEquals("Mistral rejected the key.", e.message) }
    }
}
