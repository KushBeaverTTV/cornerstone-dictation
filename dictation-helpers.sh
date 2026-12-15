#!/usr/bin/env bash
# Prints "ok" when the cornerstone-desktop helper this widget calls is on PATH,
# or "missing" when it is not installed.
if command -v omarchy-dictation-cornerstone >/dev/null 2>&1; then echo ok; else echo missing; fi
