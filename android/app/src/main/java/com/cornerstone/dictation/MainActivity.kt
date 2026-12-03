package com.cornerstone.dictation

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.provider.Settings
import android.text.format.DateUtils
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException

// The phone's own colors (see Theme.kt), read through these names everywhere below.
private var palette by mutableStateOf<Colors?>(null)
private fun pick(f: (Colors) -> Int, fallback: Long) = Color(palette?.let(f)?.toLong()?.and(0xFFFFFFFF) ?: fallback)
private val Ink get() = pick({ it.bg }, 0xFF121212)
private val Panel get() = pick({ it.surface }, 0xFF1E1E1E)
private val Line get() = pick({ it.outline }, 0xFF3A3A3A)
private val Paper get() = pick({ it.text }, 0xFFECECEC)
private val Muted get() = pick({ it.muted }, 0xFFA0A0A0)
private val Signal get() = pick({ it.accent }, 0xFF8AB4F8)
private val OnSignal get() = pick({ it.onAccent }, 0xFF0B2A5B)
private val Good get() = pick({ it.good }, 0xFF7DD99B)
private val Danger get() = pick({ it.danger }, 0xFFF2B8B5)

private val TABS = listOf("Home", "History", "Words", "Styles", "Settings")

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val store = Store(this)
        setContent { App(store) }
    }
}

private fun bubbleEnabled(c: Context): Boolean =
    (Settings.Secure.getString(c.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: "")
        .split(':').any { it.startsWith(c.packageName + "/") }

private fun micGranted(c: Context) = c.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

@Composable
private fun App(store: Store) {
    val context = LocalContext.current
    val dark = isSystemInDarkTheme()
    palette = remember(dark) { Theme.colors(context) }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    // Bumped whenever the screen comes back, so setup state and history are read again.
    var refresh by remember { mutableIntStateOf(0) }
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val o = LifecycleEventObserver { _, e -> if (e == Lifecycle.Event.ON_RESUME) refresh++ }
        owner.lifecycle.addObserver(o)
        onDispose { owner.lifecycle.removeObserver(o) }
    }
    Column(Modifier.fillMaxSize().background(Ink).systemBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                for (h in listOf(8, 16, 24, 14, 7)) Box(Modifier.width(4.dp).height(h.dp).background(Signal, RoundedCornerShape(2.dp)))
            }
            Spacer(Modifier.width(10.dp))
            Text("CORNERSTONE DICTATION", color = Paper, fontWeight = FontWeight.Bold, fontSize = 15.sp, letterSpacing = 1.sp)
        }
        Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (tab) {
                0 -> Home(store, refresh) { tab = it }
                1 -> History(store, refresh) { refresh++ }
                2 -> Words(store)
                3 -> Styles(store)
                else -> SettingsTab(store) { refresh++ }
            }
            Spacer(Modifier.height(8.dp))
        }
        Row(Modifier.fillMaxWidth().background(Panel).padding(vertical = 4.dp)) {
            TABS.forEachIndexed { i, name ->
                Column(Modifier.weight(1f).clickable { tab = i }.padding(vertical = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(name, color = if (tab == i) Signal else Muted, fontSize = 13.sp, fontWeight = if (tab == i) FontWeight.Bold else FontWeight.Normal)
                    Box(Modifier.padding(top = 4.dp).width(22.dp).height(2.dp).background(if (tab == i) Signal else Color.Transparent))
                }
            }
        }
    }
}

@Composable private fun Title(text: String, sub: String? = null) {
    Column { Text(text, color = Paper, fontSize = 22.sp, fontWeight = FontWeight.Bold); if (sub != null) Text(sub, color = Muted, fontSize = 13.sp) }
}

@Composable private fun Label(text: String) = Text(text.uppercase(), color = Muted, fontSize = 11.sp, letterSpacing = 1.2.sp, modifier = Modifier.padding(top = 6.dp))

@Composable private fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().background(Panel, RoundedCornerShape(12.dp)).border(1.dp, Line, RoundedCornerShape(12.dp)).padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp), content = content)

@Composable private fun Btn(text: String, primary: Boolean = false, danger: Boolean = false, modifier: Modifier = Modifier, onClick: () -> Unit) =
    Text(text, color = if (primary) OnSignal else if (danger) Danger else Paper, fontSize = 14.sp, fontWeight = if (primary) FontWeight.Bold else FontWeight.Normal,
        modifier = modifier.clip(RoundedCornerShape(8.dp)).background(if (primary) Signal else Color.Transparent)
            .border(1.dp, if (primary) Signal else Line, RoundedCornerShape(8.dp)).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 9.dp))

@Composable private fun Field(value: String, onChange: (String) -> Unit, modifier: Modifier = Modifier, hint: String = "", lines: Int = 1, mono: Boolean = false, secret: Boolean = false) {
    Box(modifier.background(Ink, RoundedCornerShape(8.dp)).border(1.dp, Line, RoundedCornerShape(8.dp)).padding(horizontal = 12.dp, vertical = 10.dp)) {
        if (value.isEmpty()) Text(hint, color = Muted, fontSize = 14.sp)
        BasicTextField(value, onChange, Modifier.fillMaxWidth().heightIn(min = (20 * lines).dp), singleLine = lines == 1,
            textStyle = TextStyle(color = Paper, fontSize = 14.sp, fontFamily = if (mono) FontFamily.Monospace else FontFamily.Default),
            cursorBrush = SolidColor(Signal), visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None)
    }
}

@Composable private fun Toggle(label: String, help: String?, on: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { onChange(!on) }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Text(label, color = Paper, fontSize = 14.sp); if (help != null) Text(help, color = Muted, fontSize = 12.sp) }
        Box(Modifier.width(44.dp).height(24.dp).background(if (on) Signal else Line, RoundedCornerShape(12.dp)).padding(3.dp), contentAlignment = if (on) Alignment.CenterEnd else Alignment.CenterStart) {
            Box(Modifier.width(18.dp).fillMaxHeight().background(if (on) OnSignal else Muted, RoundedCornerShape(9.dp)))
        }
    }
}

@Composable private fun Step(done: Boolean, text: String, action: String, onClick: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(if (done) "Done" else "To do", color = if (done) Good else Signal, fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(46.dp))
        Text(text, color = Paper, fontSize = 14.sp, modifier = Modifier.weight(1f))
        if (!done) Btn(action, primary = true, onClick = onClick)
    }
}

@Composable
private fun Home(store: Store, refresh: Int, go: (Int) -> Unit) {
    val c = LocalContext.current
    var granted by remember(refresh) { mutableStateOf(micGranted(c)) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it }
    val enabled = remember(refresh) { bubbleEnabled(c) }
    val hasKey = remember(refresh) { store.apiKey.isNotEmpty() }
    val takes = remember(refresh) { store.history() }
    val s = remember(takes) { TextRules.stats(takes, System.currentTimeMillis()) }
    var tryText by remember { mutableStateOf("") }

    Title("Home", if (s.dictations == 0) "Nothing dictated yet." else "${s.todayWords} words today.")
    if (!(hasKey && granted && enabled)) Card {
        Label("Set up")
        Step(hasKey, "Add your Mistral key", "Add") { go(4) }
        Step(granted, "Allow the microphone", "Allow") { ask.launch(Manifest.permission.RECORD_AUDIO) }
        Step(enabled, "Turn on the floating mic", "Open") { c.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)) }
        if (!enabled) {
            Text("In the list that opens, tap Cornerstone Dictation (under Installed or Downloaded apps) and switch it on. " +
                "If Android says the setting is restricted, press the button below, tap the three dots at the top right, choose Allow restricted settings, then come back and try again.", color = Muted, fontSize = 12.sp)
            Btn("Open app info") { c.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + c.packageName))) }
        }
    }
    Card {
        Label("Try it")
        Text("Tap the box. The mic appears at the right edge: tap it, talk, tap again. Drag it up or down to move it; long-press it to cancel a take.", color = Muted, fontSize = 13.sp)
        Field(tryText, { tryText = it }, Modifier.fillMaxWidth(), hint = "Your words land here", lines = 3)
    }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Stat("%,d".format(s.totalWords), "words dictated", Modifier.weight(1f))
        Stat(if (s.wpm > 0) "${s.wpm}" else "-", "words per minute", Modifier.weight(1f))
    }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Stat("${s.streakDays} ${if (s.streakDays == 1) "day" else "days"}", "streak", Modifier.weight(1f))
        Stat("${s.minutesSaved} min", "saved vs typing at 40 wpm", Modifier.weight(1f))
    }
    Card {
        Label("Words per day, last 30 days")
        val max = maxOf(1, s.days.maxOrNull() ?: 1)
        Row(Modifier.fillMaxWidth().height(90.dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.Bottom) {
            for (d in s.days) Box(Modifier.weight(1f).fillMaxHeight(maxOf(0.03f, d / max.toFloat())).background(if (d > 0) Signal else Line, RoundedCornerShape(topStart = 2.dp, topEnd = 2.dp)))
        }
    }
    if (s.apps.isNotEmpty()) Card {
        Label("Where you dictate")
        val max = maxOf(1, s.apps.first().second)
        for ((app, words) in s.apps) Column {
            Row { Text(app, color = Paper, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f)); Text("%,d words".format(words), color = Muted, fontSize = 12.sp) }
            Box(Modifier.padding(top = 3.dp).fillMaxWidth(maxOf(0.02f, words / max.toFloat())).height(5.dp).background(Signal, RoundedCornerShape(3.dp)))
        }
    }
}

@Composable private fun Stat(value: String, label: String, modifier: Modifier) = Card(modifier) {
    Text(value, color = Paper, fontSize = 24.sp, fontWeight = FontWeight.Bold)
    Text(label, color = Muted, fontSize = 12.sp)
}

@Composable
private fun History(store: Store, refresh: Int, changed: () -> Unit) {
    val c = LocalContext.current
    val takes = remember(refresh) { store.history().reversed() }
    var query by remember { mutableStateOf("") }
    var shown by remember(query) { mutableIntStateOf(40) }
    var confirm by remember { mutableStateOf(false) }
    val rows = remember(takes, query) { takes.filter { query.isBlank() || it.text.contains(query, true) || it.app.contains(query, true) } }

    Title("History", "Stored only on this phone.")
    Field(query, { query = it }, Modifier.fillMaxWidth(), hint = "Search text or app")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("${rows.size} ${if (rows.size == 1) "dictation" else "dictations"}", color = Muted, fontSize = 13.sp, modifier = Modifier.weight(1f))
        if (takes.isNotEmpty()) {
            if (confirm) { Btn("Cancel") { confirm = false }; Spacer(Modifier.width(8.dp)); Btn("Delete everything", danger = true) { store.clearHistory(); confirm = false; changed() } }
            else Btn("Delete all", danger = true) { confirm = true }
        }
    }
    if (rows.isEmpty()) Text(if (query.isBlank()) "No dictations yet." else "Nothing matches.", color = Muted, modifier = Modifier.padding(vertical = 24.dp))
    for (t in rows.take(shown)) {
        var heard by remember(t) { mutableStateOf(false) }
        Card {
            Text(t.text, color = Paper, fontSize = 14.sp)
            if (heard) Text("Heard: ${t.raw}", color = Muted, fontSize = 13.sp)
            Text(listOf(DateUtils.getRelativeTimeSpanString(t.ts).toString(), "${t.words} words", t.app, t.style, "%.1f s".format((t.sttMs + t.polishMs) / 1000.0)).filter { it.isNotEmpty() }.joinToString("  ·  "), color = Muted, fontSize = 12.sp)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Btn("Copy") { (c.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("dictation", t.text)) }
                if (t.raw.isNotEmpty() && t.raw != t.text) Btn(if (heard) "Hide heard" else "Heard") { heard = !heard }
                Btn("Delete", danger = true) { store.deleteTake(t); changed() }
            }
        }
    }
    if (rows.size > shown) Btn("Show more") { shown += 40 }
}

@Composable
private fun Editor(title: String, help: String, initial: String, save: (String) -> Boolean) {
    // Saveable, so a draft survives rotation. [save] returns false when it refused the text.
    var text by rememberSaveable(title) { mutableStateOf(initial) }
    var saved by rememberSaveable(title) { mutableStateOf(true) }
    Label(title)
    Text(help, color = Muted, fontSize = 13.sp)
    Field(text, { text = it; saved = false }, Modifier.fillMaxWidth(), lines = 5, mono = true)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Btn("Save", primary = !saved) { saved = save(text) }
        Text(if (saved) "Saved" else "Not saved", color = if (saved) Muted else Signal, fontSize = 12.sp)
    }
}

/** Lines that are meant as entries: not blank, not a # comment. */
private fun entryLines(text: String) = text.lines().count { it.isNotBlank() && !it.trimStart().startsWith("#") }

@Composable
private fun Words(store: Store) {
    Title("Words", "Spellings, fixes and spoken shortcuts.")
    Editor("Vocabulary", "Names and terms to spell your way, separated by commas.", store.vocabulary) { store.vocabulary = it; true }
    Editor("Corrections", "One per line:  what it types => what it should be", store.replacements) { store.replacements = it; true }
    Editor("Snippets", "One per line:  what you say => what gets typed. \\n makes a line break.", store.snippets) { store.snippets = it; true }
}

@Composable
private fun Styles(store: Store) {
    var default by remember { mutableStateOf(store.defaultStyle) }
    var names by remember { mutableStateOf(store.styles.map { it.first }) }
    var error by remember { mutableStateOf("") }
    Title("Styles", "How cleanup should write, and which style each app gets.")
    Label("Default style")
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (n in names) Btn(n, primary = n == default) { default = n; store.defaultStyle = n }
    }
    Editor("Styles", "One per line:  name => how to write in this style", store.styles.joinToString("\n") { "${it.first} => ${it.second}" }) { text ->
        val parsed = TextRules.parsePairs(text)
        val orphan = store.appRules.firstOrNull { rule -> parsed.none { it.first == rule.second } }
        error = when {
            parsed.isEmpty() -> "Keep at least one style. Not saved."
            parsed.size != entryLines(text) -> "Every line needs the form  name => instruction. Not saved."
            orphan != null -> "The app rule \"${orphan.first}\" still uses the style ${orphan.second}. Change that rule first. Not saved."
            else -> ""
        }
        if (error.isNotEmpty()) return@Editor false
        store.styles = parsed; names = parsed.map { it.first }
        if (default !in names) { default = names.first(); store.defaultStyle = default }
        true
    }
    Editor("App rules", "One per line:  part of the app's package name => style. First match wins. Example:  discord|whatsapp => chat", store.appRules.joinToString("\n") { "${it.first} => ${it.second}" }) { text ->
        val parsed = TextRules.parsePairs(text)
        val unknown = parsed.firstOrNull { it.second !in names }
        val broken = parsed.firstOrNull { try { Regex(it.first); false } catch (e: Exception) { true } }
        error = when {
            parsed.size != entryLines(text) -> "Every line needs the form  pattern => style, with a pattern of two or more characters. Not saved."
            unknown != null -> "\"${unknown.first}\" names a style that does not exist: ${unknown.second}. Not saved."
            broken != null -> "\"${broken.first}\" is not a valid pattern. Not saved."
            else -> { store.appRules = parsed; "" }
        }
        error.isEmpty()
    }
    if (error.isNotEmpty()) Text(error, color = Danger, fontSize = 13.sp)
    Editor("Cleanup instructions", "The full instructions given to the cleanup model.", store.polishSystem) { store.polishSystem = it; true }
}

@Composable
private fun SettingsTab(store: Store, changed: () -> Unit) {
    val scope = rememberCoroutineScope()
    var key by remember { mutableStateOf("") }
    var saved by remember { mutableStateOf(store.apiKey) }
    var message by remember { mutableStateOf("") }
    var ok by remember { mutableStateOf(true) }
    var polish by remember { mutableStateOf(store.polish) }
    var fillers by remember { mutableStateOf(store.fillers) }
    var breaks by remember { mutableStateOf(store.spokenBreaks) }
    var hold by remember { mutableStateOf(store.holdToTalk) }
    var history by remember { mutableStateOf(store.keepHistory) }
    var haptics by remember { mutableStateOf(store.haptics) }
    var nearby by remember { mutableStateOf(store.useNearby) }
    var live by remember { mutableStateOf(store.live) }
    var autoStop by remember { mutableStateOf(store.autoStop) }
    var stt by remember { mutableStateOf(store.sttModel) }
    var pol by remember { mutableStateOf(store.polishModel) }
    var lang by remember { mutableStateOf(store.language) }
    LaunchedEffect(stt, pol, lang) { if (stt.isNotBlank()) store.sttModel = stt; if (pol.isNotBlank()) store.polishModel = pol; store.language = lang }

    Title("Settings", "Changes save as you make them.")
    Card {
        Label("Mistral API key")
        Text(if (saved.isEmpty()) "Not set" else "Saved, ends in ${saved.takeLast(4)}", color = if (saved.isEmpty()) Signal else Good, fontSize = 13.sp)
        Field(key, { key = it }, Modifier.fillMaxWidth(), hint = "Paste a new key", secret = true)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Btn("Save", primary = true) {
                if (key.isBlank() || key.trim().any { it <= ' ' || it > '~' }) { ok = false; message = "That does not look like an API key." }
                else {
                    store.apiKey = key
                    ok = store.apiKey == key.trim()
                    if (ok) { saved = store.apiKey; key = ""; message = "Key saved." } else message = "This phone's keystore refused to store the key."
                    changed()
                }
            }
            Btn("Test") {
                if (saved.isEmpty()) { ok = false; message = "Save a key first." } else {
                    ok = true; message = "Asking Mistral..."
                    scope.launch {
                        val r = withContext(Dispatchers.IO) {
                            try {
                                val account = Mistral(saved).inspectAccount()
                                val selected = account.bestOfflineSpeech(store.sttModel)
                                account.speechModels.firstOrNull { it.contains("realtime", true) }?.let { store.liveModel = it }
                                Triple(true, account.message(selected), selected)
                            } catch (e: Mistral.ApiError) { Triple(false, e.message ?: "Mistral error.", null) }
                            catch (e: IOException) { Triple(false, "Could not reach Mistral. Check the connection.", null) }
                        }
                        ok = r.first; message = r.second
                        r.third?.let { stt = it; store.sttModel = it }
                    }
                }
            }
            if (saved.isNotEmpty()) Btn("Remove", danger = true) { store.apiKey = ""; saved = ""; ok = true; message = "Key removed."; changed() }
        }
        if (message.isNotEmpty()) Text(message, color = if (ok) Paper else Danger, fontSize = 13.sp)
        Text("Use a plan key created in Mistral under Code → Vibe Code CLI. Mistral ties that key to your Vibe budget. " +
            "Mistral's model endpoint does not reveal key type, so Cornerstone can verify the key and its models, but not whether a different key came from Vibe or Studio. " +
            "Cornerstone uses only this saved key and never falls back to another key. " +
            "The key is stored encrypted on this phone and is only sent to api.mistral.ai.", color = Muted, fontSize = 12.sp)
    }
    Card {
        Label("Behavior")
        Toggle("Clean up with Mistral", "Fix mis-hearings and punctuation after transcribing.", polish) { polish = it; store.polish = it }
        Toggle("Live transcription", "Transcribes while you talk and shows the words beside the mic, so the text lands sooner. Off sends the recording when you stop, with the speech model below.", live) { live = it; store.live = it }
        Toggle("Send when I stop talking", "Sends the take after two seconds of silence. You can still tap to send.", autoStop) { autoStop = it; store.autoStop = it }
        Toggle("Hold to talk", "Off: tap the mic to start, tap again to send.", hold) { hold = it; store.holdToTalk = it }
        Toggle("Remove um and uh", null, fillers) { fillers = it; store.fillers = it }
        Toggle("\"New paragraph\" makes a break", null, breaks) { breaks = it; store.spokenBreaks = it }
        Toggle("Use the text around the cursor", "Sends up to 1,250 characters around the cursor to Mistral with each take, so names on screen are spelled the same and the new text fits what is already written. Not saved. Never from password fields.", nearby) { nearby = it; store.useNearby = it }
        Toggle("Vibrate on tap", null, haptics) { haptics = it; store.haptics = it }
        Toggle("Keep history", "Off stops saving new dictations; stats stop growing.", history) { history = it; store.keepHistory = it }
    }
    Card {
        Label("Models")
        Text("Speech model", color = Muted, fontSize = 12.sp); Field(stt, { stt = it }, Modifier.fillMaxWidth())
        Text("Cleanup model", color = Muted, fontSize = 12.sp); Field(pol, { pol = it }, Modifier.fillMaxWidth())
        Text("Language (empty lets the model detect it)", color = Muted, fontSize = 12.sp); Field(lang, { lang = it }, Modifier.fillMaxWidth())
    }
}
