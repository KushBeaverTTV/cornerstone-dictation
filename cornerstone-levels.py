#!/usr/bin/env python3
"""Emit live voice-reactive audio level and symmetrical waveform bars while
Cornerstone dictation is recording to recording.wav (16 kHz mono s16le).

Runs only while recording; prints one space-separated line every ~40 ms:
  <overall_level 0..1> <bar0> ... <bar12>
"""
import math
import os
import struct
import sys
import time

NUM_BARS = 13
CHUNK_SAMPLES = 640  # 40 ms @ 16 kHz
CHUNK_BYTES = CHUNK_SAMPLES * 2
SUB_WINDOWS = 7  # mirrored across 13 bars (center + 6 symmetric pairs)


def rms_norm(samples):
    if not samples:
        return 0.0
    mean = sum(samples) / len(samples)
    sq = sum((s - mean) * (s - mean) for s in samples)
    rms = math.sqrt(sq / len(samples)) / 32768.0
    if rms <= 1e-6:
        return 0.0
    db = 20.0 * math.log10(rms)
    # Map [-48 dBFS .. -10 dBFS] -> [0.0 .. 1.0] with gentle curve
    v = (db + 48.0) / 38.0
    if v <= 0.0:
        return 0.0
    if v >= 1.0:
        return 1.0
    return v ** 0.85


def main():
    wav_path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
        "~/.local/state/omarchy-dictation-cornerstone/recording.wav"
    )
    smooth_level = 0.0
    history = [0.0] * SUB_WINDOWS
    last_size = 0
    stale_ticks = 0
    phase = 0.0

    while True:
        raw_level = 0.0
        sub_levels = None
        try:
            st = os.stat(wav_path)
            size = st.st_size
            if size > 44 and size != last_size:
                stale_ticks = 0
                last_size = size
                read_bytes = min(CHUNK_BYTES, size - 44)
                read_bytes -= read_bytes % 2
                if read_bytes >= 32:
                    with open(wav_path, "rb") as f:
                        f.seek(size - read_bytes)
                        buf = f.read(read_bytes)
                    samples = struct.unpack(f"<{len(buf) // 2}h", buf)
                    raw_level = rms_norm(samples)
                    step = max(1, len(samples) // SUB_WINDOWS)
                    sub_levels = []
                    for i in range(SUB_WINDOWS):
                        seg = samples[i * step:(i + 1) * step]
                        sub_levels.append(rms_norm(seg))
            else:
                stale_ticks += 1
        except OSError:
            stale_ticks += 1

        # Smooth attack / gentle release
        if raw_level > smooth_level:
            smooth_level = smooth_level * 0.35 + raw_level * 0.65
        else:
            smooth_level = smooth_level * 0.78 + raw_level * 0.22

        phase += 0.28
        if sub_levels is not None:
            for i in range(SUB_WINDOWS):
                target = sub_levels[i]
                if target > history[i]:
                    history[i] = history[i] * 0.35 + target * 0.65
                else:
                    history[i] = history[i] * 0.72 + target * 0.28
        else:
            for i in range(SUB_WINDOWS):
                history[i] *= 0.78

        # Build 13 symmetrical bars with subtle idle breathing floor
        mid = NUM_BARS // 2
        bars = []
        for idx in range(NUM_BARS):
            dist = abs(idx - mid)
            falloff = 1.0 - (dist / (mid + 1.5)) * 0.45
            idle_breath = 0.09 + 0.05 * (0.5 + 0.5 * math.sin(phase - dist * 0.55))
            energy = history[min(dist, SUB_WINDOWS - 1)] * falloff
            # Blend center energy slightly outward for cohesive pulse
            energy = energy * 0.72 + smooth_level * falloff * 0.28
            val = max(idle_breath, min(1.0, idle_breath + energy * 0.92))
            bars.append(val)

        out = " ".join(f"{v:.3f}" for v in [smooth_level] + bars)
        try:
            sys.stdout.write(out + "\n")
            sys.stdout.flush()
        except BrokenPipeError:
            return 0

        time.sleep(0.04)


if __name__ == "__main__":
    sys.exit(main())
