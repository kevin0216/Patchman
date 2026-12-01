"""draw the card emulator's line icons"""
import math, pathlib, struct, sys, zlib


def rounded_path(x0, y0, x1, y1, r, steps=12):
    """closed rounded rectangle path, clockwise from top left"""
    def corner(cx, cy, a0):
        return [(cx + r * math.cos(math.radians(a0 + 90 * i / steps)),
                 cy + r * math.sin(math.radians(a0 + 90 * i / steps))) for i in range(steps + 1)]
    pts = corner(x1 - r, y0 + r, -90) + corner(x1 - r, y1 - r, 0) + corner(x0 + r, y1 - r, 90) + corner(x0 + r, y0 + r, 180)
    return pts + pts[:1]


def arc_path(cx, cy, r, a0, a1, steps=24):
    """arc path from a0 to a1 (degrees, 0 = right, clockwise)"""
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / steps)),
             cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / steps))) for i in range(steps + 1)]


def cubic(p0, p1, p2, p3, n=24):
    return [((1 - t) ** 3 * p0[0] + 3 * (1 - t) ** 2 * t * p1[0] + 3 * (1 - t) * t * t * p2[0] + t ** 3 * p3[0],
             (1 - t) ** 3 * p0[1] + 3 * (1 - t) ** 2 * t * p1[1] + 3 * (1 - t) * t * t * p2[1] + t ** 3 * p3[1])
            for t in (i / n for i in range(n + 1))]


def spline(points, n=12):
    """catmull-rom curve through the points"""
    P = [points[0]] + list(points) + [points[-1]]
    out = [points[0]]
    for i in range(1, len(P) - 2):
        p0, p1, p2, p3 = P[i - 1], P[i], P[i + 1], P[i + 2]
        for k in range(1, n + 1):
            t = k / n
            out.append(tuple(0.5 * (2 * p1[j] + (-p0[j] + p2[j]) * t + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t * t
                                    + (-p0[j] + 3 * p1[j] - 3 * p2[j] + p3[j]) * t ** 3) for j in (0, 1)))
    return out


def rounded_sdf(x0, y0, x1, y1, r):
    """signed distance to a rounded rectangle (negative inside)"""
    cx, cy, hx, hy = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2 - r, (y1 - y0) / 2 - r
    def d(x, y):
        qx, qy = abs(x - cx) - hx, abs(y - cy) - hy
        return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - r
    return d


def circle_sdf(cx, cy, r):
    return lambda x, y: math.hypot(x - cx, y - cy) - r


class Icon:
    """line and fill drawing with cuts"""
    def __init__(self):
        self.lines, self.fills, self.cut_lines, self.cut_fills = [], [], [], []

    def line(self, pts, w): self.lines.append((pts, w)); return self
    def fill(self, sdf): self.fills.append(sdf); return self
    def cut_line(self, pts, w): self.cut_lines.append((pts, w)); return self
    def cut_fill(self, sdf): self.cut_fills.append(sdf); return self


def line_cover(A, pts, w, W, H):
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        dx, dy = bx - ax, by - ay
        L2 = dx * dx + dy * dy or 1e-9
        for py in range(max(0, int(min(ay, by) - w - 1)), min(H, int(max(ay, by) + w + 2))):
            for px in range(max(0, int(min(ax, bx) - w - 1)), min(W, int(max(ax, bx) + w + 2))):
                cx, cy = px + 0.5, py + 0.5
                t = max(0.0, min(1.0, ((cx - ax) * dx + (cy - ay) * dy) / L2))
                a = max(0.0, min(1.0, w / 2 + 0.5 - math.hypot(cx - ax - t * dx, cy - ay - t * dy)))
                if a > A[py][px]:
                    A[py][px] = a


def render(icon, W, H):
    A = [[0.0] * W for _ in range(H)]
    C = [[0.0] * W for _ in range(H)]
    for pts, w in icon.lines:
        line_cover(A, pts, w, W, H)
    for pts, w in icon.cut_lines:
        line_cover(C, pts, w, W, H)
    for y in range(H):
        for x in range(W):
            for f in icon.fills:
                A[y][x] = max(A[y][x], max(0.0, min(1.0, 0.5 - f(x + 0.5, y + 0.5))))
            for f in icon.cut_fills:
                C[y][x] = max(C[y][x], max(0.0, min(1.0, 0.5 - f(x + 0.5, y + 0.5))))
    return [bytes(v for x in range(W) for v in (255, int(round(255 * A[y][x] * (1 - C[y][x]))))) for y in range(H)]


def png(path, rows):
    def chunk(t, b):
        return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
    w, h = len(rows[0]) // 2, len(rows)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 4, 0, 0, 0))
                     + chunk(b'IDAT', zlib.compress(b''.join(b'\0' + r for r in rows), 9)) + chunk(b'IEND', b''))


LINE = 2.0     # type mark line width (on whole pixels)


def type_felica():
    # Card (46 x 30), point and arc
    return (Icon().line(rounded_path(5, 13, 51, 43, 5), LINE)
            .fill(circle_sdf(19.5, 28, 3.0))
            .line(arc_path(19.5, 28, 10, -52, 52), LINE))


def stat_card_emu():
    # 24 x 16 card with an N badge cut into its lower right
    ic = Icon()
    ic.line(rounded_path(2, 2, 24, 16, 3), LINE)
    ic.fill(circle_sdf(7, 9, 1.6))
    ic.line(arc_path(7, 9, 4.25, -50, 50), 1.5)
    ic.line(arc_path(7, 9, 7.5, -42, 42), 1.5)
    ic.cut_fill(rounded_sdf(16.5, 7.5, 32.5, 23.5, 4.5))       # gap around the badge
    return ic


def stat_badge():
    return (Icon().fill(rounded_sdf(18, 9, 31, 22, 3))
            .cut_line([(21.5, 18.5), (21.5, 12.5), (27.5, 18.5), (27.5, 12.5)], 1.5))


def add_card():
    return (Icon().line(arc_path(20, 20, 17, 0, 360, 72), 2.0)
            .line([(20, 12), (20, 28)], 2.0).line([(12, 20), (28, 20)], 2.0))


def combine(*rows_list):
    """strongest alpha of each pixel"""
    out = []
    for rows in zip(*rows_list):
        r = bytearray(rows[0])
        for other in rows[1:]:
            for i in range(1, len(r), 2):
                r[i] = max(r[i], other[i])
        out.append(bytes(r))
    return out


def main():
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    png(out / 'type_felica.png', render(type_felica(), 56, 56))
    png(out / 'stat_card_emu.png', combine(render(stat_card_emu(), 31, 22), render(stat_badge(), 31, 22)))
    png(out / 'add_card.png', render(add_card(), 40, 40))


if __name__ == '__main__':
    main()
