# Cornerstone Dictation

![Cornerstone Dictation](assets/banner.png)

Push-to-talk dictation for Omarchy: a bar widget that shows idle, listening or transcribing, a screen overlay while you speak, and the helper scripts that record, transcribe and type the result.

> **Status: early, and not turnkey.** The widget is finished enough to read and test. Dictation itself needs a speech server or a Mistral API key, and this repo does not include either. Read [What you need](#what-you-need) before you install. Not run on a clean Omarchy install.

## What it does

- A bar icon with the state: idle, listening, transcribing, or helper not installed.
- A panel with start and stop, polish on or off, dictation style, engine, push-to-talk key, overlay style, sounds, and the last transcript.
- Push-to-talk: hold the key (Right Alt by default; Right Ctrl or Right Super can be chosen in the panel). Alt+Space toggles dictation.
- Right-click the icon: start or stop dictation. Middle-click the icon: emergency stop, which cancels the current run.
- Left-click the icon: the panel.
- A screen overlay while recording: an edge glow and a small HUD at the bottom of the screen. Set it to glow, HUD, both or off.

## What you need

The widget only shows state and sends commands. The work is done by `omarchy-dictation-cornerstone` from [cornerstone-desktop](https://github.com/KushBeaverTTV/cornerstone-desktop).

| Piece | Needed for | Where it comes from |
|---|---|---|
| `omarchy-dictation-cornerstone` | Everything: recording, transcribing, typing | cornerstone-desktop (`bin/`) |
| A local speech server on `127.0.0.1` | The local engines (`local`, `qwen`) | Not in these repos. You run it. |
| A Mistral API key | The `mistral` engine, and optional polish | You create it at Mistral |
| `pw-record` (PipeWire), `wtype`, `wl-copy` | Recording, typing and copy | Your Omarchy packages |
| `jq`, `python3`, `xdg-open` | Config, the level meter, opening files | Your Omarchy packages |

**Zero keys is not a working setup.** With no Mistral key and no local speech server, the widget will show idle and dictation will fail. The smallest honest local setup is a whisper.cpp server on `127.0.0.1:29334` with `stt_gpu_url` set in the helper's config. That path has not been set up or tested in this change. cornerstone-desktop's README does not describe how to run the servers either.

## Install

1. Install cornerstone-desktop, and check that `omarchy-dictation-cornerstone config` prints your config in a terminal.
2. Set up at least one engine: a Mistral API key (see Configure), or a local speech server (see What you need).
3. Add this widget:

   ```sh
   omarchy plugin add https://github.com/KushBeaverTTV/cornerstone-dictation.git --enable
   ```

4. It goes to the right side of the bar by default.

If the helper is missing, the panel says `Helper not installed` instead of showing idle.

## Configure

Settings live in `~/.config/omarchy/dictation-cornerstone/config.json`. The header comments of the helper list its commands. The panel changes the common keys:

- `stt_engine`: `qwen`, `local`, `cpu` or `mistral`.
- `ptt_key`: `right-alt`, `right-ctrl` or `right-super`.
- `overlay_style`: `both`, `glow`, `pill` or `off`.

The Mistral key is kept in `~/.config/omarchy/dictation-cornerstone/api_key` (mode 600), or in the `MISTRAL_API_KEY` environment variable. The panel can paste it in, or open the file.

## Troubleshoot

- **"Helper not installed."** Install cornerstone-desktop so that `omarchy-dictation-cornerstone` is on your PATH.
- **"Mistral API key missing."** Paste the key in the panel, or put it in `api_key`. Only the `mistral` engine needs it.
- **Dictation starts and nothing is typed.** The local speech server is probably not running. Check the panel's "Open last log" row.
- **Checks:** from the repo folder, run `bash tests/test_status.sh`, `bash tests/test_helpers.sh` and `node tests/run.js`.

## Where this came from and why

It was built for one Omarchy desktop, with local GPU speech servers and Mistral for cleanup. The engine names and the polish step follow that setup. Nothing in these repos is tied to a machine, but the engines are only useful if the servers they call exist.

## What is not finished

- Not run on a clean Omarchy install. The checks in this repo are the status-script test, the helper test, the key-label test, and a QML lint. The widget itself was not loaded in a running shell.
- Local speech servers are not included, and cornerstone-desktop does not document how to run them.
- Mistral polish and voice transcription send audio or text to Mistral. Only use the `mistral` engine or polish if you accept that.

## Licence

MIT. See [LICENSE](LICENSE). The Mistral name and the colours in `assets/colors.txt` are described in [NOTICE.md](NOTICE.md).
