"""Draw the two Home library tiles for the network player (r16) in the form of the Walkman One
theme's own (/opt2/appresouce/btn_music_library_filter_*_{normal,pressed}.png, measured on the
player): 220x88 grey+alpha; an opaque plate (black, #333333 when pressed) with 1 px rounded
corners, and the icon cut out of it, so the tile colour Sony's grid draws underneath shows through
(white at 20% over it when pressed). The icon sits where the theme's do: about 40x38 px around
x 26, y 44. The label is drawn by the grid, to the right.

    python3 -I source/targets/nw-zx300/native/gen-net-icons.py OUT_DIR

net_music_*.png     online music (YouTube Music): r39, YouTube Music's own mark (a disc with a ring
                    and a play triangle in it), white as the theme's icons are: the disc is the
                    icon, the ring and the triangle are the plate
net_receiver_*.png  network player (DLNA receiver): a Wi-Fi fan
net_card_*.png      r43: the card emulator (ui/nfc): a card with the contactless mark cut out of it
net_wifi_large.png  r40: the network pages' "Wi-Fi needed" panel (ui/net/NetNoWifi.qml): the same
                    fan, 2.5 times as large, white on clear (112 x 92, grey+alpha)
nfc_large.png       r43: the card emulator's "NFC is off" panel (ui/nfc/NfcOffNotice.qml; copied to
                    ui/nfc/images/): the card, 2.5 times as large, as net_wifi_large.png

    python3 -I source/targets/nw-zx300/native/gen-net-icons.py --option-marks

prints r46's option-menu icons as data URIs for ui/common/OptionMarks.js: white on clear at Sony's
option icon size (66 x 88), as its radio marks: Download (an arrow down into a tray) and Remove
download (a cross over the tray).
"""
import math, pathlib, struct, sys, zlib

W, H = 220, 88
SS = 4  # supersampling per axis


def rect(x0, y0, x1, y1):
    return lambda x, y: x0 <= x <= x1 and y0 <= y <= y1


def triangle(a, b, c):
    def side(p, q, x, y):
        return (q[0] - p[0]) * (y - p[1]) - (q[1] - p[1]) * (x - p[0])
    def inside(x, y):
        s1, s2, s3 = side(a, b, x, y), side(b, c, x, y), side(c, a, x, y)
        return (s1 >= 0 and s2 >= 0 and s3 >= 0) or (s1 <= 0 and s2 <= 0 and s3 <= 0)
    return inside


def arc(cx, cy, r, width, a0, a1):
    # degrees, 0 = right, clockwise on screen (y down): an upward fan is 225..315
    def inside(x, y):
        if abs(math.hypot(x - cx, y - cy) - r) > width / 2:
            return False
        return a0 <= math.degrees(math.atan2(y - cy, x - cx)) % 360 <= a1
    return inside


def circle(cx, cy, r):
    return lambda x, y: math.hypot(x - cx, y - cy) <= r


def union(*fs):
    return lambda x, y: any(f(x, y) for f in fs)


def minus(f, *gs):
    return lambda x, y: f(x, y) and not any(g(x, y) for g in gs)


def ring(cx, cy, r, width):
    return lambda x, y: abs(math.hypot(x - cx, y - cy) - r) <= width / 2


# (r16 had a playlist with a play mark)
MUSIC = minus(circle(26, 44, 19), ring(26, 44, 10.6, 2.0), triangle((22.6, 38.6), (22.6, 49.4), (31.4, 44)))
RECEIVER = union(
    circle(26, 57, 3.6),
    arc(26, 57, 10.5, 3.6, 225, 315),
    arc(26, 57, 18.5, 3.6, 225, 315),
    arc(26, 57, 26.5, 3.6, 225, 315),
)


def rounded(x0, y0, x1, y1, r):
    def inside(x, y):
        if not (x0 <= x <= x1 and y0 <= y <= y1):
            return False
        dx = max(x0 + r - x, 0, x - (x1 - r))
        dy = max(y0 + r - y, 0, y - (y1 - r))
        return math.hypot(dx, dy) <= r
    return inside


def wave(cx, cy, r, width, half):
    # an arc opening to the right, `half` degrees either side of 0
    return union(arc(cx, cy, r, width, 0, half), arc(cx, cy, r, width, 360 - half, 360))


# r43: a card (40 x 28, as the other icons about 40 px wide around x 26, y 44) with the contactless
# mark, three waves to the right of a point, cut out of it
CARD = minus(rounded(6, 30, 46, 58, 4),
             circle(15, 44, 2.0),
             wave(15, 44, 6.6, 2.4, 45), wave(15, 44, 11.2, 2.4, 45), wave(15, 44, 15.8, 2.4, 45))


# r40: the receiver's fan at 2.5 times its size, for the "Wi-Fi needed" panel
K = 2.5
WIFI_LARGE = union(
    circle(56, 80, 3.6 * K),
    arc(56, 80, 10.5 * K, 3.6 * K, 225, 315),
    arc(56, 80, 18.5 * K, 3.6 * K, 225, 315),
    arc(56, 80, 26.5 * K, 3.6 * K, 225, 315),
)


# r43: the card (CARD above) 2.5 times as large, centred on the same 112 x 92 canvas
CARD_LARGE = minus(rounded(6, 11, 106, 81, 10),
                   circle(28.5, 46, 2.0 * K),
                   wave(28.5, 46, 6.6 * K, 2.4 * K, 45), wave(28.5, 46, 11.2 * K, 2.4 * K, 45),
                   wave(28.5, 46, 15.8 * K, 2.4 * K, 45))


# r46: the option menu's download marks (66 x 88). (owner, 2026-12-04: "Download icon is a little too
# big in popup menus": first drawn 40 x 42 px; now in the box of the other option icons, the
# equalizer and radio marks, about 30 x 28 px around x 33, y 43, with 3.5 px strokes)
def segment(x0, y0, x1, y1, w):
    def inside(x, y):
        dx, dy = x1 - x0, y1 - y0
        L = dx * dx + dy * dy
        u = max(0.0, min(1.0, ((x - x0) * dx + (y - y0) * dy) / L))
        px, py = x0 + u * dx, y0 + u * dy
        return (x - px) ** 2 + (y - py) ** 2 <= (w / 2) ** 2
    return inside


S = 3.5
TRAY = union(segment(19, 48, 19, 56, S), segment(19, 56, 47, 56, S), segment(47, 56, 47, 48, S))
DOWNLOAD = union(TRAY, segment(33, 31, 33, 50, S), segment(26, 43, 33, 50, S), segment(40, 43, 33, 50, S))
REMOVE = union(TRAY, segment(27, 32, 39, 44, S), segment(39, 32, 27, 44, S))


def option_marks():
    import base64, io
    for name, glyph in (('download', DOWNLOAD), ('removeDownload', REMOVE)):
        tmp = pathlib.Path(sys.argv[0]).with_name('.option-mark.png')
        png(tmp, render_white(glyph, 66, 88))
        data = base64.b64encode(tmp.read_bytes()).decode()
        tmp.unlink()
        print(f'var {name} = "data:image/png;base64,{data}"')


def coverage(f, x, y):
    n = 0
    for j in range(SS):
        for i in range(SS):
            if f(x + (i + 0.5) / SS, y + (j + 0.5) / SS):
                n += 1
    return n / (SS * SS)


def plate_alpha(x, y):
    # 1 px rounded corners, as the theme's (corner pixel clear, the next one nearly opaque)
    corner = (x in (0, W - 1)) and (y in (0, H - 1))
    return 0.0 if corner else 1.0


def render(glyph, pressed):
    rows = []
    for y in range(H):
        line = bytearray()
        for x in range(W):
            pa = plate_alpha(x, y)
            c = coverage(glyph, x, y) if x < 60 else 0.0
            if pressed:
                # plate #333333 opaque; icon white at 20%
                value = 51 * (1 - c) + 255 * c
                alpha = pa * (255 * (1 - c) + 51 * c)
            else:
                value = 0
                alpha = pa * 255 * (1 - c)
            line += bytes((round(value), round(alpha)))
        rows.append(bytes(line))
    return rows


def render_white(glyph, w, h):
    # white, the glyph's coverage as alpha (a clear background)
    return [bytes(v for x in range(w) for v in (255, round(255 * coverage(glyph, x, y)))) for y in range(h)]


def png(path, rows):
    def chunk(t, b):
        return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
    data = b''.join(b'\x00' + r for r in rows)
    w, h = len(rows[0]) // 2, len(rows)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 4, 0, 0, 0))
                     + chunk(b'IDAT', zlib.compress(data, 9)) + chunk(b'IEND', b''))


def main():
    if sys.argv[1:] == ['--option-marks']:
        option_marks()
        return
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for name, glyph in (('net_music', MUSIC), ('net_receiver', RECEIVER), ('net_card', CARD)):
        png(out / f'{name}_normal.png', render(glyph, False))
        png(out / f'{name}_pressed.png', render(glyph, True))
    png(out / 'net_wifi_large.png', render_white(WIFI_LARGE, 112, 92))
    png(out / 'nfc_large.png', render_white(CARD_LARGE, 112, 92))


if __name__ == '__main__':
    main()
