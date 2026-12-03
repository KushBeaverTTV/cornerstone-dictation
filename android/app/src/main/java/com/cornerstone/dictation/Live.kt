package com.cornerstone.dictation

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.toByteString
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * One realtime transcription session: audio goes up while the user talks and words come back.
 * Any failure only marks the session failed; the caller still has the audio and sends it as a file.
 */
class Live(
    private val key: String, private val model: String, private val language: String, private val bias: List<String>,
    private val base: String = "wss://api.mistral.ai/v1", private val onPartial: (String) -> Unit = {},
) {
    private val lock = Any()
    private var socket: WebSocket? = null
    private var ready = false
    private val waiting = ByteArrayOutputStream()   // audio recorded before the session was ready, or less than one chunk
    private val heard = StringBuilder()
    private val done = CountDownLatch(1)
    @Volatile private var final: String? = null
    @Volatile var failed = false; private set

    fun start() {
        // A key or model with characters a header or URL cannot carry fails the session, not the app.
        val request = try {
            Request.Builder().url("$base/audio/transcriptions/realtime?model=$model").header("Authorization", "Bearer $key").build()
        } catch (e: Exception) { fail(); return }
        socket = CLIENT.newWebSocket(request, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                val e = try { JSONObject(text) } catch (ex: Exception) { return }
                when (e.optString("type")) {
                    "session.created" -> {
                        val session = JSONObject().put("audio_format", JSONObject().put("encoding", "pcm_s16le").put("sample_rate", Recorder.RATE))
                            .put("target_streaming_delay_ms", 480)
                        if (language.isNotBlank()) session.put("language", language.trim())
                        if (bias.isNotEmpty()) session.put("context_bias", JSONArray(bias))
                        webSocket.send(JSONObject().put("type", "session.update").put("session", session).toString())
                        synchronized(lock) { ready = true; flush(webSocket, all = false) }
                    }
                    "transcription.text.delta" -> {
                        val soFar = synchronized(lock) { heard.append(e.optString("text")); heard.toString() }
                        onPartial(soFar)
                    }
                    "transcription.done" -> {
                        final = e.optString("text").ifBlank { synchronized(lock) { heard.toString() } }
                        done.countDown()
                    }
                    "error" -> fail()
                }
            }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = fail()
            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { if (final == null) fail() }
        })
    }

    private fun fail() { failed = true; done.countDown() }

    /** Sends what is waiting in chunks of about 100 ms; [all] also sends a last short chunk. Call with [lock] held. */
    private fun flush(ws: WebSocket, all: Boolean) {
        val bytes = waiting.toByteArray()
        var at = 0
        while (bytes.size - at >= CHUNK || (all && at < bytes.size)) {
            val n = minOf(CHUNK, bytes.size - at)
            ws.send(JSONObject().put("type", "input_audio.append").put("audio", bytes.toByteString(at, n).base64()).toString())
            at += n
        }
        waiting.reset(); waiting.write(bytes, at, bytes.size - at)
    }

    /** The next [n] bytes of 16 kHz mono PCM from the microphone. */
    fun send(pcm: ByteArray, n: Int) {
        if (failed) return
        synchronized(lock) { waiting.write(pcm, 0, n); if (ready) socket?.let { flush(it, all = false) } }
    }

    /** The audio is over: waits up to [timeoutMs] for the transcript. null when the session failed or was too slow. */
    fun finish(timeoutMs: Long): String? {
        val ws = socket
        if (failed || ws == null) { close(); return null }
        synchronized(lock) {
            if (!ready) { close(); return null }
            flush(ws, all = true)
            ws.send("{\"type\":\"input_audio.end\"}")
        }
        val ok = done.await(timeoutMs, TimeUnit.MILLISECONDS)
        val text = if (ok && !failed) final else null
        close()
        return text?.trim()?.takeIf { it.isNotEmpty() }
    }

    fun close() { failed = true; try { socket?.cancel() } catch (e: Exception) { } }

    companion object {
        private const val CHUNK = Recorder.RATE * 2 / 10
        private val CLIENT by lazy { OkHttpClient.Builder().connectTimeout(8, TimeUnit.SECONDS).readTimeout(0, TimeUnit.SECONDS).build() }
    }
}
