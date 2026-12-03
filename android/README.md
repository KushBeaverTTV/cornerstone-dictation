# Cornerstone Dictation (phone)

Voice typing for Android in the Cornerstone look: a voice keyboard that records,
transcribes with Mistral Voxtral, cleans the text up with Mistral, and types it
into whatever app has the text field. The app itself is the dashboard.

Package `com.cornerstone.dictation`, `minSdk` 24, `targetSdk` 36. Same toolchain
versions as the HQ and Remote phone apps (AGP 9.2.1, Kotlin 2.3.21, Compose BOM 2026.05.00).

## Use

1. Settings: paste a Mistral API key, Save, Test. It is kept in the app's private
   storage (backups are off) and only sent to `api.mistral.ai`.
2. Home: allow the microphone and switch on Cornerstone Dictation in the system keyboard list (this app's own voice keyboard; the separate Cornerstone Keyboard app is not needed).
3. In any text field switch to Cornerstone Dictation, tap the mic, talk, tap again.

| Tab | What it does |
|---|---|
| Home | Setup steps, a box to try it, words, words per minute, streak, time saved against typing at 40 wpm, words per day, apps |
| History | Every dictation with what was heard and what was typed; search, copy, delete. On the phone only, newest 2000 |
| Words | Vocabulary, corrections (`heard => meant`), snippets (`what you say => what gets typed`) |
| Styles | Cleanup styles, the default, and rules that pick a style from the app's package name |
| Settings | Key, cleanup on/off, hold or tap to talk, fillers, spoken breaks, history, models, language |

## Code

| File | Role |
|---|---|
| `DictationIme.kt` | The voice keyboard (`InputMethodService`, plain Views) |
| `Dictation.kt` | `Recorder` (16 kHz mono PCM, 10 minute cap) and `Pipeline` (transcribe, clean, polish, shape, log) |
| `Mistral.kt` | `/audio/transcriptions`, `/chat/completions`, `/models` over `HttpURLConnection` |
| `TextRules.kt` | Fillers, corrections, snippets, spoken breaks, style choice, polish sanity check, stats. No Android imports |
| `Store.kt` | Settings in private preferences, history as JSON lines |
| `MainActivity.kt` | Compose dashboard |

A cleanup result that is empty or far shorter or longer than what was heard is
dropped and the heard text is typed instead, so the model cannot answer a
dictated question in place of typing it.

## Build

```
cd android
./gradlew testDebugUnitTest assembleDebug     # needs ANDROID_HOME
```

`assembleRelease` signs with `KBP_RELEASE_KEYSTORE_PATH`, `KBP_RELEASE_KEYSTORE_PASSWORD`,
`KBP_RELEASE_KEY_ALIAS`, `KBP_RELEASE_KEY_PASSWORD` when all four are set.
The unit tests run the Mistral calls against a stand-in server on the build machine.
