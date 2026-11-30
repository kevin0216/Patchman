"""Draw the NW-ZX300 for the port's Device Information header (r41, ui/info/InfoHeader.qml): a
line drawing in the stroke style of Sony's own white icons, of the player seen from the front right
as in Sony's product photo (front face, glass, screen, the right side with its buttons).

    python3 -I source/targets/nw-zx300/native/gen-info-art.py OUT_DIR

zx300_line.png  white on clear (grey+alpha), about 41 x 112 px

The shapes are measured on that photo (500 x 500, the player from x 162 to 336, y 1 to 499) and
kept in its coordinates; S scales them down. Lines are anti-aliased by their distance to each pixel's
centre. No photo pixels are used or kept.
"""
import math, pathlib, struct, sys, zlib

S = 0.22            # photo px -> screen px
PAD = 1.5           # clear margin around the outline (screen px)
OUTLINE = 1.5       # body outline (screen px)
LINE = 1.25         # glass, the front/side edge and the buttons
SCREEN = (0.95, 0.8)  # the display's outline: width, opacity

# The front face in the photo (its corners), and the right side's silhouette.
FTL, FTR, FBR, FBL = (162, 20), (292, 2), (292, 499), (162, 482)
RX = 336
MM_W, MM_H = 57.3, 132.0    # the front face in mm: corner radii are given in mm


def front(a, b):
    """a point of the front face: a across (0 left, 1 at the side), b down (0 top, 1 bottom)."""
    tx, ty = FTL[0] + (FTR[0] - FTL[0]) * a, FTL[1] + (FTR[1] - FTL[1]) * a
    bx, by = FBL[0] + (FBR[0] - FBL[0]) * a, FBL[1] + (FBR[1] - FBL[1]) * a
    return (tx + (bx - tx) * b, ty + (by - ty) * b)


def corner(ca, cb, ra, rb, start, steps=10):
    return [front(ca + ra * math.cos(math.radians(start + 90 * i / steps)),
                  cb + rb * math.sin(math.radians(start + 90 * i / steps))) for i in range(steps + 1)]


def rounded(a0, b0, a1, b1, r_mm):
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
           (rounded(0.085, 0.055, 0.905, 0.966, 2.2), LINE, 1.0),    # the glass
           (rounded(0.17, 0.088, 0.83, 0.655, 0.6), SCREEN[0], SCREEN[1])]  # the display
    out += [(button(y0, y1, d), LINE, 1.0) for y0, y1, d in BUTTONS]
    return out


def render(strokes):
    xs = [x for p, w, k in strokes for x, y in p]
    ys = [y for p, w, k in strokes for x, y in p]
    x0, y0 = min(xs), min(ys)
    W = int(math.ceil((max(xs) - x0) * S + 2 * PAD))
    H = int(math.ceil((max(ys) - y0) * S + 2 * PAD))
    A = [[0.0] * W for _ in range(H)]
    for path, w, k in strokes:
        P = [((x - x0) * S + PAD, (y - y0) * S + PAD) for x, y in path]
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


if __name__ == '__main__':
    main()
