#!/bin/bash
# Launches the built app with sample data and saves a screenshot of each page and pill state to dist/shots.
set -uo pipefail
cd "$(dirname "$0")"
BIN="dist/Cornerstone Dictation.app/Contents/MacOS/CornerstoneDictation"
mkdir -p dist/shots
shot() { # name, appearance, args...
  local name=$1 look=$2; shift 2
  defaults write -g AppleInterfaceStyle -string Dark; [ "$look" = light ] && defaults delete -g AppleInterfaceStyle
  CORNERSTONE_HOME="$PWD/dist/demo" CORNERSTONE_KEY=demo-key-1234 "$BIN" --seed "$@" >dist/shots/$name.log 2>&1 &
  local pid=$!
  sleep 7
  osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '$pid') to true' >/dev/null 2>&1
  sleep 2
  screencapture -x dist/shots/$name.png
  kill -0 $pid 2>/dev/null && echo "$name: running" || echo "$name: CRASHED"
  kill $pid 2>/dev/null; wait $pid 2>/dev/null
}
shot home dark --page home --pill recording
shot history light --page history --pill kept
shot words dark --page words --pill working
shot styles light --page styles
shot settings dark --page settings
ls -la dist/shots
