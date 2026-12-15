#!/usr/bin/env python3
"""Generate a slow, creepy felt-piano loop for the title screen (zero static noise)."""
import os
import wave
import numpy as np

SR = 44100
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "sfx", "titlePiano.wav")

# Exact 32.0s seamless loop at 60 BPM (8 bars of 4/4)
LOOP_SEC = 32.0
N = int(SR * LOOP_SEC)

NOTE_MAP = {
    "A1": 55.00, "Bb1": 58.27, "B1": 61.74, "C2": 65.41, "C#2": 69.30, "D2": 73.42,
    "Eb2": 77.78, "E2": 82.41, "F2": 87.31, "G2": 98.00, "Ab2": 103.83, "A2": 110.00,
    "Bb2": 116.54, "C3": 130.81, "C#3": 138.59, "D3": 146.83, "Eb3": 155.56,
    "E3": 164.81, "F3": 174.61, "G3": 196.00, "Ab3": 207.65, "A3": 220.00,
    "Bb3": 233.08, "C4": 261.63, "C#4": 277.18, "D4": 293.66, "Eb4": 311.13,
    "E4": 329.63, "F4": 349.23, "F#4": 369.99, "G4": 392.00, "Ab4": 415.30,
    "A4": 440.00, "Bb4": 466.16, "C5": 523.25, "C#5": 554.37, "D5": 587.33,
    "Eb5": 622.25, "E5": 659.25, "F5": 698.46,
}


def synth_felt_note(freq: float, dur: float, vel: float, detune_seed: float) -> np.ndarray:
    """Pure deterministic additive felt piano voice + soft wood hammer thump (zero noise)."""
    n_s = int(SR * dur)
    t = np.arange(n_s, dtype=np.float64) / SR
    out = np.zeros(n_s, dtype=np.float64)

    # Felt hammer envelope: gentle bloom (~9 ms) and smooth natural string decay
    atk = 1.0 - np.exp(-t / 0.009)
    fade_out = np.clip((dur - t) / 0.14, 0.0, 1.0)
    fade_out = fade_out * fade_out * (3.0 - 2.0 * fade_out)

    # Slight treble brightness rolloff + stiff-string inharmonicity
    B = 0.00018 * (freq / 261.63) ** 0.7
    decay_base = 1.65 + (220.0 / max(freq, 55.0)) ** 0.65 * 2.1

    harm_weights = [1.0, 0.44, 0.21, 0.10, 0.045, 0.020, 0.009]
    for k, w in enumerate(harm_weights, start=1):
        fk = freq * k * np.sqrt(1.0 + B * k * k)
        if fk > 4200.0:
            continue
        # Darker felt tone on softer velocities; high harmonics decay faster
        k_decay = decay_base / (1.0 + 0.42 * (k - 1))
        h_env = np.exp(-t / k_decay)
        ph = (detune_seed * k * 1.73) % (2.0 * np.pi)
        # Dual unison strings subtly detuned for eerie cold acoustic chorus
        det = 1.0 + (0.00075 if k <= 3 else 0.00035) * np.sin(detune_seed + k)
        tone = 0.62 * np.sin(2.0 * np.pi * fk * t + ph) + 0.38 * np.sin(2.0 * np.pi * fk * det * t + ph * 0.5)
        w_vel = w * (0.45 + 0.55 * vel) if k > 1 else w
        out += w_vel * h_env * tone

    # Soft deterministic felt hammer thump (65-140 Hz pure damped transient, no noise)
    thump_f = max(58.0, min(145.0, freq * 0.42))
    thump = 0.055 * vel * np.sin(2.0 * np.pi * thump_f * t) * np.exp(-t / 0.022)
    return (out * atk + thump) * fade_out * vel


def circular_room_reverb(dry: np.ndarray) -> np.ndarray:
    """Clean multi-tap dark hall reverb wrapped circularly around N so the loop has zero seam."""
    taps = [
        (0.053, 0.20),
        (0.117, 0.17),
        (0.193, 0.14),
        (0.289, 0.12),
        (0.411, 0.095),
        (0.563, 0.075),
        (0.743, 0.055),
        (0.953, 0.040),
        (1.217, 0.028),
        (1.523, 0.018),
    ]
    wet = np.zeros_like(dry)
    # Pre-soften dry via 1-pole zero-phase lowpass approximation for dark distant hall feel
    soft = np.empty_like(dry)
    a = 0.12
    acc = float(dry[-1])
    for i in range(len(dry)):
        acc = acc + a * (dry[i] - acc)
        soft[i] = acc
    for _pass in range(2):
        acc = float(soft[-1])
        for i in range(len(soft) - 1, -1, -1):
            acc = acc + a * (soft[i] - acc)
            soft[i] = acc

    for idx, (delay_s, gain) in enumerate(taps):
        shift = int(delay_s * SR) % len(dry)
        sign = 1.0 if (idx % 2 == 0) else -0.88
        wet += sign * gain * np.roll(soft, shift)
    return dry * 0.80 + wet * 0.56


def compose():
    buf = np.zeros(N, dtype=np.float64)

    # Haunting sparse D minor / Phrygian-tinged dark progression at 60 BPM (1 beat = 1.0s)
    # Bar 1-2 (0..8s): Dm(add9)
    # Bar 3-4 (8..16s): Bbmaj7 / Eb dissonance
    # Bar 5-6 (16..24s): Gm6 -> E°7 shimmer
    # Bar 7-8 (24..32s): A7sus4 -> A7(b9) unresolved eerie cadence back to Dm
    events = [
        # (start_sec, note, dur_sec, vel)
        # Bar 1: deep sparse bass + high lonely motif
        (0.00, "D2", 5.8, 0.68),
        (0.06, "D3", 5.5, 0.44),
        (1.00, "A4", 4.2, 0.54),
        (2.50, "F4", 3.6, 0.48),
        (3.50, "E4", 3.2, 0.42),

        # Bar 2: unsettling minor-2nd color (Eb5 high ghost note)
        (4.00, "A2", 4.2, 0.36),
        (5.00, "D4", 3.4, 0.45),
        (6.40, "Eb4", 2.8, 0.38),
        (7.30, "D4", 2.5, 0.34),

        # Bar 3: Bb1 warm sub-bass + descending minor third
        (8.00, "Bb1", 5.6, 0.64),
        (8.08, "Bb2", 5.2, 0.40),
        (9.00, "F4", 3.8, 0.52),
        (10.50, "A4", 3.6, 0.48),
        (11.60, "D5", 3.4, 0.45),

        # Bar 4: delicate pause then cold tritone drop
        (13.00, "Bb4", 3.2, 0.42),
        (14.50, "E4", 3.6, 0.46),

        # Bar 5: Gm dark stillness
        (16.00, "G2", 5.4, 0.64),
        (16.07, "D3", 5.0, 0.38),
        (17.10, "Bb4", 3.8, 0.52),
        (18.60, "G4", 3.4, 0.44),
        (19.60, "F#4", 3.0, 0.36),

        # Bar 6: hollow octaves + creeping chromatic rise
        (20.50, "E3", 4.0, 0.40),
        (21.40, "G4", 3.2, 0.43),
        (22.60, "Ab4", 2.9, 0.45),

        # Bar 7: A7(b9) eerie suspension (A - Bb - C# - E)
        (24.00, "A1", 6.2, 0.66),
        (24.07, "A2", 5.8, 0.40),
        (25.00, "E4", 4.0, 0.46),
        (26.20, "C#5", 3.8, 0.44),
        (27.60, "Bb4", 3.6, 0.42),

        # Bar 8: fragile high chime lingering cleanly across the loop boundary
        (29.00, "A4", 4.2, 0.38),
        (30.40, "E4", 3.6, 0.30),
    ]

    for idx, (t0, note_name, dur, vel) in enumerate(events):
        freq = NOTE_MAP[note_name]
        voice = synth_felt_note(freq, dur, vel, detune_seed=0.7 * (idx + 1))
        s0 = int(round(t0 * SR))
        # Wrap tail circularly around N so loop restart is 100% click-free
        end = s0 + len(voice)
        if end <= N:
            buf[s0:end] += voice
        else:
            head = N - s0
            buf[s0:N] += voice[:head]
            rem = len(voice) - head
            buf[:rem] += voice[head:]

    buf = circular_room_reverb(buf)
    # Remove any sub-hertz DC offset cleanly
    buf -= np.mean(buf)
    peak = float(np.max(np.abs(buf)))
    if peak > 1e-9:
        buf = buf / peak * 0.72
    return buf


def main():
    samples = compose()
    pcm = (np.clip(samples, -1.0, 1.0) * 32767.0).astype("<i2")
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with wave.open(OUT, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())
    # Verify high-frequency floor & DC
    fft = np.abs(np.fft.rfft(samples))
    freqs = np.fft.rfftfreq(len(samples), 1.0 / SR)
    hf = float(np.mean(fft[freqs > 6000.0]))
    lf = float(np.mean(fft[(freqs >= 60.0) & (freqs <= 1200.0)]))
    print(f"wrote titlePiano.wav {len(samples) / SR:.2f}s peak={np.max(np.abs(samples)):.3f} dc={np.mean(samples):.6f} lf={lf:.2f} hf6k+={hf:.6f}")


if __name__ == "__main__":
    main()
