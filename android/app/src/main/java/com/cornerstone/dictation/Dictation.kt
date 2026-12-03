package com.cornerstone.dictation

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.ByteArrayOutputStream
import kotlin.math.abs

/** Records 16 kHz mono PCM from the microphone into memory until stopped or [MAX_SECONDS] is reached. */
class Recorder(private val onLevel: (Float) -> Unit, private val onLimit: () -> Unit = {}, private val onChunk: (ByteArray, Int) -> Unit = { _, _ -> }) {
    @Volatile private var running = false
    private var thread: Thread? = null
    private val pcm = ByteArrayOutputStream()

    /** false when the microphone could not be opened (no permission, or in use by a call). */
    @SuppressLint("MissingPermission")
    fun start(): Boolean {
        val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (min <= 0) return false
        val rec = try {
            AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, min * 4)
        } catch (e: Exception) { return false }
        if (rec.state != AudioRecord.STATE_INITIALIZED) { rec.release(); return false }
        try { rec.startRecording() } catch (e: Exception) { rec.release(); return false }
        if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) { rec.release(); return false }
        pcm.reset()
        running = true
        thread = Thread {
            val buf = ByteArray(min)
            try {
                while (running && pcm.size() < RATE * 2 * MAX_SECONDS) {
                    val n = rec.read(buf, 0, buf.size)
                    if (n <= 0) break
                    synchronized(pcm) { pcm.write(buf, 0, n) }
                    onChunk(buf, n)
                    var peak = 0
                    var i = 0
                    while (i + 1 < n) { peak = maxOf(peak, abs((buf[i + 1].toInt() shl 8) or (buf[i].toInt() and 0xff))); i += 2 }
                    onLevel(peak / 32768f)
                }
                if (running && pcm.size() >= RATE * 2 * MAX_SECONDS) onLimit()
            } finally {
                try { rec.stop() } catch (e: Exception) { }
                rec.release()
                running = false
            }
        }.also { it.start() }
        return true
    }

    /** Stops and returns the PCM recorded so far. */
    fun stop(): ByteArray {
        running = false
        thread?.join(1500)
        thread = null
        return synchronized(pcm) { pcm.toByteArray() }
    }

    companion object {
        const val RATE = 16000
        const val MAX_SECONDS = 600
    }
}

/** One take: PCM in, text to type out. Blocking. The caller saves it to history once it is sure the take was wanted. */
object Pipeline {
    class TooShort : Exception("Nothing recorded. Hold the mic a little longer.")
    class Silent : Exception("Did not hear anything.")

    /** A dropped connection, a rate limit or a server error is worth another try; a refused key is not. */
    fun transient(e: Exception) = (e is Mistral.ApiError && (e.code == 429 || e.code >= 500)) || (e is java.io.IOException && e !is Mistral.ApiError)

    /** Runs [call], again after each of [waits] milliseconds while it fails in a way that may pass. */
    fun <T> retrying(waits: List<Long>, call: () -> T): T {
        for (w in waits) {
            try { return call() } catch (e: Exception) { if (!transient(e)) throw e }
            Thread.sleep(w)
        }
        return call()
    }

    /** [nearby] is the text around the cursor and [before] the part ahead of it; both empty when the user has not allowed reading it. [live] is the transcript of a realtime session that finished. */
    fun run(store: Store, pcm: ByteArray, app: String, base: String? = null, nearby: String = "", before: String = "",
            waits: List<Long> = listOf(700, 2000), live: String? = null): TextRules.Take {
        val seconds = pcm.size / 2.0 / Recorder.RATE
        if (seconds < 0.4) throw TooShort()
        val api = if (base == null) Mistral(store.apiKey) else Mistral(store.apiKey, base)
        val t0 = System.currentTimeMillis()
        // The realtime session already has the words; without them the recording goes up as a file.
        val heard = live ?: run {
            val wav = Mistral.wav(pcm)
            val bias = TextRules.biasTerms(store.vocabulary, store.replacements, nearby)
            retrying(waits) { api.transcribe(wav, store.sttModel, store.language, bias) }
        }
        val t1 = System.currentTimeMillis()
        val raw = TextRules.clean(heard, store.fillers, store.replacements)
        if (raw.isBlank()) throw Silent()
        val styles = store.styles
        val style = TextRules.styleFor(app, store.appRules, styles.map { it.first }.toSet(), store.defaultStyle)
        var text = raw
        if (store.polish) {
            // A failed or implausible cleanup must not cost the take: type what was heard.
            try {
                val out = api.polish(raw, store.polishModel, store.polishSystem, style, styles.firstOrNull { it.first == style }?.second ?: "", store.vocabulary, before)
                if (TextRules.polishIsSane(raw, out, store.vocabulary + " " + store.replacements)) text = out
            } catch (e: Exception) { }
        }
        val t2 = System.currentTimeMillis()
        text = TextRules.shape(text, store.spokenBreaks, store.snippets)
        val take = TextRules.Take(System.currentTimeMillis(), text, raw, TextRules.words(text), Math.round(seconds * 10) / 10.0, t1 - t0, t2 - t1, app, style)
        return take
    }
}
