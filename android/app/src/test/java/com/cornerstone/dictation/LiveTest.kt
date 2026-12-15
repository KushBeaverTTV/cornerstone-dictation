package com.cornerstone.dictation

import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.ByteString.Companion.decodeBase64
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Collections

/** The realtime session against a stand-in WebSocket server on this machine. */
class LiveTest {
    private val server = MockWebServer()
    private val got = Collections.synchronizedList(ArrayList<JSONObject>())
    private var audioBytes = 0
    private lateinit var base: String

    /** Speaks the server side of the protocol: created, a delta per 100 ms of audio, then done. */
    private fun session(answer: Boolean = true) = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) { webSocket.send("{\"type\":\"session.created\",\"session\":{}}") }
        override fun onMessage(webSocket: WebSocket, text: String) {
            val e = JSONObject(text); got.add(e)
            when (e.getString("type")) {
                "input_audio.append" -> { audioBytes += e.getString("audio").decodeBase64()!!.size; webSocket.send("{\"type\":\"transcription.text.delta\",\"text\":\" word\"}") }
                "input_audio.end" -> if (answer) webSocket.send("{\"type\":\"transcription.done\",\"text\":\" hello from live \"}")
            }
        }
    }

    @Before fun start() { server.start(); base = "ws://${server.hostName}:${server.port}/v1" }
    @After fun stop() { try { server.shutdown() } catch (e: Exception) { } }

    @Test fun streamsAudioInChunksWithSettingsAndReturnsTheTranscript() {
        server.enqueue(MockResponse().withWebSocketUpgrade(session()))
        val partials = Collections.synchronizedList(ArrayList<String>())
        val live = Live("good-key", "voxtral-mini-transcribe-realtime-3", "en", listOf("Voxtral", "Alder Creek"), base) { partials.add(it) }
        // Audio recorded before the connection is up must not be lost.
        live.send(ByteArray(5000) { 1 }, 5000)
        live.start()
        Thread.sleep(300)
        live.send(ByteArray(3000) { 2 }, 3000)
        assertEquals("hello from live", live.finish(3000))

        val request = server.takeRequest()
        assertEquals("/v1/audio/transcriptions/realtime?model=voxtral-mini-transcribe-realtime-3", request.path)
        assertEquals("Bearer good-key", request.getHeader("Authorization"))
        val update = got.first()
        assertEquals("session.update", update.getString("type"))
        val s = update.getJSONObject("session")
        assertEquals(16000, s.getJSONObject("audio_format").getInt("sample_rate"))
        assertEquals("pcm_s16le", s.getJSONObject("audio_format").getString("encoding"))
        assertEquals("en", s.getString("language"))
        assertEquals("Alder Creek", s.getJSONArray("context_bias").getString(1))
        assertEquals(8000, audioBytes)
        assertEquals("input_audio.end", got.last().getString("type"))
        assertTrue(partials.isNotEmpty() && partials.last().startsWith(" word"))
    }

    @Test fun aRefusedConnectionOrASilentServerGivesNullSoTheRecordingIsSent() {
        server.enqueue(MockResponse().setResponseCode(401))
        val refused = Live("bad-key", "m", "", emptyList(), base)
        refused.start(); refused.send(ByteArray(4000), 4000)
        Thread.sleep(300)
        assertNull(refused.finish(1000))
        assertTrue(refused.failed)

        server.enqueue(MockResponse().withWebSocketUpgrade(session(answer = false)))
        val slow = Live("good-key", "m", "", emptyList(), base)
        slow.start(); Thread.sleep(300); slow.send(ByteArray(4000), 4000)
        assertNull(slow.finish(400))
    }

    @Test fun aKeyThatCannotGoInAHeaderFailsTheSessionWithoutThrowing() {
        val live = Live("bad\u200Bkey", "m", "", emptyList(), base)
        live.start()
        assertTrue(live.failed)
        assertNull(live.finish(100))
    }
}
