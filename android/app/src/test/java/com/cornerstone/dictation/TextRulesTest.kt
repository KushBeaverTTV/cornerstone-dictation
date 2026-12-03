package com.cornerstone.dictation

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar

class TextRulesTest {
    @Test fun cleanRemovesFillersAndAppliesCorrections() {
        assertEquals("so pull the Omarchy branch", TextRules.clean(" Um, so uh pull the oh marchy branch ", true, "# note\noh marchy => Omarchy"))
        assertEquals("um so", TextRules.clean("um so", false, ""))
        assertEquals("the umbrella", TextRules.clean("the umbrella", true, ""))
    }

    @Test fun shapeHandlesSpokenBreaksAndSnippets() {
        assertEquals("First part.\n\nSecond part", TextRules.shape("First part. New paragraph second part", true, ""))
        assertEquals("One\nTwo", TextRules.shape("one new line two", true, ""))
        assertEquals("one new line two", TextRules.shape("one new line two", false, ""))
        val snippets = "my email => someone@example.com\nmy sign off => Thanks,\\nWilliam"
        assertEquals("Send it to someone@example.com today", TextRules.shape("Send it to my email today", false, snippets))
        assertEquals("Thanks,\nWilliam", TextRules.shape("My sign off.", true, snippets))
    }

    @Test fun styleFollowsTheApp() {
        val rules = listOf("discord|whatsapp" to "chat", "mail" to "email", "(" to "chat", "termux" to "gone")
        val styles = setOf("natural", "chat", "email")
        assertEquals("chat", TextRules.styleFor("com.discord", rules, styles, "natural"))
        assertEquals("email", TextRules.styleFor("com.google.android.gm.Mail", rules, styles, "natural"))
        assertEquals("natural", TextRules.styleFor("com.termux", rules, styles, "natural"))
        assertEquals("natural", TextRules.styleFor("", rules, styles, "natural"))
        assertEquals("natural", TextRules.styleFor("x", rules, styles, "deleted"))
    }

    @Test fun polishSanityRejectsAnswersAndEmptyOutput() {
        val raw = "what time does the store close on sunday because i need to grab some stuff"
        assertTrue(TextRules.polishIsSane(raw, "What time does the store close on Sunday? Because I need to grab some stuff."))
        assertFalse(TextRules.polishIsSane(raw, ""))
        assertFalse(TextRules.polishIsSane(raw, "Closed."))
        assertFalse(TextRules.polishIsSane(raw, (1..60).joinToString(" ") { "word" }))
        assertTrue(TextRules.polishIsSane("ok cool", "OK, cool."))
    }

    @Test fun statsCountWordsStreakAndTimeSaved() {
        val now = Calendar.getInstance().apply { set(2026, Calendar.DECEMBER, 2, 12, 0, 0) }.timeInMillis
        val day = 86_400_000L
        fun take(ts: Long, words: Int, audio: Double, app: String) = TextRules.Take(ts, "t", "t", words, audio, 0, 0, app, "natural")
        val s = TextRules.stats(listOf(take(now, 150, 60.0, "com.discord"), take(now - day, 50, 30.0, "com.termux"), take(now - 3 * day, 100, 30.0, "com.discord")), now)
        assertEquals(300, s.totalWords); assertEquals(3, s.dictations); assertEquals(150, s.todayWords); assertEquals(300, s.weekWords)
        assertEquals(2, s.streakDays)
        assertEquals(150, s.wpm)
        assertEquals(6, s.minutesSaved)  // 300 words / 40 wpm = 7.5 min, minus 2 min spoken, rounded
        assertEquals(30, s.days.size); assertEquals(150, s.days.last()); assertEquals(50, s.days[28]); assertEquals(0, s.days[27])
        assertEquals("com.discord" to 250, s.apps.first())
    }

    @Test fun wavHeaderDescribesThePcm() {
        val wav = Mistral.wav(ByteArray(32000))
        assertEquals(32044, wav.size)
        assertEquals("RIFF", String(wav, 0, 4)); assertEquals("WAVE", String(wav, 8, 4))
        assertArrayEquals(byteArrayOf(0x80.toByte(), 0x3e, 0, 0), wav.copyOfRange(24, 28))  // 16000 Hz
        assertArrayEquals(byteArrayOf(0, 0x7d, 0, 0), wav.copyOfRange(40, 44))               // 32000 data bytes
    }

    @Test fun vocabularyTermsSkipCommentsAndDuplicates() {
        assertEquals(listOf("Cornerstone", "Mistral", "Voxtral"), Mistral.vocabularyTerms("# names\nCornerstone, Mistral\nVoxtral, Mistral,"))
    }

    @Test fun biasTermsAreDictionaryThenCorrectionsThenNamesNearTheCursor() {
        val terms = TextRules.biasTerms("# mine\nCornerstone, Voxtral", "vox troll => Voxtral\ncorner stone => Cornerstone HQ",
            "Hey Tyrese, did you push to GitHub? The iPhone build is done. Then we ship v2beta.")
        assertEquals(listOf("Cornerstone", "Voxtral", "Cornerstone HQ", "Tyrese", "GitHub", "iPhone", "v2beta"), terms)
        assertEquals(2, TextRules.biasTerms("a1, b2, c3", "", "", max = 2).size)
        assertEquals(emptyList<String>(), TextRules.names("The dog ran. Then it sat. I'm fine."))
    }

    @Test fun polishSanityAllowsCorrectionsAndListsButNotNewContent() {
        val raw = "let's meet at four actually three at the coffee place on main street and bring the laptop"
        assertTrue(TextRules.polishIsSane(raw, "Let's meet at 3 at the coffee place on Main Street and bring the laptop."))
        assertTrue(TextRules.polishIsSane("groceries one apples two bananas three oranges and that's it", "Groceries:\n1. Apples\n2. Bananas\n3. Oranges\nAnd that's it."))
        // Same length, different content: the model answered instead of transcribing.
        assertFalse(TextRules.polishIsSane("what is the capital of france and how many people live there right now",
            "The capital of France is Paris, with roughly two million residents inside the city limits."))
        // A dictionary spelling is not new content.
        assertTrue(TextRules.polishIsSane("send the vox troll build over to corner stone today please", "Send the Voxtral build over to Cornerstone today, please.", "Voxtral, Cornerstone"))
    }

    @Test fun retryingTriesAgainOnlyForFailuresThatMayPass() {
        var calls = 0
        assertEquals("ok", Pipeline.retrying(listOf(1, 1)) { if (++calls < 3) throw java.io.IOException("down") else "ok" })
        assertEquals(3, calls)
        calls = 0
        try { Pipeline.retrying(listOf(1, 1)) { calls++; throw Mistral.ApiError(401, "Mistral rejected the key.") }; org.junit.Assert.fail() }
        catch (e: Mistral.ApiError) { assertEquals(1, calls) }
        calls = 0
        try { Pipeline.retrying(listOf(1, 1)) { calls++; throw Mistral.ApiError(503, "busy") }; org.junit.Assert.fail() }
        catch (e: Mistral.ApiError) { assertEquals(3, calls) }
    }
}
