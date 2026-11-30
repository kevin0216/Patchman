"""Draw the NW-ZX300 for the port's Device Information header (r41, ui/info/InfoHeader.qml): a
line drawing in the stroke style of Sony's own white icons, of the player seen from the front right
as in Sony's product photo (front face, glass, screen, the right side with its buttons).

    python3 -I source/targets/nw-zx300/native/gen-info-art.py OUT_DIR

zx300_line.png        white on clear (grey+alpha), about 41 x 112 px
nextman_wordmark.png  white on clear: the "nextman" of the owner's "Powered by Nextman" logo (the
                      header shows it without POWERED BY), 255 x 46 px, drawn on the pixel grid,
                      the bottom of its stroke on row 45 (InfoHeader.qml's word.baseRow)

The shapes are measured on that photo (500 x 500, the player from x 162 to 336, y 1 to 499) and
kept in its coordinates; S scales them down. Lines are anti-aliased by their distance to each pixel's
centre. No photo pixels are used or kept.
"""
import math, pathlib, struct, sys, zlib

# The vertical lines sit on the pixel grid so they stay sharp: the 2 px outline on whole-pixel
# columns (its left edge at x 2, its right at x 40), the 1 px lines on pixel centres (the front/side
# edge at x 30.5, the glass at 4.5 and 27.5, the display at 7.5 and 24.5). S and RX are chosen for
# that; the glass and display sides are given in those columns (GLASS_X, SCREEN_X).
S = 28.5 / 130      # photo px -> screen px (the front face, 130 photo px wide, is 28.5 px)
PAD = 2             # clear margin around the outline (screen px)
OUTLINE = 2         # body outline (screen px)
LINE = 1            # glass and the front/side edge
BUTTON = 1.5        # the side buttons (curves, drawn a little heavier to show at this size)
SCREEN = (1, 0.75)  # the display's outline: width, opacity
GLASS_X, SCREEN_X = (4.5, 27.5), (7.5, 24.5)

# The front face in the photo (its corners), and the right side's silhouette.
FTL, FTR, FBR, FBL = (162, 20), (292, 2), (292, 499), (162, 482)
RX = 162 + 38 / S     # the right side's silhouette (photo x 336): screen x 40
MM_W, MM_H = 57.3, 132.0    # the front face in mm: corner radii are given in mm


def front(a, b):
    """a point of the front face: a across (0 left, 1 at the side), b down (0 top, 1 bottom)."""
    tx, ty = FTL[0] + (FTR[0] - FTL[0]) * a, FTL[1] + (FTR[1] - FTL[1]) * a
    bx, by = FBL[0] + (FBR[0] - FBL[0]) * a, FBL[1] + (FBR[1] - FBL[1]) * a
    return (tx + (bx - tx) * b, ty + (by - ty) * b)


def corner(ca, cb, ra, rb, start, steps=10):
    return [front(ca + ra * math.cos(math.radians(start + 90 * i / steps)),
                  cb + rb * math.sin(math.radians(start + 90 * i / steps))) for i in range(steps + 1)]


def across(columns):
    """the front face's a (0 left, 1 at the side) of two screen columns."""
    return [(x - PAD) / (S * (FTR[0] - FTL[0])) for x in columns]


def rounded(a0, a1, b0, b1, r_mm):
    """a rounded rectangle on the front face."""
    ra, rb = r_mm / MM_W, r_mm / MM_H
    pts = (corner(a1 - ra, b0 + rb, ra, rb, -90) + corner(a1 - ra, b1 - rb, ra, rb, 0)
           + corner(a0 + ra, b1 - rb, ra, rb, 90) + corner(a0 + ra, b0 + rb, ra, rb, 180))
    return pts + pts[:1]


def silhouette(r_mm=3.0, steps=10):
    """the body: the front face's left corners rounded, the right side's top and bottom curved."""
    ra, rb = r_mm / MM_W, r_mm / MM_H
    pts = corner(ra, rb, ra, rb, 180, steps) + [front(1, 0)]
    for i in range(steps + 1):          # the side's top, curving down to the right edge
        t = i / steps
        pts.append((FTR[0] + (RX - FTR[0]) * t, FTR[1] + 4 * t + 6 * (1 - math.cos(t * math.pi / 2)) ** 3))
    pts += [(RX, 14), (RX, 488)]
    for i in range(steps + 1):          # the side's bottom, back to the front face
        t = i / steps
        pts.append((RX - (RX - FBR[0]) * t, 494 + 5 * t - 6 * (1 - math.cos((1 - t) * math.pi / 2)) ** 3))
    pts.append(front(1, 1))
    pts += corner(ra, 1 - rb, ra, rb, 90, steps)
    return pts + pts[:1]


def button(y0, y1, depth, steps=14):
    """a side button as the photo shows it: a D on the right side, curved to the left."""
    cy, ry = (y0 + y1) / 2, (y1 - y0) / 2
    return [(RX - 0.5 + depth * math.cos(math.radians(-90 - 180 * i / steps)),
             cy + ry * math.sin(math.radians(-90 - 180 * i / steps))) for i in range(steps + 1)]


# Power, volume + and -, previous, play/pause, next, HOLD: their top and bottom in the photo.
BUTTONS = ((48, 72, 13), (100, 135, 16), (142, 188, 16), (228, 258, 14), (270, 302, 14), (313, 340, 14), (367, 400, 12))


def paths():
    out = [(silhouette(), OUTLINE, 1.0),
           ([front(1, 0.004), front(1, 0.996)], LINE, 1.0),         # where the front meets the side
           (rounded(*across(GLASS_X), 0.055, 0.966, 2.2), LINE, 1.0),       # the glass
           (rounded(*across(SCREEN_X), 0.088, 0.655, 0.6), SCREEN[0], SCREEN[1])]  # the display
    out += [(button(y0, y1, d), BUTTON, 1.0) for y0, y1, d in BUTTONS]
    return out


# The Nextman wordmark: monoline lowercase with round ends, drawn in screen pixels on the pixel grid
# so it stays sharp: a 5 px stroke whose centre lines run along pixel centres (stems on x n.5, the
# baseline, x-height and bars on y n.5), so stems, bars, the baseline and the x-height are whole
# pixels and only the curves and diagonals are anti-aliased. The x-height (outside the stroke) is
# 33, the baseline (the stroke's bottom) on row 45, the t 11 px above the x-height.
WK, WBASE, WXH, WGAP = 5, 45, 33, 6
WYB, WYT = WBASE - WK / 2, WBASE - WXH + WK / 2     # centre lines: bottom 42.5, x-height 14.5
WYM, WR = (WYB + WYT) / 2, (WYB - WYT) / 2          # the round letters: middle 28.5, radius 14


def arc(cx, cy, r, a0, a1, n=64):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def letter_n(x, r=12.5):
    return [[(x, WYB), (x, WYT + r)] + arc(x + r, WYT + r, r, 180, 360) + [(x + 2 * r, WYB)]], 2 * r


def letter_m(x, r=9.5):
    first, _ = letter_n(x, r)
    return first + [[(x + 2 * r, WYT + r)] + arc(x + 3 * r, WYT + r, r, 180, 360) + [(x + 4 * r, WYB)]], 4 * r


def letter_e(x):     # a bar through the middle, the ring open at the lower right
    return [[(x, WYM), (x + 2 * WR, WYM)] + arc(x + WR, WYM, WR, 360, 42)], 2 * WR


def letter_x(x, w=23):
    return [[(x, WYT), (x + w, WYB)], [(x, WYB), (x + w, WYT)]], w


def letter_t(x, stem=5, foot=7):     # a stem above the x-height, a bar, a foot curving right
    return [[(x + stem, WYT - 11), (x + stem, WYB - foot)] + arc(x + stem + foot, WYB - foot, foot, 180, 90),
            [(x, WYT), (x + stem + 10, WYT)]], stem + 10


def letter_a(x):     # a ring and a stem on its right
    return [arc(x + WR, WYM, WR, 0, 360), [(x + 2 * WR, WYT), (x + 2 * WR, WYB)]], 2 * WR


def wordmark():
    """the strokes, and the picture's width: one clear pixel left and right."""
    out, x = [], 1 + WK / 2
    for letter in (letter_n, letter_e, letter_x, letter_t, letter_m, letter_a, letter_n):
        lines, w = letter(x)
        out += [(line, WK, 1.0) for line in lines]
        right = x + w
        x += w + WK + WGAP
    return out, int(right + WK / 2 + 1)


def render(strokes, scale=S, pad=PAD, origin=None, size=None):
    xs = [x for p, w, k in strokes for x, y in p]
    ys = [y for p, w, k in strokes for x, y in p]
    x0, y0 = origin or (min(xs), min(ys))
    W, H = size or (int(math.ceil((max(xs) - x0) * scale + 2 * pad)), int(math.ceil((max(ys) - y0) * scale + 2 * pad)))
    A = [[0.0] * W for _ in range(H)]
    for path, w, k in strokes:
        P = [((x - x0) * scale + pad, (y - y0) * scale + pad) for x, y in path]
        for (ax, ay), (bx, by) in zip(P, P[1:]):
            dx, dy = bx - ax, by - ay
            L2 = dx * dx + dy * dy or 1e-9
            for py in range(max(0, int(min(ay, by) - w - 1)), min(H, int(max(ay, by) + w + 2))):
                for px in range(max(0, int(min(ax, bx) - w - 1)), min(W, int(max(ax, bx) + w + 2))):
                    cx, cy = px + 0.5, py + 0.5
                    t = max(0.0, min(1.0, ((cx - ax) * dx + (cy - ay) * dy) / L2))
                    a = max(0.0, min(1.0, w / 2 + 0.5 - math.hypot(cx - ax - t * dx, cy - ay - t * dy))) * k
                    if a > A[py][px]:
                        A[py][px] = a
    return W, H, [bytes(v for x in range(W) for v in (255, int(round(A[y][x] * 255)))) for y in range(H)]


def png(path, w, h, rows):
    def chunk(t, b):
        return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 4, 0, 0, 0))
                     + chunk(b'IDAT', zlib.compress(b''.join(b'\0' + r for r in rows), 9)) + chunk(b'IEND', b''))


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    w, h, rows = render(paths())
    png(out / 'zx300_line.png', w, h, rows)
    print(f'{out / "zx300_line.png"}: {w} x {h}')
    word, width = wordmark()
    w, h, rows = render(word, 1, 0, (0, 0), (width, WBASE + 1))
    png(out / 'nextman_wordmark.png', w, h, rows)
    print(f'{out / "nextman_wordmark.png"}: {w} x {h}, baseline (the stroke\'s bottom) on row {WBASE}')

if __name__ == '__main__':
    main()
