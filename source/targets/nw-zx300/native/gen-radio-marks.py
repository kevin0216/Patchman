"""draw the radio marks for the Change Playback Screen menu"""
import base64, math, struct, sys, zlib
W, H, SS = 66, 88, 8
def png(pixels):
    raw = b''.join(b'\x00' + bytes(row) for row in pixels)
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 4, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
def draw(on):
    cx, cy = W / 2, H / 2
    rows = []
    for y in range(H):
        row = []
        for x in range(W):
            a = 0.0
            for sy in range(SS):
                for sx in range(SS):
                    px, py = x + (sx + 0.5) / SS, y + (sy + 0.5) / SS
                    d = math.hypot(px - cx, py - cy)
                    v = 0.0
                    if abs(d - 13.0) <= 0.75: v = 0.6
                    if on and d <= 8.0: v = 1.0
                    a += v
            row += [255, round(255 * a / (SS * SS))]
        rows.append(row)
    return png(rows)
for name, on in (('on', True), ('off', False)):
    data = draw(on)
    open(sys.argv[1] + '/radio_' + name + '.png', 'wb').write(data)
    print(name, len(data), 'data:image/png;base64,' + base64.b64encode(data).decode())
