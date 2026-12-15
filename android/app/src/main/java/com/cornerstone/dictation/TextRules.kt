package com.cornerstone.dictation

import java.util.Calendar

/** Text shaping and stats. Pure Kotlin, no Android, so it runs in plain unit tests. */
object TextRules {
    private val FILLERS = Regex("(?i)(?<![\\w'])(um+|uh+|erm+|uhm+|hmm+)(?![\\w'])[,.]?\\s*")
    private val PARAGRAPH = Regex("(?i),?\\s*\\bnew paragraph\\b[,.]?\\s*")
    private val LINE = Regex("(?i),?\\s*\\bnew line\\b[,.]?\\s*")

    /** "what => replacement" lines; blank lines and # comments are skipped. Order is kept. */
    fun parsePairs(text: String): List<Pair<String, String>> = text.lines().mapNotNull { line ->
        if (line.isBlank() || line.trimStart().startsWith("#")) return@mapNotNull null
        val i = line.indexOf("=>")
        if (i < 0) return@mapNotNull null
        val a = line.substring(0, i).trim()
        val b = line.substring(i + 2).trim().replace("\\n", "\n")
        if (a.length < 2) null else a to b
    }

    private fun replaceWholePhrases(text: String, pairs: List<Pair<String, String>>): String {
        if (pairs.isEmpty()) return text
        val map = pairs.associate { it.first.lowercase() to it.second }
        val alt = map.keys.sortedByDescending { it.length }.joinToString("|") { Regex.escape(it) }
        return Regex("(?i)(?<!\\w)($alt)(?!\\w)").replace(text) { map[it.value.lowercase()] ?: it.value }
    }

    /** Cleanup of the raw transcript before it goes to the polish model. */
    fun clean(raw: String, fillers: Boolean, replacements: String): String {
        var t = raw.trim()
        if (fillers) t = FILLERS.replace(t, "")
        t = replaceWholePhrases(t, parsePairs(replacements))
        return t.replace(Regex("[ \\t]{2,}"), " ").trim()
    }

    /** Last shaping before typing: spoken breaks, then snippets. */
    fun shape(text: String, spokenBreaks: Boolean, snippets: String): String {
        var t = text.trim()
        if (spokenBreaks) {
            t = PARAGRAPH.replace(t, "\n\n")
            t = LINE.replace(t, "\n")
            t = t.lines().joinToString("\n") { l -> l.trim().replaceFirstChar { it.uppercase() } }.trim()
        }
        val pairs = parsePairs(snippets)
        val bare = t.lowercase().trim().trimEnd('.', '!', '?', ',', ' ')
        pairs.firstOrNull { it.first.lowercase() == bare }?.let { return it.second }
        return replaceWholePhrases(t, pairs)
    }

    /**
     * Terms for the speech model to spell right: the dictionary, what corrections turn into,
     * and names already written next to the cursor. At most [max], dictionary first.
     */
    fun biasTerms(vocabulary: String, replacements: String, nearby: String, max: Int = 100): List<String> {
        val out = LinkedHashSet<String>()
        out.addAll(Mistral.vocabularyTerms(vocabulary))
        for ((_, to) in parsePairs(replacements)) if (to.length in 2..40 && !to.contains('\n')) out.add(to)
        out.addAll(names(nearby).take(25))
        return out.take(max)
    }

    /** Words in [text] that look like names or terms: capitalised away from a sentence start, or with inner capitals or digits. */
    fun names(text: String): List<String> {
        val out = LinkedHashSet<String>()
        var sentenceStart = true
        for (m in Regex("[\\p{L}\\p{N}][\\p{L}\\p{N}'’-]*|[.!?\\n]").findAll(text)) {
            val w = m.value
            if (w.length == 1 && w[0] in ".!?\n") { sentenceStart = true; continue }
            val inner = w.drop(1).any { it.isUpperCase() || it.isDigit() } && w.any { it.isLetter() }
            val capital = w[0].isUpperCase() && !sentenceStart
            if (w.length in 3..40 && (inner || capital) && w != "I'm" && w != "I'll" && w != "I've" && w != "I'd") out.add(w)
            sentenceStart = false
        }
        return out.toList()
    }

    fun words(text: String): Int = text.split(Regex("\\s+")).count { it.isNotBlank() }

    /** Style for the app being typed into: first rule whose pattern matches the package name wins. */
    fun styleFor(pkg: String, rules: List<Pair<String, String>>, styles: Set<String>, default: String): String {
        if (pkg.isNotEmpty()) for ((pattern, style) in rules) {
            if (style !in styles) continue
            val hit = try { Regex(pattern, RegexOption.IGNORE_CASE).containsMatchIn(pkg) } catch (e: Exception) { false }
            if (hit) return style
        }
        return if (default in styles) default else styles.firstOrNull() ?: "natural"
    }

    /**
     * The polish model must return the same dictation, not an answer or an essay:
     * about the same length (shorter is fine, corrections drop words), and mostly words that were said.
     * [known] is text whose words may appear without having been heard, such as the dictionary.
     */
    fun polishIsSane(raw: String, polished: String, known: String = ""): Boolean {
        val r = words(raw); val p = words(polished)
        if (p == 0) return false
        if (r <= 3) return p <= 12
        if (p < r * 0.3 || p > r * 1.6 + 6) return false
        fun content(t: String) = Regex("\\p{L}{4,}").findAll(t.lowercase()).map { it.value }.toList()
        val said = (content(raw) + content(known)).toSet()
        val out = content(polished)
        if (out.size < 5) return true
        // A word counts as said when it shares its first four letters with one that was: "wanna" and "wanted", "ship" and "shipping".
        val stems = said.map { it.take(4) }.toSet()
        val fresh = out.count { it !in said && it.take(4) !in stems }
        return fresh <= out.size * 0.35
    }

    data class Take(
        val ts: Long, val text: String, val raw: String, val words: Int, val audioS: Double,
        val sttMs: Long, val polishMs: Long, val app: String, val style: String,
    )

    data class Stats(
        val totalWords: Int, val dictations: Int, val todayWords: Int, val weekWords: Int, val streakDays: Int,
        val wpm: Int, val minutesSaved: Int, val days: List<Int>, val apps: List<Pair<String, Int>>,
    )

    private fun dayKey(ms: Long): Long {
        val c = Calendar.getInstance(); c.timeInMillis = ms
        return c.get(Calendar.YEAR) * 1000L + c.get(Calendar.DAY_OF_YEAR)
    }

    /** [days] is words per day for the last 30 days, oldest first. Time saved is against typing at 40 wpm. */
    fun stats(takes: List<Take>, nowMs: Long): Stats {
        val perDay = HashMap<Long, Int>()
        val perApp = HashMap<String, Int>()
        var words = 0; var audio = 0.0
        for (t in takes) {
            perDay.merge(dayKey(t.ts), t.words, Int::plus)
            perApp.merge(t.app.ifEmpty { "unknown" }, t.words, Int::plus)
            words += t.words; audio += t.audioS
        }
        val keys = (0 until 400).map { i ->
            val c = Calendar.getInstance(); c.timeInMillis = nowMs; c.add(Calendar.DAY_OF_YEAR, -i); dayKey(c.timeInMillis)
        }
        var streak = 0
        var i = if (perDay.containsKey(keys[0])) 0 else 1
        while (i < keys.size && perDay.containsKey(keys[i])) { streak++; i++ }
        return Stats(
            totalWords = words, dictations = takes.size, todayWords = perDay[keys[0]] ?: 0,
            weekWords = keys.take(7).sumOf { perDay[it] ?: 0 }, streakDays = streak,
            wpm = if (audio >= 1) Math.round(words / (audio / 60)).toInt() else 0,
            minutesSaved = maxOf(0, Math.round(words / 40.0 - audio / 60).toInt()),
            days = keys.take(30).reversed().map { perDay[it] ?: 0 },
            apps = perApp.entries.sortedByDescending { it.value }.take(6).map { it.key to it.value },
        )
    }
}
