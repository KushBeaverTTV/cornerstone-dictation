package com.cornerstone.dictation

import android.Manifest
import android.accessibilityservice.AccessibilityService
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.LinearLayout
import android.widget.TextView
import java.io.IOException
import kotlin.math.abs
import kotlin.math.sin

/**
 * The floating mic. An accessibility service, because that is what lets an app
 * see that a text field has focus in another app and write text into it.
 * It reads nothing else from the screen.
 */
class BubbleService : AccessibilityService() {
    private enum class State { IDLE, RECORDING, WORKING }

    private val ui = Handler(Looper.getMainLooper())
    private lateinit var store: Store
    private lateinit var wm: WindowManager
    private var root: LinearLayout? = null
    private var label: TextView? = null
    private var mic: MicView? = null
    private var params: WindowManager.LayoutParams? = null
    private var shown = false
    private var state = State.IDLE
    private var recorder: Recorder? = null
    private var startedAt = 0L
    private var live: Live? = null
    private var partial = ""       // words heard so far in the realtime session
    private var spoke = false      // a voice was heard in this take
    private var lastVoiceAt = 0L
    private var job = 0  // bumped on cancel so a late result is dropped
    private var targetApp = ""
    private var target: AccessibilityNodeInfo? = null  // the field the current take is for

    private val evaluate = Runnable { refreshVisibility() }
    private val clearLabel = Runnable { say(null) }
    private val tick = object : Runnable {
        override fun run() {
            if (state != State.RECORDING) return
            val now = System.currentTimeMillis()
            if (store.autoStop && spoke && now - lastVoiceAt > 2000) { finish(); return }
            val s = (now - startedAt) / 1000
            // The words as they are heard, or the clock until the first one arrives.
            label?.text = if (partial.isBlank()) "%d:%02d".format(s / 60, s % 60) else (if (partial.length > 90) "…" else "") + partial.takeLast(90).trimStart()
            label?.visibility = View.VISIBLE
            ui.postDelayed(this, 500)
        }
    }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    override fun onServiceConnected() {
        store = Store(this)
        wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        build()
        refreshVisibility()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        // Light/dark or wallpaper colors changed, or the screen rotated: rebuild with the new look.
        val wasShown = shown
        hide(); build()
        if (wasShown || state != State.IDLE) show()
        render()
        // The rebuilt label starts empty: a kept take must still say how to send or discard it.
        if (shown && state == State.IDLE && store.hasPending) say("Unsent take: tap to send, long-press to discard.", sticky = true)
    }

    private fun build() {
        val colors = Theme.colors(this)
        label = TextView(this).apply {
            setTextColor(colors.text); textSize = 13f; maxWidth = dp(230)
            background = GradientDrawable().apply { setColor(colors.surface); cornerRadius = dp(14).toFloat(); setStroke(dp(1), colors.outline) }
            setPadding(dp(12), dp(7), dp(12), dp(7)); visibility = View.GONE
            setOnClickListener { if (blocker() != null) openApp() }
        }
        mic = MicView(this, colors).apply {
            contentDescription = "Dictate"
            setOnTouchListener(Touch())
            // Touches are consumed by the listener; this is what TalkBack and switch access activate.
            setOnClickListener { tap() }
        }
        root = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(label, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { marginEnd = dp(8) })
            addView(mic, LinearLayout.LayoutParams(dp(52), dp(52)))
        }
        // Anchored to the right edge so the label grows to the left; dragging moves it up and down.
        params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = dp(8)
            y = clampY(store.bubbleY.takeIf { it >= 0 } ?: (resources.displayMetrics.heightPixels * 0.38f).toInt())
        }
    }

    private fun clampY(y: Int) = y.coerceIn(dp(40), maxOf(dp(40), resources.displayMetrics.heightPixels - dp(140)))

    private fun show() {
        if (shown) return
        try { wm.addView(root, params); shown = true } catch (e: Exception) { android.util.Log.w("CornerstoneBubble", "cannot show the bubble", e) }
    }

    private fun hide() {
        if (!shown) return
        try { wm.removeView(root) } catch (e: Exception) { }
        shown = false
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        ui.removeCallbacks(evaluate)
        ui.postDelayed(evaluate, 120)
    }

    override fun onInterrupt() {}

    override fun onUnbind(intent: Intent?): Boolean {
        // A take recorded but not yet typed stays on disk for the next time the mic is on.
        if (state == State.RECORDING) finishQuietly()
        cancel(discard = false); hide()
        return super.onUnbind(intent)
    }

    private fun usable(n: AccessibilityNodeInfo?) = n != null && n.isEditable && !n.isPassword && n.isEnabled

    /**
     * The text field that has input focus, if it can be typed into. Password fields are left alone.
     * Asking the system for "the input focus" is not enough: with the keyboard up it can answer with
     * the keyboard's own window, and inside web pages with the page container. So each app window is
     * asked, and as a last resort its tree is searched for the focused editable node.
     */
    private fun focusedField(): AccessibilityNodeInfo? {
        try {
            findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.let { if (usable(it)) return it }
            val roots = ArrayList<AccessibilityNodeInfo>()
            rootInActiveWindow?.let { roots.add(it) }
            // Only the window with input focus: in split screen the other pane keeps a "focused" field of its own.
            for (w in windows) if (w.type == android.view.accessibility.AccessibilityWindowInfo.TYPE_APPLICATION && w.isFocused) w.root?.let { roots.add(it) }
            for (r in roots) r.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.let { if (usable(it)) return it }
            for (r in roots) {
                val queue = ArrayDeque<AccessibilityNodeInfo>(); queue.add(r)
                var seen = 0
                while (queue.isNotEmpty() && seen++ < 3000) {
                    val n = queue.removeFirst()
                    if (n.isFocused && usable(n)) return n
                    for (k in 0 until n.childCount) n.getChild(k)?.let { queue.add(it) }
                }
            }
        } catch (e: Exception) { }
        return null
    }

    private fun refreshVisibility() {
        // While a take is running the bubble stays, even if the field lost focus.
        if (state != State.IDLE || focusedField() != null) {
            val appeared = !shown
            show()
            if (appeared && state == State.IDLE && store.hasPending) say("Unsent take: tap to send, long-press to discard.", sticky = true)
        } else { hide(); say(null) }
    }

    /** What stops dictation from working at all, as a sentence, or null. */
    private fun blocker(): String? = when {
        store.apiKey.isEmpty() -> "Add your Mistral key"
        checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED -> "Allow the microphone"
        else -> null
    }

    private fun openApp() = startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    /** Shows a short message beside the bubble; null clears it. Messages clear themselves. */
    private fun say(message: String?, sticky: Boolean = false) {
        ui.removeCallbacks(clearLabel)
        val l = label ?: return
        if (message == null) { l.visibility = View.GONE; return }
        l.text = message; l.visibility = View.VISIBLE
        if (!sticky) ui.postDelayed(clearLabel, 4500)
    }

    private fun render() { mic?.mode = state.ordinal; mic?.invalidate() }

    private fun haptic() { if (store.haptics) mic?.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP) }

    private fun tap() {
        haptic()
        when (state) {
            State.IDLE -> if (store.hasPending) retry() else start()
            State.RECORDING -> finish()
            State.WORKING -> cancel()
        }
    }

    private fun start() {
        blocker()?.let { say(it); openApp(); return }
        target = focusedField()
        targetApp = target?.packageName?.toString() ?: ""
        partial = ""; spoke = false
        val session = if (!store.live) null else {
            val (before, after) = if (store.useNearby) nearbyText(target) else "" to ""
            Live(store.apiKey, store.liveModel, store.language, TextRules.biasTerms(store.vocabulary, store.replacements, "$before $after"),
                onPartial = { text -> ui.post { if (state == State.RECORDING && live != null) { partial = text; spoke = true; lastVoiceAt = System.currentTimeMillis() } } })
        }
        lateinit var r: Recorder
        r = Recorder(
            onLevel = { level -> ui.post { if (state == State.RECORDING) { mic?.level = level; if (level > 0.05f) { spoke = true; lastVoiceAt = System.currentTimeMillis() } } } },
            // Ten minutes is the cap: send what was said rather than keep "listening" to nothing.
            onLimit = { ui.post { if (state == State.RECORDING && recorder === r) finish() } },
            onChunk = { pcm, n -> session?.send(pcm, n) },
        )
        if (!r.start()) { say("The microphone is busy or blocked"); target = null; return }
        session?.start()
        live = session
        recorder = r; state = State.RECORDING; startedAt = System.currentTimeMillis()
        render(); ui.removeCallbacks(clearLabel); ui.post(tick)
    }

    private fun finish() {
        val pcm = recorder?.stop() ?: return
        recorder = null
        // The field in focus when the take is sent is where it goes, even if focus moves while Mistral works.
        focusedField()?.let { target = it }
        val app = target?.packageName?.toString() ?: targetApp
        // Kept on disk until it has been typed, so a dead connection or a killed app does not cost the take.
        store.savePending(pcm, app)
        val session = live; live = null
        process(pcm, app, session)
    }

    /** The service is going away mid-recording: keep what was said so it can be sent later. */
    private fun finishQuietly() {
        val pcm = recorder?.stop() ?: return
        recorder = null
        if (pcm.size >= Recorder.RATE * 2 * 0.4) store.savePending(pcm, targetApp)
    }

    /** Sends the take that could not be sent earlier. It goes to the field in focus now. */
    private fun retry() {
        val (pcm, app) = store.loadPending() ?: return
        target = focusedField()
        // Styled for the app it is typed into now, which may not be the one it was recorded in.
        process(pcm, target?.packageName?.toString() ?: app)
    }

    private fun process(pcm: ByteArray, app: String, session: Live? = null) {
        state = State.WORKING; render(); say(null)
        val mine = ++job
        val (before, after) = if (store.useNearby) nearbyText(target) else "" to ""
        Thread {
            val result = try {
                // The realtime words are normally a moment behind the voice; if they are not here soon the recording is sent instead.
                val words = if (pcm.size >= Recorder.RATE * 2 * 0.4) session?.finish(4000) else { session?.close(); null }
                Result.success(Pipeline.run(store, pcm, app, nearby = before + " " + after, before = before, live = words))
            } catch (e: Exception) { Result.failure(e) }
            ui.post {
                if (mine != job || state != State.WORKING) return@post
                state = State.IDLE; render()
                result.onSuccess { take ->
                    // A full disk must not cost the take: typing matters more than the log.
                    try { store.addTake(take) } catch (e: Exception) { }
                    val field = target?.takeIf { it.refresh() && usable(it) } ?: focusedField()
                    target = null
                    if (field == null || !type(field, take.text)) {
                        copy(take.text)
                        say("Copied. Long-press the text field and paste.")
                    }
                    // Only now that the text is in the field or on the clipboard is the recording no longer needed.
                    store.clearPending()
                }.onFailure { e ->
                    // Nothing to send again when nothing was said.
                    if (e is Pipeline.TooShort || e is Pipeline.Silent) store.clearPending()
                    val why = when (e) {
                        is Pipeline.TooShort, is Pipeline.Silent, is Mistral.ApiError -> e.message
                        is IOException -> "No connection to Mistral"
                        else -> "Dictation failed: ${e.javaClass.simpleName}"
                    }
                    if (store.hasPending) say("$why Take kept: tap to send again, long-press to discard.", sticky = true) else say(why)
                }
                refreshVisibility()
            }
        }.start()
    }

    /** Up to 1000 characters before the cursor and 250 after it. Never kept, never from a password field. */
    private fun nearbyText(node: AccessibilityNodeInfo?): Pair<String, String> {
        if (node == null || node.isPassword) return "" to ""
        if (android.os.Build.VERSION.SDK_INT < 26 || node.isShowingHintText) return "" to ""
        val t = node.text?.toString() ?: return "" to ""
        val at = node.textSelectionStart.takeIf { it in 0..t.length } ?: t.length
        return t.substring(maxOf(0, at - 1000), at) to t.substring(at, minOf(t.length, at + 250))
    }

    /** Drops the take in hand. [discard] also drops its kept audio; turning the service off does not. */
    private fun cancel(discard: Boolean = true) {
        job++
        if (discard) store.clearPending()
        live?.close(); live = null
        recorder?.stop(); recorder = null
        if (state != State.IDLE) { state = State.IDLE; render(); say(null) }
        target = null
        refreshVisibility()
    }

    private fun copy(text: String) {
        try { (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("dictation", text)) } catch (e: Exception) { }
    }

    /** Puts [text] at the cursor of [node], replacing a selection. false when the field would not take it. */
    private fun type(node: AccessibilityNodeInfo, text: String): Boolean {
        val raw = node.text
        // Before Android 8 an empty field reports its hint as its text and there is no way to tell.
        val hintUnknown = android.os.Build.VERSION.SDK_INT < 26
        val showingHint = android.os.Build.VERSION.SDK_INT >= 26 && node.isShowingHintText
        val current = if (showingHint || hintUnknown) "" else raw?.toString() ?: ""
        var start = node.textSelectionStart
        var end = node.textSelectionEnd
        val known = !hintUnknown && start >= 0 && end >= 0 && start <= current.length && end <= current.length
        if (!known) { start = current.length; end = current.length }
        if (start > end) { val t = start; start = end; end = t }
        // Spaces where the dictation would otherwise run into the words around it.
        val lead = if (known && start > 0 && !current[start - 1].isWhitespace() && text.isNotEmpty() && !text[0].isWhitespace()) " " else ""
        val trail = if (known && end < current.length && current[end].isLetterOrDigit() && text.isNotEmpty() && !text.last().isWhitespace()) " " else ""
        val insert = lead + text + trail
        val updated = current.substring(0, start) + insert + current.substring(end)
        // Replacing the whole text would flatten formatting and can cut text off at a length limit;
        // those fields get a paste, which the editor applies at the cursor itself.
        val styled = raw is android.text.Spanned && raw.getSpans(0, raw.length, Any::class.java).isNotEmpty()
        val limit = if (android.os.Build.VERSION.SDK_INT >= 21) node.maxTextLength else -1
        val whole = !hintUnknown && !styled && (limit < 0 || updated.length <= limit)
        if (whole) {
            val set = node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, updated)
            })
            if (set) {
                val cursor = start + insert.length
                node.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, cursor)
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, cursor)
                })
                return true
            }
        }
        copy(insert)
        return node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
    }

    /** Tap, hold-to-talk, long-press and vertical drag on the bubble. */
    private inner class Touch : View.OnTouchListener {
        private var downY = 0f
        private var startY = 0
        private var dragging = false
        private var held = false
        private var longPressed = false
        private val slop by lazy { ViewConfiguration.get(this@BubbleService).scaledTouchSlop }
        private val longPress = Runnable {
            if (dragging || (store.holdToTalk && !store.hasPending)) return@Runnable
            longPressed = true; haptic()
            // Long-press: stop a take in progress, otherwise open the dashboard.
            if (state != State.IDLE) { cancel(); say("Cancelled") }
            else if (store.hasPending) { store.clearPending(); say("Discarded") }
            else openApp()
        }

        override fun onTouch(v: View, e: MotionEvent): Boolean {
            val p = params ?: return false
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downY = e.rawY; startY = p.y; dragging = false; longPressed = false; held = false
                    ui.postDelayed(longPress, 550)
                    if (store.holdToTalk && state == State.IDLE && !store.hasPending) { haptic(); start(); held = state == State.RECORDING }
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = e.rawY - downY
                    if (!dragging && abs(dy) > slop) {
                        dragging = true; ui.removeCallbacks(longPress)
                        if (held) { cancel(); held = false }  // a drag is not a take
                    }
                    if (dragging) { p.y = clampY(startY + dy.toInt()); try { wm.updateViewLayout(root, p) } catch (ex: Exception) { } }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    ui.removeCallbacks(longPress)
                    if (dragging) store.bubbleY = p.y
                    else if (held) { haptic(); finish() }
                    else if (!longPressed && e.actionMasked == MotionEvent.ACTION_UP) tap()
                }
            }
            return true
        }
    }

    /** The round button: five bars that sit still when idle, follow the voice while recording and ripple while working. */
    private class MicView(context: Context, private val colors: Colors) : View(context) {
        var mode = 0
        var level = 0f
            set(v) { field = maxOf(v, field * 0.75f); invalidate() }
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val rect = RectF()
        private val rest = floatArrayOf(0.30f, 0.60f, 0.90f, 0.55f, 0.25f)

        override fun onDraw(canvas: Canvas) {
            val w = width.toFloat(); val h = height.toFloat(); val r = minOf(w, h) / 2f
            paint.style = Paint.Style.FILL
            paint.color = if (mode == 1) colors.danger else if (mode == 2) colors.surface else colors.accent
            canvas.drawCircle(w / 2, h / 2, r - 2f, paint)
            paint.style = Paint.Style.STROKE; paint.strokeWidth = 2f; paint.color = colors.outline
            canvas.drawCircle(w / 2, h / 2, r - 2f, paint)
            paint.style = Paint.Style.FILL
            paint.color = if (mode == 1) colors.bg else if (mode == 2) colors.text else colors.onAccent
            val bar = w * 0.07f; val gap = w * 0.05f
            var x = w / 2 - (5 * bar + 4 * gap) / 2
            val t = System.currentTimeMillis() / 140.0
            for (i in 0 until 5) {
                val f = when (mode) {
                    1 -> (0.18f + rest[i] * minOf(1f, level * 3.5f)).coerceAtMost(0.95f)
                    2 -> 0.25f + 0.45f * (0.5f + 0.5f * sin(t - i * 0.9).toFloat())
                    else -> rest[i]
                }
                val bh = h * 0.5f * f
                rect.set(x, h / 2 - bh / 2, x + bar, h / 2 + bh / 2)
                canvas.drawRoundRect(rect, bar / 2, bar / 2, paint)
                x += bar + gap
            }
            if (mode != 0) postInvalidateOnAnimation()
        }
    }
}
