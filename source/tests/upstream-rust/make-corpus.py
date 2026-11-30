#!/usr/bin/env python3
"""Deterministic PEQ profile corpus for comparing two sony-peq-profile builds.

    python3 -I make-corpus.py OUT_DIR [MUTATED] [RANDOM_VALID]

Writes OUT_DIR/profiles/*.txt: hand-written edge cases, seeded mutations of real AutoEQ-style
profiles (like hp_eq.rs's fuzz test) and seeded random valid profiles (every filter type, the
whole accepted range of Fc/Gain/Q/preamp), so the coefficient maths is exercised widely.
"""
import os
import random
import sys

out = sys.argv[1]
n_mut = int(sys.argv[2]) if len(sys.argv) > 2 else 1200
n_val = int(sys.argv[3]) if len(sys.argv) > 3 else 400
d = os.path.join(out, "profiles")
os.makedirs(d, exist_ok=True)

SAMPLE = ("Preamp: -6.4 dB\r\n"
          "Filter 1: ON LSC Fc 105 Hz Gain 6.6 dB Q 0.70\r\n"
          "Filter 2: ON PK Fc 2734 Hz Gain 4.3 dB Q 1.94\r\n"
          "Filter 3: OFF PK Fc 5000 Hz Gain 9 dB Q 1\r\n"
          "Filter 4: ON HSC Fc 10000 Hz Gain -2.1 dB Q 0.70\r\n")
GATE = ("Preamp: -2 dB\nFilter 1: ON PK Fc 33 Hz Gain -4 dB Q 0.35\nFilter 2: ON PK Fc 410 Hz Gain 1 dB Q 0.4\n"
        "Filter 3: ON PK Fc 2000 Hz Gain 1.5 dB Q 1.5\nFilter 4: ON PK Fc 4700 Hz Gain -3.5 dB Q 1.5\n")
AUTOEQ10 = ("Preamp: -6.2 dB\n"
            "Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70\n"
            "Filter 2: ON PK Fc 152 Hz Gain -2.4 dB Q 0.51\n"
            "Filter 3: ON PK Fc 1210 Hz Gain 1.9 dB Q 1.47\n"
            "Filter 4: ON PK Fc 2643 Hz Gain 4.1 dB Q 2.10\n"
            "Filter 5: ON PK Fc 4402 Hz Gain -3.6 dB Q 3.73\n"
            "Filter 6: ON PK Fc 6077 Hz Gain 2.7 dB Q 4.25\n"
            "Filter 7: ON PK Fc 7713 Hz Gain -2.9 dB Q 4.50\n"
            "Filter 8: ON PK Fc 9820 Hz Gain 1.4 dB Q 2.89\n"
            "Filter 9: ON PK Fc 13156 Hz Gain -1.8 dB Q 1.33\n"
            "Filter 10: ON HSC Fc 10000 Hz Gain -3.5 dB Q 0.70\n")
FIXTURE = ("Preamp: -6 dB\nFilter 1: ON PK Fc 1000 Hz Gain 6 dB Q 1\n"
           "Filter 2: ON LSC Fc 100 Hz Gain -6 dB Q 0.7")

cases = {
    "autoeq-sample": SAMPLE,
    "autoeq-10band": AUTOEQ10,
    "gate-4band": GATE,
    "hpeq-fixture-source": FIXTURE,
    "shelf": "Filter 1: ON LSC Fc 100 Hz Gain 2 dB Q 0.7\nFilter 2: ON HSC Fc 8000 Hz Gain -2 dB Q 0.7\n",
    "aliases-lowercase": "filter 1: on peq fc 100 hz gain 2 db q 1\nFILTER 2: ON ls FC 50 HZ GAIN 3 DB Q 0.5\nFilter 3: ON hs Fc 9000 Hz Gain -1 dB\n",
    "default-q": "Filter 1: ON PK Fc 1000 Hz Gain 3 dB\n",
    "bom-crlf-comments": "﻿# comment\r\n\r\nPreamp: -1.5 dB\r\n  # indented comment\r\nFilter 1: ON PK Fc 500 Hz Gain 1 dB Q 2\r\n",
    "exponent-and-signs": "Preamp: -0 dB\nFilter 1: ON PK Fc 1e3 Hz Gain +2.5e0 dB Q 7.5e-1\nFilter 2: ON PK Fc 2E3 Hz Gain -0.0 dB Q 1\n",
    "limits-low": "Preamp: -30 dB\nFilter 1: ON PK Fc 10 Hz Gain -30 dB Q 0.05\n",
    "limits-high": "Preamp: 30 dB\nFilter 1: ON PK Fc 30000 Hz Gain 30 dB Q 30\nFilter 2: ON HSC Fc 20000 Hz Gain 30 dB Q 30\n",
    "only-high-rates": "Filter 1: ON PK Fc 25000 Hz Gain -3 dB Q 1\n",
    "dropped-at-32k": "Filter 1: ON PK Fc 16000 Hz Gain -3 dB Q 1\n",
    "sixteen-filters": "".join(
        f"Filter {i+1}: ON {('PK','LSC','HSC')[i % 3]} Fc {20 * 1.6 ** i:.3f} Hz Gain {(-1) ** i * (i + 1) * 0.9:.2f} dB Q {0.3 + i * 0.4:.2f}\n"
        for i in range(16)),
    "seventeen-filters": "".join(f"Filter {i}: ON PK Fc 100 Hz Gain 1 dB Q 1\n" for i in range(17)),
    "off-filters-only": "Filter 1: OFF PK Fc 100 Hz Gain 1 dB Q 1\n",
    "no-filters": "Preamp: -3 dB\n",
    "empty": "",
    "comments-only": "# nothing\n#\n",
    "nan-gain": "Filter 1: ON PK Fc 1000 Hz Gain NaN dB Q 1\n",
    "inf-fc": "Filter 1: ON PK Fc inf Hz Gain 1 dB Q 1\n",
    "huge-gain": "Filter 1: ON PK Fc 1000 Hz Gain 1e308 dB Q 1\n",
    "preamp-out-of-range": "Preamp: 31 dB\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n",
    "preamp-missing": "Preamp:\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n",
    "preamp-nan": "Preamp: NaN dB\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n",
    "graphic-eq": "GraphicEQ: 20 -1; 21 -1\n",
    "lowpass": "Filter 1: ON LP Fc 100 Hz\n",
    "no-type": "Filter 1: ON\n",
    "no-on": "Filter 1: PK Fc 100 Hz Gain 1 dB Q 1\n",
    "no-colon": "Filter 1 ON PK Fc 100 Hz Gain 1 dB Q 1\n",
    "no-fc": "Filter 1: ON PK Gain 1 dB Q 1\n",
    "no-gain": "Filter 1: ON PK Fc 100 Hz Q 1\n",
    "hex-fc": "Filter 1: ON PK Fc 0x10 Hz Gain 1 dB Q 1\n",
    "fc-too-low": "Filter 1: ON PK Fc 9.99 Hz Gain 1 dB Q 1\n",
    "q-too-small": "Filter 1: ON PK Fc 100 Hz Gain 1 dB Q 0.0499\n",
    "tabs": "Preamp:\t-2\tdB\nFilter\t1:\tON\tPK\tFc\t300\tHz\tGain\t2\tdB\tQ\t1.1\n",
    "unicode-head": "Fïlter 1: ON PK Fc 100 Hz Gain 1 dB Q 1\n",
    "long-line": "Filter 1: ON PK Fc 100 Hz Gain 1 dB Q 1 " + "x" * 5000 + "\n",
}
for name, text in cases.items():
    with open(os.path.join(d, f"case-{name}.txt"), "w", encoding="utf-8", newline="") as f:
        f.write(text)
# Byte-level cases.
with open(os.path.join(d, "case-not-utf8.txt"), "wb") as f:
    f.write(b"Filter 1: ON PK Fc 100 Hz Gain 1 dB Q 1\n\xff\xfe\n")
pad = "Filter 1: ON PK Fc 100 Hz Gain 1 dB Q 1\n"
with open(os.path.join(d, "case-exactly-64k.txt"), "w", newline="") as f:
    f.write(pad + "#" * (65536 - len(pad) - 1) + "\n")
with open(os.path.join(d, "case-64k-plus-1.txt"), "w", newline="") as f:
    f.write(pad + "#" * (65537 - len(pad) - 1) + "\n")

# Seeded mutations (as in hp_eq.rs's fuzz test).
bits = ["-", ".", "e", "9", "0", "1e308", "NaN", "inf", " ", "\n", "\r\n", "Hz", "dB", "Q", "Fc", "Gain",
        "ON", "OFF", "PK", "LSC", "HSC", "LS", "HS", "Filter 17:", "Preamp:", "é", "\U0001d11e"]
rng = random.Random(0x2545F4914F6CDD1D)
seeds = [SAMPLE, GATE, AUTOEQ10, FIXTURE]
for i in range(n_mut):
    v = list(seeds[i % len(seeds)])
    for _ in range(1 + rng.randrange(6)):
        at = rng.randrange(len(v) + 1)
        if rng.randrange(3) == 0 and at < len(v):
            del v[at:min(at + 1 + rng.randrange(12), len(v))]
        else:
            v[at:at] = list(bits[rng.randrange(len(bits))])
    with open(os.path.join(d, f"mut-{i:04d}.txt"), "w", encoding="utf-8", newline="") as f:
        f.write("".join(v))

# Seeded random valid profiles.
rng = random.Random(20261130)
kinds = ["PK", "LSC", "HSC", "PEQ", "LS", "HS"]
for i in range(n_val):
    lines = []
    if rng.random() < 0.8:
        lines.append(f"Preamp: {rng.uniform(-30, 30):.{rng.randrange(0, 4)}f} dB")
    for k in range(1 + rng.randrange(16)):
        fc = 10 * 3000 ** rng.random()
        lines.append(f"Filter {k+1}: {'ON' if rng.random() < 0.95 else 'OFF'} {rng.choice(kinds)} "
                     f"Fc {fc:.{rng.randrange(0, 3)}f} Hz Gain {rng.uniform(-30, 30):.{rng.randrange(0, 3)}f} dB "
                     f"Q {0.05 + (30 - 0.05) * rng.random() ** 3:.{rng.randrange(2, 5)}f}")
    if not any(" ON " in l for l in lines):
        lines.append("Filter 99: ON PK Fc 1000 Hz Gain 1 dB Q 1")
    with open(os.path.join(d, f"val-{i:04d}.txt"), "w", newline="") as f:
        f.write(("\r\n" if i % 5 == 0 else "\n").join(lines) + "\n")
print(len(os.listdir(d)), "profiles in", d)
