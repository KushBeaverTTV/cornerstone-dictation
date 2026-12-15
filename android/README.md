# Cornerstone Dictation (phone)

Voice typing for Android: a floating mic that appears over any app when a text
field has focus. Tap it, talk, tap again; the take is transcribed with Mistral
Voxtral, cleaned up with Mistral, and written into that field. You keep your own
keyboard. The app itself is the dashboard, and both follow the phone's colors
(wallpaper palette on Android 12+, light or dark mode).

Package `com.cornerstone.dictation`, `minSdk` 24, `targetSdk` 36. Same toolchain
versions as the HQ and Remote phone apps (AGP 9.2.1, Kotlin 2.3.21, Compose BOM 2026.05.00).

## Use

1. Settings: paste a **Vibe plan key** created in Mistral under Code → Vibe Code CLI,
   Save, Test. Mistral ties that key to the Vibe budget. Test discovers the models
   exposed to the key, selects the best available offline Voxtral model, and shows
   the Vibe budget when the key can read it. The app never falls back to a Studio
   or pay-as-you-go key. The saved key is kept encrypted (Android keystore) in the app's private storage
   (backups are off) and only sent to `api.mistral.ai`.
2. Home: allow the microphone and turn on the floating mic (Accessibility settings,
   Cornerstone Dictation). On Android 13+ a sideloaded app first needs
   App info, three-dot menu, "Allow restricted settings".
3. Tap any text field. The mic appears at the right edge: tap, talk, tap again.
   Drag it up or down; long-press cancels a take, or opens the app when idle.
   The words appear beside the mic as you talk (realtime Voxtral). If the realtime
   session fails or is slow, the recording is sent as a file instead.
4. A take that could not be sent (no connection, refused key) is kept on the phone:
   the bubble says so, a tap sends it again, a long-press discards it.

| Tab | What it does |
|---|---|
| Home | Setup steps, a box to try it, words, words per minute, streak, time saved against typing at 40 wpm, words per day, apps |
| History | Every dictation with what was heard and what was typed; search, copy, delete. On the phone only, newest 2000 |
| Words | Vocabulary, corrections (`heard => meant`), snippets (`what you say => what gets typed`) |
| Styles | Cleanup styles, the default, and rules that pick a style from the app's package name |
| Settings | Key, live transcription, send on silence, cleanup on/off, hold or tap to talk, text around the cursor (off by default), fillers, spoken breaks, history, models, language |

## Code

| File | Role |
|---|---|
| `BubbleService.kt` | The floating mic: an `AccessibilityService` that shows an overlay while an editable, non-password field has input focus and writes the text with `ACTION_SET_TEXT` (paste, then clipboard, as fallbacks) |
| `Theme.kt` | Colors from the phone's palette, shared by the bubble and the dashboard |
| `Dictation.kt` | `Recorder` (16 kHz mono PCM, 10 minute cap) and `Pipeline` (transcribe, clean, polish, shape, log) |
| `Live.kt` | Realtime session over a WebSocket (OkHttp): audio up in 100 ms chunks, words back |
| `Secret.kt` | AES-GCM with an Android keystore key, for the saved Mistral key |
| `Mistral.kt` | `/audio/transcriptions`, `/chat/completions`, `/models` over `HttpURLConnection` |
| `TextRules.kt` | Fillers, corrections, snippets, spoken breaks, style choice, polish sanity check, stats. No Android imports |
| `Store.kt` | Settings in private preferences, history as JSON lines |
| `MainActivity.kt` | Compose dashboard |

The dictionary, the right-hand side of corrections and (when allowed) names
near the cursor go to Voxtral as `context_bias`, so they are spelled right at
transcription rather than patched afterwards.

Cleanup must reply with `{"text": ...}`. A result that is not that object, is
empty, is far shorter or longer than what was heard, or is mostly words that
were not said is dropped and the heard text is typed instead, so the model
cannot answer a dictated question in place of typing it.

## Build

```
cd android
./gradlew testDebugUnitTest assembleDebug     # needs ANDROID_HOME
```

`assembleRelease` signs with `KBP_RELEASE_KEYSTORE_PATH`, `KBP_RELEASE_KEYSTORE_PASSWORD`,
`KBP_RELEASE_KEY_ALIAS`, `KBP_RELEASE_KEY_PASSWORD` when all four are set.
The unit tests run the Mistral calls against a stand-in server on the build machine.
