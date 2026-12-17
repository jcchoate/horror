#!/usr/bin/env python3
"""Generate crisp, non-choppy 3x2 texture atlas (assets/med_atlas.jpg) for rebuilt hospital props.

Atlas layout: 1536x1024 (3 cols x 2 rows of 512x512 tiles, 4px clamp gutters -> 504x504 inner).
Within each 504x504 inner tile (u in [0..1], v in [0..1], top-down):
  - Upper [0.00..0.68]: Prop-specific crisp vector graphics (LCD screens, IV labels, decals, seams)
  - Lower [0.70..1.00]: 8x2 clean material palette swatches (63x75 px each, padded inset)
"""

import math
import os
import subprocess
import cv2
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets")

TILE = 512
GUTTER = 4
INNER = TILE - 2 * GUTTER  # 504
COLS = 3
ROWS = 2
ATLAS_W = COLS * TILE      # 1536
ATLAS_H = ROWS * TILE      # 1024

# Palette (R, G, B) -> placed in 8x2 grid in v=[0.70..1.00]
PALETTE = [
    (214, 218, 224),  # 0: Off-white medical ABS plastic
    (168, 175, 184),  # 1: Light medical grey
    (48, 52, 60),     # 2: Dark anodized frame
    (28, 30, 35),     # 3: Rubber tire / bumper black
    (184, 192, 202),  # 4: Brushed stainless / chrome
    (24, 96, 180),    # 5: Stretcher royal-blue vinyl
    (206, 210, 215),  # 6: Crisp linen sheet / pillow
    (142, 150, 160),  # 7: ICU grey mattress vinyl
    (30, 118, 204),   # 8: Medical accent blue
    (24, 148, 96),    # 9: Surgical breathing bag green
    (222, 172, 34),   # 10: Sevoflurane amber-yellow
    (132, 58, 168),   # 11: Isoflurane purple
    (42, 144, 216),   # 12: Desflurane sky-blue
    (78, 86, 98),     # 13: Dark wire-mesh basket
    (194, 42, 46),    # 14: Red alarm / stop accent
    (186, 204, 214),  # 15: Frosted / clear acrylic
]


def rgb_to_bgr(c):
    return (int(c[2]), int(c[1]), int(c[0]))


def make_base_tile() -> np.ndarray:
    """Create 504x504 BGR tile with clean material swatches in v=[0.70..1.00]."""
    img = np.full((INNER, INNER, 3), 30, dtype=np.uint8)
    y0 = int(round(0.70 * INNER))
    row_h = (INNER - y0) // 2
    col_w = INNER // 8
    for idx, col in enumerate(PALETTE):
        r = idx // 8
        c = idx % 8
        x_a = c * col_w
        y_a = y0 + r * row_h
        x_b = INNER if c == 7 else (c + 1) * col_w
        y_b = INNER if r == 1 else (y_a + row_h)
        cv2.rectangle(img, (x_a, y_a), (x_b - 1, y_b - 1), rgb_to_bgr(col), -1)
        # Subtle micro-sheen / texture for brushed metal & basket mesh
        if idx == 4:  # Brushed steel subtle horizontal lines
            for yy in range(y_a + 2, y_b - 1, 3):
                cv2.line(img, (x_a + 1, yy), (x_b - 2, yy), rgb_to_bgr((172, 180, 190)), 1)
        elif idx == 13:  # Wire mesh subtle grid
            for yy in range(y_a + 4, y_b - 2, 7):
                cv2.line(img, (x_a + 1, yy), (x_b - 2, yy), rgb_to_bgr((56, 62, 72)), 1)
            for xx in range(x_a + 4, x_b - 2, 7):
                cv2.line(img, (xx, y_a + 1), (xx, y_b - 2), rgb_to_bgr((56, 62, 72)), 1)
    return img


def draw_ecg_wave(img, x0, x1, yc, amp, col_bgr, period=46, kind="ecg"):
    pts = []
    for x in range(x0, x1, 2):
        ph = ((x - x0) % period) / float(period)
        y = float(yc)
        if kind == "ecg":
            if 0.14 < ph < 0.22:
                y -= amp * 0.22 * math.sin((ph - 0.14) / 0.08 * math.pi)
            elif 0.30 < ph < 0.34:
                y += amp * 0.25
            elif 0.34 <= ph < 0.40:
                y -= amp * (1.0 - abs(ph - 0.37) / 0.03)
            elif 0.40 <= ph < 0.45:
                y += amp * 0.38
            elif 0.56 < ph < 0.72:
                y -= amp * 0.34 * math.sin((ph - 0.56) / 0.16 * math.pi)
        elif kind == "pleth":
            y -= amp * (0.55 * math.sin(ph * math.pi) ** 2 + 0.25 * math.sin(max(0.0, ph - 0.45) * math.pi * 2) ** 2)
        elif kind == "resp":
            y -= amp * 0.55 * math.sin(ph * 2.0 * math.pi)
        elif kind == "etco2":
            if ph < 0.15:
                y += amp * 0.4
            elif ph < 0.25:
                y += amp * (0.4 - 0.9 * (ph - 0.15) / 0.10)
            elif ph < 0.70:
                y -= amp * 0.5 + amp * 0.08 * (ph - 0.25)
            elif ph < 0.80:
                y += amp * (-0.5 + 0.9 * (ph - 0.70) / 0.10)
            else:
                y += amp * 0.4
        pts.append((x, int(round(y))))
    for i in range(len(pts) - 1):
        cv2.line(img, pts[i], pts[i + 1], col_bgr, 2, cv2.LINE_AA)


def draw_vitals_lcd(img, rx, ry, rw, rh, hr="72", spo2="98", nibp="120/80", header="ICU-04   MONITOR"):
    """Draw razor-sharp medical LCD monitor UI in (rx, ry, rw, rh)."""
    cv2.rectangle(img, (rx, ry), (rx + rw - 1, ry + rh - 1), (20, 16, 14), -1)
    cv2.rectangle(img, (rx + 2, ry + 2), (rx + rw - 3, ry + rh - 3), (42, 36, 32), 1)
    # Header bar
    hh = max(18, int(rh * 0.11))
    cv2.rectangle(img, (rx + 2, ry + 2), (rx + rw - 3, ry + hh), (55, 42, 26), -1)
    f_sc = max(0.36, rw / 720.0)
    cv2.putText(img, header, (rx + 10, ry + hh - 6), cv2.FONT_HERSHEY_SIMPLEX, f_sc, (235, 220, 185), 1, cv2.LINE_AA)

    # Subtle grid
    for gx in range(rx + 16, rx + rw - 10, max(18, rw // 12)):
        cv2.line(img, (gx, ry + hh + 2), (gx, ry + rh - 14), (30, 26, 22), 1)

    wave_x1 = rx + int(rw * 0.64)
    num_x = wave_x1 + 6
    y_top = ry + hh + 4
    band_h = (rh - hh - 18) // 4
    val_sc = max(0.32, min(f_sc * 1.45, band_h / 26.0))
    lbl_sc = max(0.28, val_sc * 0.52)

    # 1. Green ECG
    cy1 = y_top + band_h // 2
    draw_ecg_wave(img, rx + 8, wave_x1 - 4, cy1 + 2, max(8, int(band_h * 0.45)), (75, 235, 75), period=max(30, rw // 6), kind="ecg")
    cv2.putText(img, "HR", (num_x, y_top + int(band_h * 0.38)), cv2.FONT_HERSHEY_SIMPLEX, lbl_sc, (85, 225, 85), 1, cv2.LINE_AA)
    cv2.putText(img, hr, (num_x + int(rw * 0.09), y_top + int(band_h * 0.86)), cv2.FONT_HERSHEY_SIMPLEX, val_sc, (85, 250, 95), 2, cv2.LINE_AA)

    # 2. Cyan SpO2
    y2 = y_top + band_h
    draw_ecg_wave(img, rx + 8, wave_x1 - 4, y2 + band_h // 2 + 2, max(7, int(band_h * 0.42)), (240, 210, 50), period=max(28, rw // 6), kind="pleth")
    cv2.putText(img, "SpO2", (num_x, y2 + int(band_h * 0.38)), cv2.FONT_HERSHEY_SIMPLEX, lbl_sc, (240, 215, 70), 1, cv2.LINE_AA)
    cv2.putText(img, spo2, (num_x + int(rw * 0.11), y2 + int(band_h * 0.86)), cv2.FONT_HERSHEY_SIMPLEX, val_sc, (250, 225, 85), 2, cv2.LINE_AA)

    # 3. Yellow RESP / EtCO2
    y3 = y_top + band_h * 2
    draw_ecg_wave(img, rx + 8, wave_x1 - 4, y3 + band_h // 2, max(7, int(band_h * 0.38)), (55, 225, 245), period=max(36, rw // 5), kind="etco2")
    cv2.putText(img, "RR", (num_x, y3 + int(band_h * 0.38)), cv2.FONT_HERSHEY_SIMPLEX, lbl_sc, (70, 220, 245), 1, cv2.LINE_AA)
    cv2.putText(img, "18", (num_x + int(rw * 0.09), y3 + int(band_h * 0.86)), cv2.FONT_HERSHEY_SIMPLEX, val_sc, (80, 235, 255), 2, cv2.LINE_AA)

    # 4. NIBP box
    y4 = y_top + band_h * 3
    cv2.line(img, (rx + 6, y4), (rx + rw - 6, y4), (55, 50, 46), 1)
    cv2.putText(img, "NIBP", (rx + 10, y4 + int(band_h * 0.72)), cv2.FONT_HERSHEY_SIMPLEX, lbl_sc * 1.15, (185, 195, 235), 1, cv2.LINE_AA)
    cv2.putText(img, nibp, (rx + int(rw * 0.24), y4 + int(band_h * 0.82)), cv2.FONT_HERSHEY_SIMPLEX, val_sc * 0.92, (215, 225, 250), 2, cv2.LINE_AA)

    # Bottom softkeys
    by = ry + rh - 12
    for bi in range(4):
        bx0 = rx + 6 + bi * (rw - 12) // 4
        bx1 = bx0 + (rw - 24) // 4
        cv2.rectangle(img, (bx0, by), (bx1, ry + rh - 3), (68, 56, 44), -1)


def make_stretcher_tile() -> np.ndarray:
    img = make_base_tile()
    # Blue vinyl stitched pad texture: u=[0..0.64], v=[0..0.66]
    pw, ph = int(0.64 * INNER), int(0.66 * INNER)
    cv2.rectangle(img, (0, 0), (pw - 1, ph - 1), rgb_to_bgr((24, 96, 182)), -1)
    # Soft cushion edge bevel + perimeter welt seam
    cv2.rectangle(img, (6, 6), (pw - 7, ph - 7), rgb_to_bgr((18, 74, 146)), 3)
    cv2.rectangle(img, (16, 16), (pw - 17, ph - 17), rgb_to_bgr((32, 112, 202)), 2)
    # Subtle segment lines across pad
    for yy in (ph // 3, (2 * ph) // 3):
        cv2.line(img, (16, yy), (pw - 17, yy), rgb_to_bgr((19, 80, 155)), 2)

    # Frame safety label: u=[0.66..1.0], v=[0..0.66]
    lx0 = int(0.66 * INNER)
    cv2.rectangle(img, (lx0, 0), (INNER - 1, ph - 1), rgb_to_bgr((212, 216, 222)), -1)
    cv2.rectangle(img, (lx0 + 12, 24), (INNER - 12, 140), (35, 35, 35), 2)
    cv2.rectangle(img, (lx0 + 14, 26), (INNER - 14, 58), rgb_to_bgr((214, 164, 30)), -1)
    cv2.putText(img, "CAUTION", (lx0 + 28, 49), cv2.FONT_HERSHEY_SIMPLEX, 0.62, (20, 20, 20), 2, cv2.LINE_AA)
    cv2.putText(img, "MAX 250 KG", (lx0 + 22, 92), cv2.FONT_HERSHEY_SIMPLEX, 0.52, (35, 35, 35), 1, cv2.LINE_AA)
    cv2.putText(img, "LOCK BRAKE", (lx0 + 22, 124), cv2.FONT_HERSHEY_SIMPLEX, 0.50, (35, 35, 35), 1, cv2.LINE_AA)
    return img


def make_mri_tile() -> np.ndarray:
    img = make_base_tile()
    # Left panel [0..0.52, 0..0.66]: Smooth clean MRI shell + top seam + bottom louvre strip kept separate
    w1, h1 = int(0.52 * INNER), int(0.66 * INNER)
    cv2.rectangle(img, (0, 0), (w1 - 1, h1 - 1), rgb_to_bgr((214, 218, 224)), -1)
    cv2.line(img, (0, h1 // 3), (w1 - 1, h1 // 3), rgb_to_bgr((178, 184, 192)), 2)
    cv2.rectangle(img, (0, int(h1 * 0.22)), (w1 - 1, int(h1 * 0.26)), rgb_to_bgr((34, 118, 202)), -1)
    # Recessed side vent louvres confined strictly to [0.02..0.48, 0.48..0.64]
    for yy in range(int(h1 * 0.74), h1 - 12, 9):
        cv2.line(img, (18, yy), (w1 - 18, yy), rgb_to_bgr((112, 120, 130)), 3)

    # Top-right [0.54..1.0, 0..0.33]: Front control keypad
    x2, y2 = int(0.54 * INNER), 0
    w2, h2 = INNER - x2, int(0.33 * INNER)
    cv2.rectangle(img, (x2, y2), (INNER - 1, h2 - 1), rgb_to_bgr((54, 60, 70)), -1)
    cv2.rectangle(img, (x2 + 12, 14), (INNER - 12, 54), (24, 34, 26), -1)
    cv2.putText(img, "SCAN READY", (x2 + 24, 41), cv2.FONT_HERSHEY_SIMPLEX, 0.56, (100, 235, 130), 2, cv2.LINE_AA)
    # Directional buttons + Red E-Stop
    for bi, col in enumerate(((85, 175, 235), (85, 175, 235), (75, 210, 120), (210, 52, 56))):
        bx = x2 + 18 + bi * 48
        cv2.circle(img, (bx + 16, 106), 16, rgb_to_bgr(col), -1)
        cv2.circle(img, (bx + 16, 106), 16, (220, 225, 230), 1, cv2.LINE_AA)

    # Mid-right [0.54..1.0, 0.35..0.66]: Strong Magnetic Field yellow warning + slate pad
    y3 = int(0.35 * INNER)
    h3 = int(0.66 * INNER) - y3
    cv2.rectangle(img, (x2, y3), (INNER - 1, y3 + h3 - 1), rgb_to_bgr((224, 176, 36)), -1)
    cv2.rectangle(img, (x2 + 6, y3 + 6), (INNER - 7, y3 + h3 - 7), (25, 25, 25), 3)
    cv2.putText(img, "DANGER", (x2 + 48, y3 + 46), cv2.FONT_HERSHEY_SIMPLEX, 0.78, (25, 25, 25), 2, cv2.LINE_AA)
    cv2.putText(img, "STRONG", (x2 + 52, y3 + 84), cv2.FONT_HERSHEY_SIMPLEX, 0.62, (25, 25, 25), 2, cv2.LINE_AA)
    cv2.putText(img, "MAGNET", (x2 + 52, y3 + 114), cv2.FONT_HERSHEY_SIMPLEX, 0.62, (25, 25, 25), 2, cv2.LINE_AA)
    return img


def make_drip_tile() -> np.ndarray:
    img = make_base_tile()
    # IV Saline Bag Label: u=[0..0.58], v=[0..0.66]
    bw, bh = int(0.58 * INNER), int(0.66 * INNER)
    cv2.rectangle(img, (0, 0), (bw - 1, bh - 1), rgb_to_bgr((194, 210, 220)), -1)
    # Top empty air pocket above meniscus
    cv2.rectangle(img, (0, 0), (bw - 1, int(bh * 0.18)), rgb_to_bgr((220, 226, 232)), -1)
    cv2.line(img, (0, int(bh * 0.18)), (bw - 1, int(bh * 0.18)), rgb_to_bgr((150, 174, 190)), 3)
    # White printed label sticker
    cv2.rectangle(img, (24, int(bh * 0.25)), (bw - 24, int(bh * 0.84)), (242, 244, 246), -1)
    cv2.rectangle(img, (24, int(bh * 0.25)), (bw - 24, int(bh * 0.34)), rgb_to_bgr((28, 114, 198)), -1)
    cv2.putText(img, "0.9% NaCl", (42, int(bh * 0.315)), cv2.FONT_HERSHEY_SIMPLEX, 0.68, (255, 255, 255), 2, cv2.LINE_AA)
    cv2.putText(img, "SODIUM CHLORIDE", (34, int(bh * 0.44)), cv2.FONT_HERSHEY_SIMPLEX, 0.48, (40, 45, 52), 1, cv2.LINE_AA)
    cv2.putText(img, "1000 mL", (62, int(bh * 0.56)), cv2.FONT_HERSHEY_SIMPLEX, 0.85, (28, 60, 110), 2, cv2.LINE_AA)
    cv2.putText(img, "STERILE IV", (58, int(bh * 0.67)), cv2.FONT_HERSHEY_SIMPLEX, 0.55, (60, 65, 72), 1, cv2.LINE_AA)
    # Graduation marks
    for gi in range(5):
        gy = int(bh * (0.38 + gi * 0.09))
        cv2.line(img, (bw - 44, gy), (bw - 28, gy), (60, 65, 72), 2)
    return img


def make_vitals1_tile() -> np.ndarray:
    img = make_base_tile()
    # Widescreen LCD: u=[0..0.72], v=[0..0.66]
    sw, sh = int(0.72 * INNER), int(0.66 * INNER)
    draw_vitals_lcd(img, 0, 0, sw, sh, hr="72", spo2="98", nibp="120/80", header="VITALS  BED-04   ADULT")

    # Right softkey strip: u=[0.74..1.0], v=[0..0.44]
    kx = int(0.74 * INNER)
    kw = INNER - kx
    kh = int(0.44 * INNER)
    cv2.rectangle(img, (kx, 0), (INNER - 1, kh - 1), rgb_to_bgr((208, 212, 218)), -1)
    for bi in range(5):
        by = 12 + bi * 32
        cv2.rectangle(img, (kx + 18, by), (INNER - 18, by + 22), rgb_to_bgr((62, 68, 78)), -1)
        cv2.rectangle(img, (kx + 20, by + 2), (INNER - 20, by + 20), rgb_to_bgr((92, 100, 114)), 1)
    # Rotary dial + green power button
    cv2.circle(img, (kx + kw // 2, kh - 32), 20, rgb_to_bgr((42, 128, 212)), -1)
    cv2.circle(img, (kx + kw // 2, kh - 32), 14, rgb_to_bgr((214, 218, 224)), 2, cv2.LINE_AA)

    # Left colored sensor port strip: u=[0.74..1.0], v=[0.46..0.66]
    py0 = int(0.46 * INNER)
    ph = int(0.66 * INNER) - py0
    cv2.rectangle(img, (kx, py0), (INNER - 1, py0 + ph - 1), rgb_to_bgr((168, 174, 184)), -1)
    port_cols = [(32, 182, 72), (34, 140, 220), (206, 48, 52), (222, 180, 34)]
    for pi, pcol in enumerate(port_cols):
        cx = kx + 22 + (pi % 2) * (kw // 2 - 8)
        cy = py0 + 26 + (pi // 2) * 44
        cv2.circle(img, (cx, cy), 14, rgb_to_bgr(pcol), -1)
        cv2.circle(img, (cx, cy), 6, (24, 24, 28), -1)
    return img


def make_vitals2_tile() -> np.ndarray:
    img = make_base_tile()
    # Attached ICU monitor LCD: u=[0..0.56], v=[0..0.50]
    sw, sh = int(0.56 * INNER), int(0.50 * INNER)
    draw_vitals_lcd(img, 0, 0, sw, sh, hr="68", spo2="97", nibp="118/76", header="ICU BAY  TELEMETRY")

    # Right panel [0.58..1.0, 0..0.50]: Bedside nurse control panel + molded handle trim
    px = int(0.58 * INNER)
    pw = INNER - px
    cv2.rectangle(img, (px, 0), (INNER - 1, sh - 1), rgb_to_bgr((210, 214, 220)), -1)
    cv2.rectangle(img, (px + 14, 16), (INNER - 14, 96), rgb_to_bgr((44, 52, 64)), -1)
    for bi in range(4):
        bx = px + 26 + bi * 38
        cv2.rectangle(img, (bx, 34), (bx + 26, 76), rgb_to_bgr((32, 128, 210) if bi < 3 else (200, 48, 52)), -1)
    cv2.putText(img, "LOCK / CPR", (px + 34, 134), cv2.FONT_HERSHEY_SIMPLEX, 0.52, (48, 54, 62), 1, cv2.LINE_AA)

    # Mid quilted mattress texture: u=[0..1.0], v=[0.52..0.68]
    my0, my1 = int(0.52 * INNER), int(0.68 * INNER)
    cv2.rectangle(img, (0, my0), (INNER - 1, my1 - 1), rgb_to_bgr((148, 156, 166)), -1)
    cv2.rectangle(img, (6, my0 + 6), (INNER - 7, my1 - 7), rgb_to_bgr((122, 130, 140)), 2)
    for xx in range(60, INNER - 40, 80):
        cv2.line(img, (xx, my0 + 8), (xx, my1 - 9), rgb_to_bgr((132, 140, 150)), 2)
    return img


def make_tower_tile() -> np.ndarray:
    img = make_base_tile()
    # Top monitor LCD [0..0.54, 0..0.32]
    sw, sh = int(0.54 * INNER), int(0.32 * INNER)
    draw_vitals_lcd(img, 0, 0, sw, sh, hr="72", spo2="99", nibp="116/74", header="ANESLY  PATIENT")

    # Bottom ventilator LCD [0..0.54, 0.34..0.66]
    vy0 = int(0.34 * INNER)
    vh = int(0.66 * INNER) - vy0
    cv2.rectangle(img, (0, vy0), (sw - 1, vy0 + vh - 1), (20, 16, 14), -1)
    cv2.rectangle(img, (2, vy0 + 2), (sw - 3, vy0 + 22), (62, 42, 24), -1)
    cv2.putText(img, "VENTILATOR  VCV", (10, vy0 + 17), cv2.FONT_HERSHEY_SIMPLEX, 0.42, (235, 225, 190), 1, cv2.LINE_AA)
    # Crisp P-V loop + waveform
    cv2.ellipse(img, (72, vy0 + 92), (46, 32), -24, 0, 360, (240, 210, 50), 2, cv2.LINE_AA)
    draw_ecg_wave(img, 130, sw - 12, vy0 + 68, 22, (75, 235, 85), period=42, kind="etco2")
    cv2.putText(img, "Vt 480  PEEP 5", (16, vy0 + vh - 12), cv2.FONT_HERSHEY_SIMPLEX, 0.48, (215, 235, 245), 1, cv2.LINE_AA)

    # Top-right [0.56..1.0, 0..0.32]: 3-Gas Flowmeter gauges (O2 green, N2O blue, AIR yellow)
    fx0 = int(0.56 * INNER)
    fw = INNER - fx0
    cv2.rectangle(img, (fx0, 0), (INNER - 1, sh - 1), rgb_to_bgr((44, 50, 58)), -1)
    for gi, (lbl, gcol) in enumerate((("O2", (36, 190, 80)), ("N2O", (42, 142, 222)), ("AIR", (224, 178, 36)))):
        gx = fx0 + 18 + gi * 68
        cv2.rectangle(img, (gx, 16), (gx + 34, sh - 34), (210, 220, 228), -1)
        cv2.rectangle(img, (gx + 10, 24), (gx + 24, sh - 42), rgb_to_bgr(gcol), -1)
        for ty in range(28, sh - 44, 12):
            cv2.line(img, (gx + 3, ty), (gx + 10, ty), (40, 40, 40), 1)
        cv2.putText(img, lbl, (gx + 2, sh - 12), cv2.FONT_HERSHEY_SIMPLEX, 0.42, (230, 235, 240), 1, cv2.LINE_AA)

    # Bottom-right [0.56..1.0, 0.34..0.66]: Clean front drawer panels + CO2 absorber granules
    cv2.rectangle(img, (fx0, vy0), (INNER - 1, vy0 + vh - 1), rgb_to_bgr((210, 214, 220)), -1)
    cv2.rectangle(img, (fx0 + 10, vy0 + 12), (INNER - 10, vy0 + vh // 2 - 4), rgb_to_bgr((186, 192, 200)), 2)
    cv2.rectangle(img, (fx0 + 10, vy0 + vh // 2 + 4), (INNER - 10, vy0 + vh - 12), rgb_to_bgr((186, 192, 200)), 2)
    cv2.rectangle(img, (fx0 + 54, vy0 + 26), (INNER - 54, vy0 + 36), rgb_to_bgr((120, 128, 138)), -1)
    cv2.rectangle(img, (fx0 + 54, vy0 + vh // 2 + 18), (INNER - 54, vy0 + vh // 2 + 28), rgb_to_bgr((120, 128, 138)), -1)
    return img


def pad_tile(bgr_inner: np.ndarray) -> np.ndarray:
    tile = np.empty((TILE, TILE, 3), dtype=np.uint8)
    tile[GUTTER : TILE - GUTTER, GUTTER : TILE - GUTTER] = bgr_inner
    tile[:GUTTER, GUTTER : TILE - GUTTER] = bgr_inner[0:1, :]
    tile[TILE - GUTTER :, GUTTER : TILE - GUTTER] = bgr_inner[-1:, :]
    tile[:, :GUTTER] = tile[:, GUTTER : GUTTER + 1]
    tile[:, TILE - GUTTER :] = tile[:, TILE - GUTTER - 1 : TILE - GUTTER]
    return tile


def main():
    atlas_bgr = np.zeros((ATLAS_H, ATLAS_W, 3), dtype=np.uint8)
    builders = [
        (0, 0, make_stretcher_tile),
        (1, 0, make_mri_tile),
        (2, 0, make_drip_tile),
        (0, 1, make_vitals1_tile),
        (1, 1, make_vitals2_tile),
        (2, 1, make_tower_tile),
    ]
    for col, row, fn in builders:
        inner_bgr = fn()
        tile = pad_tile(inner_bgr)
        atlas_bgr[row * TILE : (row + 1) * TILE, col * TILE : (col + 1) * TILE] = tile

    out_path = os.path.join(ASSETS, "med_atlas.jpg")
    cv2.imwrite(out_path, atlas_bgr, [cv2.IMWRITE_JPEG_QUALITY, 94])
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote crisp vector atlas: {out_path} ({ATLAS_W}x{ATLAS_H}, {kb:.1f} KB)")


if __name__ == "__main__":
    main()
