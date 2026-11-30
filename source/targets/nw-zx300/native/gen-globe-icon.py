"""draw the globe icon for the navigation bar (ui/search/PopupKeyboards.qml)

    python3 source/targets/nw-zx300/native/gen-globe-icon.py OUT_DIR
"""
import math, struct, sys, zlib

W, H, SS = 120, 72, 8
CX, CY = 60.0, 35.5
R = 13.75            # ring centre line (30 px across outer edge)
LINE = 2.5           # stroke width
MERIDIAN_RX = 6.0    # inner meridian (ellipse as tall as the ring)


def png(rows):
    raw = b''.join(b'\x00' + bytes(row) for row in rows)
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 4, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


def on_globe(px, py):
    dx, dy = px - CX, py - CY
    d = math.hypot(dx, dy)
    half = LINE / 2
    if abs(d - R) <= half:                                   # ring
        return True
    if d > R:
        return False
    if abs(dx) <= half:                                      # central meridian
        return True
    for y0 in (0.0, -R * 0.52, R * 0.52):                    # equator and two parallels
        if abs(dy - y0) <= half:
            return True
    f = math.hypot(dx / MERIDIAN_RX, dy / R)                 # curved meridians (one ellipse)
    if f > 0:
        grad = math.hypot(dx / MERIDIAN_RX ** 2, dy / R ** 2) / f
        if grad > 0 and abs(f - 1) / grad <= half:
            return True
    return False


def in_box(px, py, x0=8.0, y0=8.0, x1=112.0, y1=64.0, r=4.0):
    if not (x0 <= px <= x1 and y0 <= py <= y1):
        return False
    cx = min(max(px, x0 + r), x1 - r)
    cy = min(max(py, y0 + r), y1 - r)
    return math.hypot(px - cx, py - cy) <= r


def draw(pressed):
    rows = []
    for y in range(H):
        row = []
        for x in range(W):
            glyph = box = 0
            for sy in range(SS):
                for sx in range(SS):
                    px, py = x + (sx + 0.5) / SS, y + (sy + 0.5) / SS
                    glyph += on_globe(px, py)
                    box += pressed and in_box(px, py)
            g = glyph / (SS * SS) * (1.0 if pressed else 0.6)
            b = box / (SS * SS) * 0.2
            a = g + b * (1 - g)                              # white glyph over the white box
            row += [255, round(255 * a)]
        rows.append(row)
    return png(rows)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    for name, pressed in (('normal', False), ('pressed', True)):
        data = draw(pressed)
        open(sys.argv[1] + '/globe_' + name + '.png', 'wb').write(data)
        print('globe_' + name + '.png', len(data))
