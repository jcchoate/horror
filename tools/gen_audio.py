#!/usr/bin/env python3
"""Generate all WAV assets for the Backrooms horror game using numpy DSP.

All outputs are mono 44.1 kHz 16-bit PCM. Loops are built on exact integer
periods with circular filtering/blending so restarting them is seamless.
"""
import os
import wave
import numpy as np

SR = 44100
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "sfx")
rng = np.random.default_rng(31337)


def soft_limit(x, drive=1.0):
    x = x * drive
    peak = np.max(np.abs(x))
    if peak > 1e-9:
        x = np.tanh(x)
        x = x / max(1.0, np.max(np.abs(x)))
    return x


def write_wav(name, samples, peak=0.9):
    a = np.asarray(samples, dtype=np.float64)
    m = float(np.max(np.abs(a)))
    if m > 1e-9:
        a = a / m
    a = np.clip(a * peak, -1.0, 1.0)
    pcm = (a * 32767.0).astype("<i2")
    os.makedirs(OUT, exist_ok=True)
    with wave.open(os.path.join(OUT, name), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())
    print(f"wrote {name:24s} {len(a) / SR:5.2f}s")


def biquad(x, kind, freq, q=0.707, sr=SR):
    w0 = 2.0 * np.pi * min(freq, sr * 0.45) / sr
    cos_w = np.cos(w0)
    sin_w = np.sin(w0)
    alpha = sin_w / (2.0 * max(q, 0.05))
    if kind == "lp":
        b0 = (1.0 - cos_w) * 0.5
        b1 = 1.0 - cos_w
        b2 = b0
    elif kind == "hp":
        b0 = (1.0 + cos_w) * 0.5
        b1 = -(1.0 + cos_w)
        b2 = b0
    elif kind == "bp":
        b0 = alpha
        b1 = 0.0
        b2 = -alpha
    else:
        raise ValueError(kind)
    a0 = 1.0 + alpha
    a1 = -2.0 * cos_w / a0
    a2 = (1.0 - alpha) / a0
    b0 /= a0
    b1 /= a0
    b2 /= a0

    y = np.empty_like(x)
    x1 = x2 = y1 = y2 = 0.0
    for i in range(len(x)):
        x0 = float(x[i])
        y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        y[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return y


def dark_reverb(x, wet=0.28, decay=0.45):
    """Simple multi-tap dark corridor slapback/reverb without SciPy."""
    taps = [
        (int(0.029 * SR), 0.55 * decay),
        (int(0.047 * SR), 0.42 * decay),
        (int(0.079 * SR), 0.32 * decay),
        (int(0.123 * SR), 0.24 * decay),
        (int(0.181 * SR), 0.16 * decay),
    ]
    rev = np.zeros_like(x)
    for d, g in taps:
        if d < len(x):
            rev[d:] += x[:-d] * g
    rev = biquad(rev, "lp", 1800.0, 0.7)
    return x * (1.0 - wet * 0.4) + rev * wet


def seamless_noise(n, f_lo, f_hi, q=0.8):
    """Generate bandpassed noise that loops seamlessly via circular crossfade."""
    raw = rng.uniform(-1.0, 1.0, n + SR)
    filt = biquad(biquad(raw, "hp", f_lo, q), "lp", f_hi, q)
    # Crossfade the tail back into the head so loop wrap is click-free
    fade_len = min(n // 4, int(0.4 * SR))
    core = filt[SR // 2 : SR // 2 + n].copy()
    tail = filt[SR // 2 + n : SR // 2 + n + fade_len]
    if len(tail) == fade_len:
        w = np.linspace(0.0, 1.0, fade_len)
        core[:fade_len] = core[:fade_len] * w + tail * (1.0 - w)
    return core


def backrooms_hum():
    """Seamless 8s oppressive fluorescent ballast drone + subterranean rumble."""
    dur = 8.0
    n = int(SR * dur)
    t = np.arange(n) / SR
    # Integer cycles over 8s so phase wraps cleanly to 0 at loop end
    buzz = (
        0.46 * np.sin(2 * np.pi * 60.0 * t)
        + 0.20 * np.sin(2 * np.pi * 59.875 * t + 0.4)
        + 0.18 * np.sin(2 * np.pi * 120.0 * t + 0.9)
        + 0.10 * np.sin(2 * np.pi * 180.0 * t)
        + 0.06 * np.sin(2 * np.pi * 240.0 * t)
    )
    # Deep oppressive sub pressure
    sub = 0.48 * np.sin(2 * np.pi * 36.0 * t) + 0.22 * np.sin(2 * np.pi * 36.25 * t)
    # Unstable ballast hiss / air handling drone (circular loop)
    air = seamless_noise(n, 140.0, 950.0, 0.7)
    hiss = seamless_noise(n, 1800.0, 4200.0, 1.0)
    wobble = 0.88 + 0.12 * np.sin(2 * np.pi * 0.25 * t) * np.sin(2 * np.pi * 0.375 * t + 0.8)
    s = (buzz * 0.55 + sub * 0.65) * wobble + air * 0.38 + hiss * 0.06
    return soft_limit(s, 1.15)


def guttural_growl(t, f0_curve, air_noise, lp_hz=820.0, formants=(135.0, 280.0, 520.0)):
    """Organic deep predator throat growl without impulse clicking or robotic AM tones."""
    n = len(t)
    # Slow organic pitch instability (never high-rate clicking)
    jitter = biquad(rng.uniform(-1.0, 1.0, n), "lp", 16.0, 0.7)
    f = np.maximum(24.0, f0_curve + 5.5 * jitter)
    ph = 2.0 * np.pi * np.cumsum(f) / SR
    # Smooth glottal wave (warm low harmonics without sharp impulse spikes)
    glottal = np.tanh(1.6 * (np.sin(ph) + 0.52 * np.sin(2.0 * ph + 0.4) + 0.24 * np.sin(3.0 * ph + 0.9)))
    throat = glottal * 0.75 + air_noise * 0.65
    f1, f2, f3 = formants
    body = (
        biquad(throat, "bp", f1, 1.6) * 1.15
        + biquad(throat, "bp", f2, 1.7) * 0.85
        + biquad(throat, "bp", f3, 1.8) * 0.45
    )
    return biquad(np.tanh(1.4 * body), "lp", lp_hz, 0.75)


def tension_drone():
    """Seamless 8s oppressive subterranean rumble & dark shifting dread (zero electric hum)."""
    dur = 8.0
    n = int(SR * dur)
    t = np.arange(n) / SR

    # Very low drifting sub-bass rumble (32..46 Hz exact 1/8 Hz multiples for seamless loop)
    sub = (
        0.55 * np.sin(2 * np.pi * 34.0 * t)
        + 0.42 * np.sin(2 * np.pi * 36.25 * t + 0.8)
        + 0.30 * np.sin(2 * np.pi * 44.5 * t + 1.9)
    )
    # Dark filtered air pressure & faint bowed low chest resonance (< 280 Hz)
    rumble_air = seamless_noise(n, 45.0, 240.0, 1.1)
    throat_air = seamless_noise(n, 140.0, 460.0, 1.4)
    swell = 0.68 + 0.32 * np.sin(2 * np.pi * 0.25 * t)
    pulse = 0.84 + 0.16 * np.sin(2 * np.pi * 0.875 * t + 0.6)
    s = (sub * 0.65 + rumble_air * 0.55 + throat_air * 0.25) * swell * pulse
    return soft_limit(biquad(s, "lp", 420.0, 0.75), 1.25)


def mon_step_patrol():
    """Single 0.48s heavy muted crawl thud + low palm/knee carpet drag (zero bright clicking)."""
    n = int(SR * 0.48)
    t = np.arange(n) / SR
    phase = 2 * np.pi * np.cumsum(26.0 + 38.0 * np.exp(-28.0 * t)) / SR
    thud = np.sin(phase) * np.exp(-15.0 * t) * (1.0 - np.exp(-140.0 * t))
    drag = biquad(biquad(rng.uniform(-1, 1, n), "hp", 85.0), "lp", 460.0)
    drag *= np.exp(-10.0 * np.maximum(0.0, t - 0.02)) * (1.0 - np.exp(-80.0 * t))
    knuckle = biquad(rng.uniform(-1, 1, n), "bp", 280.0, 1.6) * np.exp(-32.0 * np.maximum(0.0, t - 0.04)) * (t >= 0.04)
    s = thud * 1.10 + drag * 0.60 + knuckle * 0.22
    return soft_limit(dark_reverb(s, wet=0.26, decay=0.42), 1.3)


def mon_step_fast():
    """Single 0.30s heavy subterranean sprint footfall with dark hallway thump."""
    n = int(SR * 0.30)
    t = np.arange(n) / SR
    phase = 2 * np.pi * np.cumsum(26.0 + 78.0 * np.exp(-36.0 * t)) / SR
    slam = np.sin(phase) * np.exp(-18.0 * t) * (1.0 - np.exp(-280.0 * t))
    slap = biquad(biquad(rng.uniform(-1, 1, n), "hp", 140.0), "lp", 1050.0) * np.exp(-24.0 * t)
    scuff = biquad(biquad(rng.uniform(-1, 1, n), "hp", 240.0), "lp", 880.0) * np.exp(-14.0 * t)
    s = slam * 1.25 + slap * 0.65 + scuff * 0.30
    return soft_limit(dark_reverb(s, wet=0.30, decay=0.45), 1.45)


def mon_breath():
    """Seamless 6s deep wet guttural predator breathing & low chest growl (zero clicking)."""
    dur = 6.0
    n = int(SR * dur)
    t = np.arange(n) / SR
    air = seamless_noise(n, 75.0, 680.0, 0.85)
    # Deep 38..44 Hz chest growl on integer period multiples for seamless looping
    f0 = 40.0 + 4.0 * np.sin(2 * np.pi * (1.0 / 3.0) * t)
    ph = 2.0 * np.pi * np.cumsum(f0) / SR
    wobble = seamless_noise(n, 8.0, 32.0, 0.8)
    glottal = np.tanh(1.5 * (np.sin(ph + 0.5 * wobble) + 0.55 * np.sin(2 * ph + 0.4) + 0.25 * np.sin(3 * ph + 0.9)))
    growl = (
        biquad(glottal + 0.6 * air, "bp", 125.0, 1.5) * 1.15
        + biquad(glottal + 0.7 * air, "bp", 255.0, 1.6) * 0.75
        + biquad(air, "bp", 480.0, 1.5) * 0.40
    )
    growl = biquad(np.tanh(1.3 * growl), "lp", 720.0, 0.75)

    # Two slow heavy ragged breaths (low breathy inhale + deep guttural exhale growl)
    inhale_env = np.zeros(n)
    exhale_env = np.zeros(n)
    for offset in (0.15, 3.15):
        lt = (t - offset) % dur
        inhale = np.where((lt >= 0.0) & (lt < 1.10), np.maximum(0.0, np.sin(np.pi * lt / 1.10)) ** 1.5, 0.0)
        et = lt - 1.28
        exhale = np.where((et >= 0.0) & (et < 1.45), np.exp(-1.5 * np.maximum(0.0, et)) * np.sin(np.pi * np.clip(et / 1.45, 0, 1)) ** 0.75, 0.0)
        inhale_env += inhale
        exhale_env += exhale

    s = (air * 0.70 + growl * 0.35) * inhale_env + (growl * 1.15 + air * 0.45) * exhale_env
    return soft_limit(s, 1.35)


def heartbeat():
    """1.0s visceral chest-thump lub-dub in the first 0.38s (zero tail click)."""
    n = SR
    t = np.arange(n) / SR
    out = np.zeros(n)
    for delay, f0, f1, amp in ((0.0, 68.0, 31.0, 1.0), (0.21, 56.0, 28.0, 0.72)):
        lt = np.maximum(0.0, t - delay)
        active = (t >= delay) & (lt < 0.20)
        ph = 2 * np.pi * np.cumsum(f1 + (f0 - f1) * np.exp(-34.0 * lt)) / SR
        thump = np.sin(ph) * np.exp(-18.0 * lt) * (1.0 - np.exp(-160.0 * lt))
        rush = biquad(rng.uniform(-1, 1, n), "lp", 180.0) * np.exp(-24.0 * lt)
        out += np.where(active, (thump * 0.95 + rush * 0.45) * amp, 0.0)
    out = biquad(out, "lp", 210.0, 0.8)
    # Clean fade out by 0.42s so high-BPM early seek(0) restarts stay click-free
    fade = np.clip((0.42 - t) / 0.05, 0.0, 1.0)
    return soft_limit(out * fade, 1.25)


def sprint_noise():
    """Seamless 1.6s loop of 4 muffled human running steps on damp carpet."""
    dur = 1.6
    n = int(SR * dur)
    t = np.arange(n) / SR
    out = np.zeros(n)
    for k in range(4):
        step_t = k * 0.40
        lt = (t - step_t) % dur
        ph = 2 * np.pi * np.cumsum(42.0 + 55.0 * np.exp(-38.0 * lt)) / SR
        heel = np.sin(ph) * np.exp(-26.0 * lt) * (1.0 - np.exp(-220.0 * lt))
        scuff = biquad(biquad(rng.uniform(-1, 1, n), "hp", 320.0), "lp", 1700.0) * np.exp(-22.0 * lt)
        out += (heel * 0.80 + scuff * 0.60) * (lt < 0.28)
    return soft_limit(out, 1.2)


def player_breath():
    """Seamless 4s loop of exhausted heavy human breathing & panicked panting."""
    dur = 4.0
    n = int(SR * dur)
    t = np.arange(n) / SR
    inhale_air = seamless_noise(n, 480.0, 2200.0, 1.3)
    exhale_air = seamless_noise(n, 240.0, 1400.0, 1.0)
    # Soft chest/throat sigh tone on exhale
    sigh_tone = biquad(seamless_noise(n, 160.0, 520.0, 2.0), "lp", 550.0)
    out = np.zeros(n)
    for k in range(4):
        lt = (t - k * 1.0) % dur
        # Quick sharp inhale (0..0.34s)
        in_w = np.where((lt >= 0.0) & (lt < 0.34), np.maximum(0.0, np.sin(np.pi * lt / 0.34)) ** 1.3, 0.0)
        # Shaky heavy exhale (0.40..0.92s)
        et = lt - 0.40
        ex_w = np.where((et >= 0.0) & (et < 0.52), np.exp(-2.6 * np.maximum(0.0, et)) * np.maximum(0.0, np.sin(np.pi * np.clip(et / 0.52, 0.0, 1.0))) ** 0.75, 0.0)
        out += inhale_air * in_w * 0.65 + (exhale_air * 0.85 + sigh_tone * 0.45) * ex_w
    return soft_limit(out, 1.2)


def hunt_cue():
    """1.55s terrifying discovery sting: deep sub drop + heavy guttural predator snarl."""
    n = int(SR * 1.55)
    t = np.arange(n) / SR
    sub_ph = 2 * np.pi * np.cumsum(25.0 + 62.0 * np.exp(-12.0 * t)) / SR
    sub = np.sin(sub_ph) * np.exp(-2.6 * t) * (1.0 - np.exp(-200.0 * t))
    air = biquad(biquad(rng.uniform(-1.0, 1.0, n), "hp", 95.0), "lp", 900.0)
    snarl = guttural_growl(t, 64.0 - 26.0 * (t / 1.55), air, lp_hz=980.0, formants=(135.0, 290.0, 560.0))
    snarl *= np.exp(-2.0 * t) * (1.0 - np.exp(-45.0 * t))
    s = sub * 1.15 + snarl * 1.15
    return soft_limit(dark_reverb(s, wet=0.36, decay=0.62), 1.45)


def jumpscare():
    """2.3s crushing sub slam + deep guttural beast roar (zero high digital/computer scream)."""
    n = int(SR * 2.3)
    t = np.arange(n) / SR
    sub_ph = 2 * np.pi * np.cumsum(22.0 + 82.0 * np.exp(-15.0 * t)) / SR
    boom = np.sin(sub_ph) * np.exp(-2.0 * t) * (1.0 - np.exp(-380.0 * t))
    air = biquad(biquad(rng.uniform(-1.0, 1.0, n), "hp", 90.0), "lp", 1150.0)
    # Deep beast roar sweeping 115 Hz -> 50 Hz layered with sub-octave chest growl
    roar_hi = guttural_growl(t, 50.0 + 65.0 * np.exp(-2.2 * t), air, lp_hz=1200.0, formants=(155.0, 340.0, 640.0))
    roar_lo = guttural_growl(t, 28.0 + 32.0 * np.exp(-1.8 * t), air, lp_hz=760.0, formants=(110.0, 230.0, 420.0))
    env = np.where(t < 1.25, np.exp(-0.95 * t), np.exp(-0.95 * 1.25 - 4.8 * (t - 1.25)))
    env *= 1.0 - np.exp(-140.0 * t)
    s = boom * 1.25 + (roar_hi * 0.85 + roar_lo * 1.10) * env
    return soft_limit(dark_reverb(s, wet=0.38, decay=0.65), 1.65)


def breaker_clunk():
    """0.80s heavy matte steel breaker lever slam + short electrical arc crackle."""
    n = int(SR * 0.80)
    t = np.arange(n) / SR
    ph = 2 * np.pi * np.cumsum(46.0 + 90.0 * np.exp(-48.0 * t)) / SR
    thud = np.sin(ph) * np.exp(-20.0 * t) * (1.0 - np.exp(-420.0 * t))
    clack = biquad(rng.uniform(-1, 1, n), "bp", 1650.0, 1.6) * np.exp(-70.0 * t)
    # Damped enclosure knock instead of musical sine bell ringing
    cab = biquad(rng.uniform(-1, 1, n), "bp", 240.0, 2.5) * np.exp(-26.0 * t)
    at = np.maximum(0.0, t - 0.04)
    sparks = biquad(rng.uniform(-1, 1, n), "hp", 2200.0)
    sparks *= (rng.uniform(0, 1, n) > 0.78) * np.exp(-9.0 * at) * (t >= 0.04)
    hum60 = (0.30 * np.sin(2 * np.pi * 120.0 * t) + 0.16 * np.sin(2 * np.pi * 240.0 * t)) * np.exp(-4.5 * at) * (t >= 0.04)
    s = thud * 1.10 + clack * 0.90 + cab * 0.70 + sparks * 0.60 + hum60 * 0.35
    return soft_limit(dark_reverb(s, wet=0.22, decay=0.35), 1.35)


def splash():
    """0.65s muddy puddle foot-splat & water spray (pure turbulence, zero tonal bloops)."""
    n = int(SR * 0.65)
    t = np.arange(n) / SR
    raw = rng.uniform(-1.0, 1.0, n)
    ph = 2 * np.pi * np.cumsum(38.0 + 58.0 * np.exp(-36.0 * t)) / SR
    slap = np.sin(ph) * np.exp(-25.0 * t)
    slosh = biquad(biquad(raw, "hp", 180.0), "lp", 750.0) * np.exp(-6.5 * t)
    spray_mid = biquad(biquad(raw, "hp", 750.0), "lp", 2600.0) * np.exp(-8.5 * t)
    spray_hi = biquad(biquad(raw, "hp", 2200.0), "lp", 6200.0) * np.exp(-12.5 * t)
    # Turbulent water splatter bursts (short filtered noise puffs, zero pitched sine chirps)
    burst = np.zeros(n)
    for pos in rng.integers(int(0.015 * SR), int(0.32 * SR), size=14):
        L = min(int(0.032 * SR), n - pos)
        w = np.exp(-np.arange(L) / (0.008 * SR))
        burst[pos : pos + L] += biquad(rng.uniform(-1, 1, L), "bp", float(rng.uniform(450.0, 1400.0)), 1.4) * w * rng.uniform(0.3, 0.7)
    s = slap * 0.65 + slosh * 0.75 + spray_mid * 0.80 + spray_hi * 0.55 + burst * 0.50
    return soft_limit(dark_reverb(s, wet=0.24, decay=0.34), 1.30)


def crunch():
    """0.70s realistic dry creaking wood floorboard (stick-slip wood friction + body knock)."""
    n = int(SR * 0.70)
    t = np.arange(n) / SR
    # 1. Soft wood board heel-settle knock at weight transfer (0..0.08s)
    knock_ph = 2 * np.pi * np.cumsum(68.0 + 62.0 * np.exp(-42.0 * t)) / SR
    knock = np.sin(knock_ph) * np.exp(-28.0 * t) * (1.0 - np.exp(-240.0 * t))
    knock += biquad(rng.uniform(-1, 1, n), "bp", 220.0, 1.8) * np.exp(-32.0 * t) * 0.55

    # 2. Asymmetric stick-slip wood friction impulse train:
    #    Phase 1 (0.03..0.34s): board bends down (rate slows 42 Hz -> 16 Hz)
    #    Phase 2 (0.36..0.58s): weight shifts / wood groans back (28 Hz -> 11 Hz)
    impulses = np.zeros(n)
    for start_t, end_t, f_start, f_end, amp_scale in (
        (0.025, 0.34, 42.0, 15.0, 1.00),
        (0.355, 0.58, 28.0, 10.5, 0.72),
    ):
        cur = start_t
        while cur < end_t:
            u = (cur - start_t) / max(end_t - start_t, 1e-4)
            rate = f_start + (f_end - f_start) * (u ** 0.85)
            idx = int(cur * SR)
            if idx < n:
                # Sharp asymmetric stick-slip wood snap + tiny random grain micro-jitter
                impulses[idx] += amp_scale * float(rng.uniform(0.70, 1.25)) * np.sin(np.pi * max(0.05, min(0.95, u))) ** 0.45
            step = (1.0 / max(rate, 6.0)) * float(rng.uniform(0.84, 1.18))
            cur += step

    # Excite natural wooden plank resonant cavities + dry grain friction
    wood_low = biquad(impulses, "bp", 290.0, 3.8)
    wood_mid = biquad(impulses, "bp", 560.0, 4.4)
    wood_hi = biquad(impulses, "bp", 1040.0, 3.6)
    grain_noise = biquad(rng.uniform(-1, 1, n), "bp", 1850.0, 1.5)
    # Gate grain friction onto each slip moment so it grates naturally like aged pine
    slip_env = np.minimum(1.0, biquad(np.abs(impulses), "lp", 42.0) * 6.5)
    creak = wood_low * 1.05 + wood_mid * 0.90 + wood_hi * 0.55 + grain_noise * slip_env * 0.38

    s = knock * 0.70 + creak * 1.15
    return soft_limit(dark_reverb(s, wet=0.22, decay=0.35), 1.45)


def exit_buzzer():
    """4.0s gritty industrial klaxon / relay alarm (3 mechanical buzzing pulses)."""
    n = int(SR * 4.0)
    t = np.arange(n) / SR
    raw = rng.uniform(-1, 1, n)
    # 60 Hz AC armature rattle + gritty brass diaphragm harmonics
    buzz = (
        0.50 * np.sin(2 * np.pi * 120.0 * t)
        + 0.38 * np.sin(2 * np.pi * 180.0 * t)
        + 0.25 * np.sin(2 * np.pi * 240.0 * t)
        + 0.18 * biquad(raw, "bp", 520.0, 2.0)
    )
    horn = biquad(np.tanh(2.2 * buzz), "lp", 1600.0)
    pulse = np.zeros(n)
    clacks = np.zeros(n)
    for start in (0.05, 1.25, 2.45):
        lt = t - start
        gate = np.where((lt >= 0.0) & (lt < 0.85), 1.0, 0.0)
        fade = np.minimum(1.0, np.maximum(0.0, lt) * 40.0) * np.minimum(1.0, np.maximum(0.0, 0.85 - lt) * 24.0)
        pulse += gate * fade
        clacks += np.where((lt >= 0.0) & (lt < 0.03), biquad(raw, "bp", 1900.0, 2.0) * np.exp(-160.0 * np.maximum(0.0, lt)), 0.0)
    s = horn * pulse + clacks * 0.45
    return soft_limit(dark_reverb(s, wet=0.40, decay=0.65), 1.25)


def flash_click():
    """0.10s tactile mechanical flashlight switch click."""
    n = int(SR * 0.10)
    t = np.arange(n) / SR
    raw = rng.uniform(-1.0, 1.0, n)
    snap1 = biquad(raw, "bp", 2600.0, 1.8) * np.exp(-260.0 * t)
    snap2_t = np.maximum(0.0, t - 0.022)
    snap2 = biquad(raw, "bp", 3400.0, 2.2) * np.exp(-300.0 * snap2_t) * (t >= 0.022)
    body = np.sin(2 * np.pi * 280.0 * t) * np.exp(-120.0 * t) * 0.25
    return soft_limit(snap1 * 0.9 + snap2 * 0.65 + body, 1.3)


def ambient_creep():
    """3.2s distant eerie structural wood/metal settle + faint hallway draft + pipe knock."""
    n = int(SR * 3.2)
    t = np.arange(n) / SR
    raw = rng.uniform(-1.0, 1.0, n)
    draft = biquad(biquad(raw, "hp", 180.0), "lp", 720.0)
    # Slow stick-slip distant beam groan across t=0.4..2.5s
    impulses = np.zeros(n)
    cur = 0.45
    while cur < 2.45:
        idx = int(cur * SR)
        if idx < n:
            u = (cur - 0.45) / 2.0
            impulses[idx] += np.sin(np.pi * u) * float(rng.uniform(0.6, 1.2))
        cur += float(rng.uniform(0.045, 0.095))
    groan = biquad(impulses, "bp", 195.0, 4.5) * 0.9 + biquad(impulses, "bp", 360.0, 4.0) * 0.55
    # Distant hollow pipe clank around t=1.65s
    pt = np.maximum(0.0, t - 1.65)
    knock = np.where(t >= 1.65, biquad(raw, "bp", 340.0, 5.5) * np.exp(-12.0 * pt) + 0.25 * np.sin(2 * np.pi * 118.0 * pt) * np.exp(-9.0 * pt), 0.0)
    env = np.sin(np.pi * (t / 3.2)) ** 1.1
    return soft_limit(dark_reverb((draft * 0.35 + groan * 1.10 + knock * 0.45) * env, wet=0.58, decay=0.82), 1.20)


def main():
    write_wav("backroomsHum.wav", backrooms_hum(), 0.42)
    write_wav("tensionDrone.wav", tension_drone(), 0.44)
    write_wav("monStepPatrol.wav", mon_step_patrol(), 0.82)
    write_wav("monStepFast.wav", mon_step_fast(), 0.92)
    write_wav("monBreath.wav", mon_breath(), 0.78)
    write_wav("heartbeat.wav", heartbeat(), 0.88)
    write_wav("sprintNoise.wav", sprint_noise(), 0.58)
    write_wav("playerBreath.wav", player_breath(), 0.68)
    write_wav("huntCue.wav", hunt_cue(), 0.88)
    write_wav("breakerClunk.wav", breaker_clunk(), 0.88)
    write_wav("splash.wav", splash(), 0.82)
    write_wav("crunch.wav", crunch(), 0.85)
    write_wav("exitBuzzer.wav", exit_buzzer(), 0.72)
    write_wav("jumpscare.wav", jumpscare(), 0.94)
    write_wav("flashClick.wav", flash_click(), 0.75)
    write_wav("ambientCreep.wav", ambient_creep(), 0.60)


if __name__ == "__main__":
    main()
