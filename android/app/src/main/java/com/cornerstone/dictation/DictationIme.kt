package com.cornerstone.dictation

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.io.IOException

/** The voice keyboard: one mic button that records, sends the take to Mistral and types the result. */
class DictationIme : InputMethodService() {
    private enum class State { IDLE, RECORDING, WORKING }

    private val ui = Handler(Looper.getMainLooper())
    private lateinit var store: Store
    private var recorder: Recorder? = null
    private var state = State.IDLE
    private var startedAt = 0L
    private var job = 0  // bumped on cancel so a late result is dropped
    private var lastTyped = ""
    private var undoAt = -1          // cursor position right after the typed text; -1 until the editor reports it
    private var awaitingCommit = false
    private var status: TextView? = null
    private var mic: TextView? = null
    private var undo: TextView? = null

    private val tick = object : Runnable {
        override fun run() {
            if (state != State.RECORDING) return
            val s = (System.currentTimeMillis() - startedAt) / 1000
            status?.text = "Listening  %d:%02d".format(s / 60, s % 60)
            ui.postDelayed(this, 500)
        }
    }

    override fun onCreate() { super.onCreate(); store = Store(this) }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private fun pill(color: Int, radius: Int) = GradientDrawable().apply { setColor(color); cornerRadius = dp(radius).toFloat() }

    private fun key(label: String, weight: Float, onTap: () -> Unit) = TextView(this).apply {
        text = label; setTextColor(PAPER); textSize = 16f; gravity = Gravity.CENTER
        background = pill(PANEL, 10)
        layoutParams = LinearLayout.LayoutParams(0, dp(46), weight).apply { setMargins(dp(3), 0, dp(3), 0) }
        setOnClickListener { haptic(it); onTap() }
    }

    override fun onCreateInputView(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setBackgroundColor(INK); setPadding(dp(10), dp(10), dp(10), dp(12))
        }
        val top = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }
        status = TextView(this).apply {
            setTextColor(MUTED); textSize = 14f
            layoutParams = LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f)
            setOnClickListener { if (blocker() != null) openApp() }
        }
        undo = TextView(this).apply {
            text = "Undo"; setTextColor(SIGNAL); textSize = 14f; setPadding(dp(12), dp(6), dp(4), dp(6)); visibility = View.GONE
            setOnClickListener { undoLast() }
        }
        top.addView(status); top.addView(undo)
        root.addView(top, LinearLayout.LayoutParams(MATCH_PARENT, dp(32)))

        mic = TextView(this).apply {
            textSize = 17f; typeface = Typeface.DEFAULT_BOLD; gravity = Gravity.CENTER
            contentDescription = "Dictate"
            setOnTouchListener { v, e -> onMicTouch(v, e) }
            // Touches are consumed above; this is what TalkBack and switch access activate.
            setOnClickListener { when (state) { State.IDLE -> start(); State.RECORDING -> finish(); State.WORKING -> cancel() } }
        }
        val holder = FrameLayout(this)
        holder.addView(mic, FrameLayout.LayoutParams(dp(180), dp(96), Gravity.CENTER))
        root.addView(holder, LinearLayout.LayoutParams(MATCH_PARENT, dp(124)))

        val row = LinearLayout(this)
        row.addView(key("Keyboard", 1.4f) { switchKeyboard() }.apply {
            setOnLongClickListener { (getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker(); true }
        })
        row.addView(key("Space", 2f) { currentInputConnection?.commitText(" ", 1) })
        row.addView(key("Delete", 1.2f) { backspace() })
        row.addView(key("Enter", 1.2f) { enter() })
        root.addView(row)
        render()
        return root
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        if (!restarting) { lastTyped = ""; undo?.visibility = View.GONE }
        render()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        // Leaving the field mid-take: stop the mic and drop the take rather than type into the wrong place.
        if (state != State.IDLE) cancel()
        super.onFinishInputView(finishingInput)
    }

    override fun onDestroy() { cancel(); super.onDestroy() }

    /** What stops dictation from working at all, as a sentence, or null. */
    private fun blocker(): String? = when {
        store.apiKey.isEmpty() -> "Tap here to add your Mistral key"
        checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED -> "Tap here to allow the microphone"
        else -> null
    }

    private fun openApp() = startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    private fun render(message: String? = null) {
        val m = mic ?: return
        when (state) {
            State.IDLE -> {
                m.text = if (store.holdToTalk) "Hold to talk" else "Tap to talk"
                m.setTextColor(INK); m.background = pill(SIGNAL, 48); m.scaleX = 1f; m.scaleY = 1f
                status?.text = message ?: blocker() ?: "Ready"
                status?.setTextColor(if (message != null || blocker() != null) SIGNAL else MUTED)
            }
            State.RECORDING -> {
                m.text = if (store.holdToTalk) "Release to send" else "Tap to send"
                m.setTextColor(PAPER); m.background = pill(DANGER, 48)
                status?.setTextColor(PAPER)
            }
            State.WORKING -> {
                m.text = "Cancel"; m.setTextColor(PAPER); m.background = pill(PANEL, 48); m.scaleX = 1f; m.scaleY = 1f
                status?.text = "Transcribing"; status?.setTextColor(PAPER)
            }
        }
    }

    private fun haptic(v: View) { if (store.haptics) v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP) }

    private fun onMicTouch(v: View, e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                haptic(v)
                when (state) {
                    State.IDLE -> start()
                    State.RECORDING -> if (!store.holdToTalk) finish()
                    State.WORKING -> cancel()
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                if (store.holdToTalk && state == State.RECORDING) { haptic(v); finish() }
        }
        return true
    }

    private fun start() {
        blocker()?.let { openApp(); return }
        lateinit var r: Recorder
        r = Recorder(
            onLevel = { level -> ui.post { if (state == State.RECORDING) { val s = 1f + minOf(level * 1.5f, 0.25f); mic?.scaleX = s; mic?.scaleY = s } } },
            // Ten minutes is the cap: send what was said rather than keep "listening" to nothing.
            onLimit = { ui.post { if (state == State.RECORDING && recorder === r) finish() } },
        )
        if (!r.start()) { render("The microphone is busy or blocked"); return }
        recorder = r; state = State.RECORDING; startedAt = System.currentTimeMillis()
        render(); ui.post(tick)
    }

    private fun finish() {
        val pcm = recorder?.stop() ?: return
        recorder = null; state = State.WORKING; render()
        val mine = ++job
        val app = currentInputEditorInfo?.packageName ?: ""
        Thread {
            val result = try { Result.success(Pipeline.run(store, pcm, app)) } catch (e: Exception) { Result.failure(e) }
            ui.post {
                if (mine != job || state != State.WORKING) return@post
                state = State.IDLE
                result.onSuccess { take ->
                    // A full disk must not cost the take: typing matters more than the log.
                    try { store.addTake(take) } catch (e: Exception) { }
                    val ic = currentInputConnection
                    if (ic == null) { render("No text field to type into. The text is in History."); return@onSuccess }
                    ic.commitText(take.text, 1)
                    lastTyped = take.text; undoAt = -1; awaitingCommit = true; undo?.visibility = View.VISIBLE
                    render()
                }.onFailure { e ->
                    render(when (e) {
                        is Pipeline.TooShort, is Pipeline.Silent, is Mistral.ApiError -> e.message
                        is IOException -> "No connection to Mistral"
                        else -> "Dictation failed: ${e.javaClass.simpleName}"
                    })
                }
            }
        }.start()
    }

    private fun cancel() {
        job++
        recorder?.stop(); recorder = null
        state = State.IDLE
        render()
    }

    // Undo only applies while the cursor still sits right after the dictated text.
    override fun onUpdateSelection(oldSelStart: Int, oldSelEnd: Int, newSelStart: Int, newSelEnd: Int, candidatesStart: Int, candidatesEnd: Int) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        if (lastTyped.isEmpty()) return
        if (awaitingCommit) { awaitingCommit = false; undoAt = newSelEnd }
        else if (newSelStart != newSelEnd || newSelEnd != undoAt) { lastTyped = ""; undo?.visibility = View.GONE }
    }

    /** Removes the text just typed, if it is still right before the cursor. */
    private fun undoLast() {
        val ic = currentInputConnection ?: return
        if (lastTyped.isNotEmpty() && ic.getTextBeforeCursor(lastTyped.length, 0)?.toString() == lastTyped) ic.deleteSurroundingText(lastTyped.length, 0)
        lastTyped = ""; undo?.visibility = View.GONE
    }

    private fun backspace() {
        // A real Delete key event: the editor removes a whole character (emoji included) or the selection.
        sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL)
    }

    private fun enter() {
        val ic = currentInputConnection ?: return
        val info = currentInputEditorInfo
        val action = (info?.imeOptions ?: 0) and EditorInfo.IME_MASK_ACTION
        val multiline = ((info?.imeOptions ?: 0) and EditorInfo.IME_FLAG_NO_ENTER_ACTION) != 0
        if (!multiline && action != EditorInfo.IME_ACTION_NONE && action != EditorInfo.IME_ACTION_UNSPECIFIED) ic.performEditorAction(action)
        else { ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER)); ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER)) }
    }

    private fun switchKeyboard() {
        val switched = Build.VERSION.SDK_INT >= 28 && switchToPreviousInputMethod()
        if (!switched) (getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker()
    }

    companion object {
        val INK = Color.parseColor("#060605")
        val PANEL = Color.parseColor("#1A1A17")
        val PAPER = Color.parseColor("#F5F4EC")
        val MUTED = Color.parseColor("#8A897F")
        val SIGNAL = Color.parseColor("#FFD60A")
        val DANGER = Color.parseColor("#FF5C5C")
    }
}
