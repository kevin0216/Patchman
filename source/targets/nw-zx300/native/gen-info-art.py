"""draw the NW-ZX300 line art and nextman wordmark (ui/info/InfoHeader.qml)

    python3 -I source/targets/nw-zx300/native/gen-info-art.py OUT_DIR
"""
import math, pathlib, struct, sys, zlib

# S, RX, GLASS_X and SCREEN_X keep vertical lines on the pixel grid (sharp)
S = 28.5 / 130      # photo px -> screen px
PAD = 2             # margin around the outline in screen px
OUTLINE = 2         # body outline in screen px
LINE = 1            # glass and front/side edge
BUTTON = 1.5        # side buttons
SCREEN = (1, 0.75)  # display outline: width, opacity
GLASS_X, SCREEN_X = (4.5, 27.5), (7.5, 24.5)

# Front face corners and right side silhouette in the photo
FTL, FTR, FBR, FBL = (162, 20), (292, 2), (292, 499), (162, 482)
RX = 162 + 38 / S     # right side silhouette, screen x 40
MM_W, MM_H = 57.3, 132.0    # front face in mm (corner radii in mm)


def front(a, b):
    """point on the front face (a across, b down, both 0..1)"""
    tx, ty = FTL[0] + (FTR[0] - FTL[0]) * a, FTL[1] + (FTR[1] - FTL[1]) * a
    bx, by = FBL[0] + (FBR[0] - FBL[0]) * a, FBL[1] + (FBR[1] - FBL[1]) * a
    return (tx + (bx - tx) * b, ty + (by - ty) * b)


def corner(ca, cb, ra, rb, start, steps=10):
    return [front(ca + ra * math.cos(math.radians(start + 90 * i / steps)),
                  cb + rb * math.sin(math.radians(start + 90 * i / steps))) for i in range(steps + 1)]


def across(columns):
    """front face a of two screen columns"""
    return [(x - PAD) / (S * (FTR[0] - FTL[0])) for x in columns]


def rounded(a0, a1, b0, b1, r_mm):
    """rounded rectangle on the front face"""
    ra, rb = r_mm / MM_W, r_mm / MM_H
    pts = (corner(a1 - ra, b0 + rb, ra, rb, -90) + corner(a1 - ra, b1 - rb, ra, rb, 0)
           + corner(a0 + ra, b1 - rb, ra, rb, 90) + corner(a0 + ra, b0 + rb, ra, rb, 180))
    return pts + pts[:1]


def silhouette(r_mm=3.0, steps=10):
    """body outline"""
    ra, rb = r_mm / MM_W, r_mm / MM_H
    pts = corner(ra, rb, ra, rb, 180, steps) + [front(1, 0)]
    for i in range(steps + 1):          # side top, curving down to the right edge
        t = i / steps
        pts.append((FTR[0] + (RX - FTR[0]) * t, FTR[1] + 4 * t + 6 * (1 - math.cos(t * math.pi / 2)) ** 3))
    pts += [(RX, 14), (RX, 488)]
    for i in range(steps + 1):          # side bottom, back to the front face
        t = i / steps
        pts.append((RX - (RX - FBR[0]) * t, 494 + 5 * t - 6 * (1 - math.cos((1 - t) * math.pi / 2)) ** 3))
    pts.append(front(1, 1))
    pts += corner(ra, 1 - rb, ra, rb, 90, steps)
    return pts + pts[:1]


def button(y0, y1, depth, steps=14):
    """side button (a D shape on the right side)"""
    cy, ry = (y0 + y1) / 2, (y1 - y0) / 2
    return [(RX - 0.5 + depth * math.cos(math.radians(-90 - 180 * i / steps)),
             cy + ry * math.sin(math.radians(-90 - 180 * i / steps))) for i in range(steps + 1)]


# Side buttons top/bottom in the photo
BUTTONS = ((48, 72, 13), (100, 135, 16), (142, 188, 16), (228, 258, 14), (270, 302, 14), (313, 340, 14), (367, 400, 12))


def paths():
    out = [(silhouette(), OUTLINE, 1.0),
           ([front(1, 0.004), front(1, 0.996)], LINE, 1.0),         # front/side edge
           (rounded(*across(GLASS_X), 0.055, 0.966, 2.2), LINE, 1.0),       # glass
           (rounded(*across(SCREEN_X), 0.088, 0.655, 0.6), SCREEN[0], SCREEN[1])]  # display
    out += [(button(y0, y1, d), BUTTON, 1.0) for y0, y1, d in BUTTONS]
    return out


####################
# Nextman Wordmark #
####################
WK, WBASE, WXH, WGAP = 5, 45, 33, 6
WYB, WYT = WBASE - WK / 2, WBASE - WXH + WK / 2     # centre lines (bottom 42.5, x-height 14.5)
WYM, WR = (WYB + WYT) / 2, (WYB - WYT) / 2          # round letters (middle 28.5, radius 14)


def arc(cx, cy, r, a0, a1, n=64):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def letter_n(x, r=12.5):
    return [[(x, WYB), (x, WYT + r)] + arc(x + r, WYT + r, r, 180, 360) + [(x + 2 * r, WYB)]], 2 * r


def letter_m(x, r=9.5):
    first, _ = letter_n(x, r)
    return first + [[(x + 2 * r, WYT + r)] + arc(x + 3 * r, WYT + r, r, 180, 360) + [(x + 4 * r, WYB)]], 4 * r


def letter_e(x):     # ring open at lower right, bar through the middle
    return [[(x, WYM), (x + 2 * WR, WYM)] + arc(x + WR, WYM, WR, 360, 42)], 2 * WR


def letter_x(x, w=23):
    return [[(x, WYT), (x + w, WYB)], [(x, WYB), (x + w, WYT)]], w


def letter_t(x, stem=5, foot=7):     # stem, bar, foot curving right
    return [[(x + stem, WYT - 11), (x + stem, WYB - foot)] + arc(x + stem + foot, WYB - foot, foot, 180, 90),
            [(x, WYT), (x + stem + 10, WYT)]], stem + 10


def letter_a(x):     # ring plus stem on its right
    return [arc(x + WR, WYM, WR, 0, 360), [(x + 2 * WR, WYT), (x + 2 * WR, WYB)]], 2 * WR


def wordmark():
    """wordmark strokes and width (1 clear px each side)"""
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
