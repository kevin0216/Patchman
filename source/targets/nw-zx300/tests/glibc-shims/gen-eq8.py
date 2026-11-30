# gen-eq8.py OUT: an 8-section headphone EQ in the shim's control-file format (hp_eq.h):
#   "<rate> b0 b1 b2 a1 a2 ..." per rate, a1/a2 negated, the preamp folded into the first section.
# RBJ Audio EQ Cookbook biquads.
import math, sys
def peq(fs, f, q, db):
    A = 10 ** (db / 40); w = 2 * math.pi * f / fs; al = math.sin(w) / (2 * q); c = math.cos(w)
    return [1 + al * A, -2 * c, 1 - al * A, 1 + al / A, -2 * c, 1 - al / A]
def shelf(fs, f, db, low):
    A = 10 ** (db / 40); w = 2 * math.pi * f / fs; c = math.cos(w); s = math.sin(w)
    al = s / 2 * math.sqrt(2); k = 2 * math.sqrt(A) * al
    if low:
        return [A * ((A + 1) - (A - 1) * c + k), 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - k),
                (A + 1) + (A - 1) * c + k, -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - k]
    return [A * ((A + 1) + (A - 1) * c + k), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - k),
            (A + 1) - (A - 1) * c + k, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - k]
lines = []
for fs in (32000, 44100, 48000, 88200, 96000, 192000):
    secs = [shelf(fs, 80, 4.0, True), peq(fs, 50, 5.0, -6.0), peq(fs, 200, 1.0, -3.0), peq(fs, 1000, 0.7, 2.0),
            peq(fs, 3000, 2.0, -4.0), peq(fs, 6000, 1.4, 3.0), peq(fs, 10000, 0.9, -2.0), shelf(fs, 12000, 3.0, False)]
    pre = 10 ** (-6.0 / 20)
    out = [str(fs)]
    for i, (b0, b1, b2, a0, a1, a2) in enumerate(secs):
        g = pre if i == 0 else 1.0
        out += [repr(g * b0 / a0), repr(g * b1 / a0), repr(g * b2 / a0), repr(-a1 / a0), repr(-a2 / a0)]
    lines.append(" ".join(out))
open(sys.argv[1], "w").write("\n".join(lines) + "\n")
