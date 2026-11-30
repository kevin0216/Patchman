"""Reference for pmsplash (targets/nw-zx300/native/pmsplash.cpp): the same boot splash, written
independently in Python, for run-tests.sh to compare with the helper's output.

    python3 -I reference.py build   W1_PART5_OR_P12 OUT_PARTITION [--pgm PREVIEW.PGM]
    python3 -I reference.py unframe W1_PART5 OUT_P12
    python3 -I reference.py compare W1_PART5_OR_P12 HELPER_OUTPUT

The input is the owner's Walkman One LOGO partition: UPG part 5 (fwpup -z framing) or the raw p12.
Nothing of Sony's is kept here; the picture is made from that file at run time.

The splash (image 0 of the partition, 480 x 854 RGB565): Sony's W mark (rows 361-450, its red
channel as coverage) in white, without the WALKMAN text under it, and "POWERED BY" over "nextman"
near the bottom, drawn from lines and arcs with distance anti-aliasing (no font). Every number below
is also in pmsplash.cpp; both use only +, -, *, / and sqrt in the same order (no fused multiply-add),
so they give the same pixels.
"""
import hashlib, math, struct, sys, zlib

W, H = 480, 854
PART = 3145728
W1_SHA = '069dd51080d5dc16b3f764710953c1709fc1600190766a3b882df5091e88076e'
C42, S42 = 0.74314482547739424, 0.66913060635885824     # cos, sin 42 degrees: where the e opens

# sectors of an arc, in screen coordinates (y down), and their end points
FULL, TOP, RIGHT, E_OPEN, FOOT = range(5)

def in_sector(kind, dx, dy):
    if kind == FULL: return True
    if kind == TOP: return dy <= 0
    if kind == RIGHT: return dx >= 0
    if kind == E_OPEN: return not (dx > 0 and dy > 0 and dy * C42 < dx * S42)
    if kind == FOOT: return dx <= 0 and dy >= 0

def ends(kind, cx, cy, r):
    if kind == TOP: return ((cx - r, cy), (cx + r, cy))
    if kind == RIGHT: return ((cx, cy - r), (cx, cy + r))
    if kind == E_OPEN: return ((cx + r, cy), (cx + r * C42, cy + r * S42))
    if kind == FOOT: return ((cx - r, cy), (cx, cy + r))
    return ()

def seg_distance(px, py, ax, ay, bx, by):
    dx = bx - ax
    dy = by - ay
    l2 = dx * dx + dy * dy
    t = ((px - ax) * dx + (py - ay) * dy) / l2 if l2 > 0 else 0.0
    t = 0.0 if t < 0 else 1.0 if t > 1 else t
    ex = px - ax - t * dx
    ey = py - ay - t * dy
    return math.sqrt(ex * ex + ey * ey)

def arc_distance(px, py, cx, cy, r, kind):
    dx = px - cx
    dy = py - cy
    if in_sector(kind, dx, dy):
        return abs(math.sqrt(dx * dx + dy * dy) - r)
    best = None
    for ex, ey in ends(kind, cx, cy, r):
        fx = px - ex
        fy = py - ey
        d = math.sqrt(fx * fx + fy * fy)
        if best is None or d < best: best = d
    return best

# ---- the lettering: ('s', ax, ay, bx, by) segments and ('a', cx, cy, r, sector) arcs ----
# nextman: stroke 4 on integer centre lines, x-height 28, baseline (the stroke's bottom) row 760
WK = 4.0
WYB, WYT, WYM, WR = 758.0, 734.0, 746.0, 12.0
WORD_X0, WORD_STEP = 138.0, 9.0        # first stem; between letters: stroke 4 + gap 5

def word():
    out, x = [], WORD_X0
    def n(x, r):
        return [('s', x, WYB, x, WYT + r), ('a', x + r, WYT + r, r, TOP), ('s', x + 2 * r, WYT + r, x + 2 * r, WYB)], 2 * r
    for letter in 'nextman':
        if letter == 'n': p, w = n(x, 10.0)
        elif letter == 'e': p, w = [('s', x, WYM, x + 2 * WR, WYM), ('a', x + WR, WYM, WR, E_OPEN)], 2 * WR
        elif letter == 'x': p, w = [('s', x, WYT, x + 19, WYB), ('s', x, WYB, x + 19, WYT)], 19.0
        elif letter == 't': p, w = [('s', x + 4, WYT - 9, x + 4, WYB - 6), ('a', x + 10, WYB - 6, 6.0, FOOT), ('s', x, WYT, x + 12, WYT)], 12.0
        elif letter == 'm':
            p, _ = n(x, 7.5)
            p += [('a', x + 22.5, WYT + 7.5, 7.5, TOP), ('s', x + 30, WYT + 7.5, x + 30, WYB)]
            w = 30.0
        elif letter == 'a': p, w = [('a', x + WR, WYM, WR, FULL), ('s', x + 2 * WR, WYT, x + 2 * WR, WYB)], 2 * WR
        out += p
        x += w + WORD_STEP
    return out

# POWERED BY: capitals 10 px high outside a 2 px stroke (centre lines on integer rows 709-717)
CK = 2.0
CYT, CYB, CYM = 709.0, 717.0, 713.0
CAPS_X0, CAPS_TRACK, CAPS_SPACE = 192.0, 4.5, 5.0     # first stem; between letters: stroke + 2.5

def caps():
    out, x = [], CAPS_X0
    for letter in 'POWERED BY':
        if letter == ' ':
            x += CAPS_SPACE
            continue
        if letter == 'P':
            p = [('s', x, CYT, x, CYB), ('s', x, CYT, x + 2.5, CYT), ('s', x, CYT + 5, x + 2.5, CYT + 5), ('a', x + 2.5, CYT + 2.5, 2.5, RIGHT)]; w = 5.0
        elif letter == 'O':
            p = [('a', x + 4, CYM, 4.0, FULL)]; w = 8.0
        elif letter == 'W':
            p = [('s', x, CYT, x + 2.5, CYB), ('s', x + 2.5, CYB, x + 5, CYT), ('s', x + 5, CYT, x + 7.5, CYB), ('s', x + 7.5, CYB, x + 10, CYT)]; w = 10.0
        elif letter == 'E':
            p = [('s', x, CYT, x, CYB), ('s', x, CYT, x + 5, CYT), ('s', x, CYM, x + 4.5, CYM), ('s', x, CYB, x + 5, CYB)]; w = 5.0
        elif letter == 'R':
            p = [('s', x, CYT, x, CYB), ('s', x, CYT, x + 2.5, CYT), ('s', x, CYT + 5, x + 2.5, CYT + 5), ('a', x + 2.5, CYT + 2.5, 2.5, RIGHT),
                 ('s', x + 2.5, CYT + 5, x + 5, CYB)]; w = 5.0
        elif letter == 'D':
            p = [('s', x, CYT, x, CYB), ('s', x, CYT, x + 2, CYT), ('s', x, CYB, x + 2, CYB), ('a', x + 2, CYM, 4.0, RIGHT)]; w = 6.0
        elif letter == 'B':
            p = [('s', x, CYT, x, CYB), ('s', x, CYT, x + 2.5, CYT), ('s', x, CYM, x + 3, CYM), ('s', x, CYB, x + 3, CYB),
                 ('a', x + 2.5, CYT + 2, 2.0, RIGHT), ('a', x + 3, CYM + 2, 2.0, RIGHT)]; w = 5.0
        elif letter == 'Y':
            p = [('s', x, CYT, x + 3, CYM), ('s', x + 6, CYT, x + 3, CYM), ('s', x + 3, CYM, x + 3, CYB)]; w = 6.0
        out += p
        x += w + CAPS_TRACK
    return out, x - CAPS_TRACK

def draw(cov, shapes, width):
    half = width / 2.0
    for s in shapes:
        if s[0] == 's':
            _, ax, ay, bx, by = s
            x0, x1, y0, y1 = min(ax, bx), max(ax, bx), min(ay, by), max(ay, by)
        else:
            _, cx, cy, r, kind = s
            x0, x1, y0, y1 = cx - r, cx + r, cy - r, cy + r
        for py in range(max(0, int(y0 - half) - 2), min(H, int(y1 + half) + 3)):
            for px in range(max(0, int(x0 - half) - 2), min(W, int(x1 + half) + 3)):
                cx_, cy_ = px + 0.5, py + 0.5
                d = seg_distance(cx_, cy_, s[1], s[2], s[3], s[4]) if s[0] == 's' else arc_distance(cx_, cy_, s[1], s[2], s[3], s[4])
                a = half + 0.5 - d
                if a > 0:
                    g = math.floor((a if a < 1 else 1.0) * 255.0 + 0.5)
                    if g > cov[py * W + px]: cov[py * W + px] = g

def splash(old_image0):
    cov = [0] * (W * H)
    for y in range(361, 451):                        # the W mark: its red channel, as white
        for x in range(W):
            v = old_image0[2 * (y * W + x)] | old_image0[2 * (y * W + x) + 1] << 8
            cov[y * W + x] = ((v >> 11) * 255 + 15) // 31
    draw(cov, word(), WK)
    shapes, _ = caps()
    draw(cov, shapes, CK)
    out = bytearray(W * H * 2)
    for i, g in enumerate(cov):
        c = ((g * 31 + 127) // 255) << 11 | ((g * 63 + 127) // 255) << 5 | ((g * 31 + 127) // 255)
        out[2 * i] = c & 255
        out[2 * i + 1] = c >> 8
    return bytes(out), cov

def unframe(part):
    out, pos = bytearray(), 0
    while pos + 4 <= len(part):
        n = struct.unpack_from('<I', part, pos)[0]
        if n == 0 or pos + 4 + n > len(part): break
        out += zlib.decompress(part[pos + 4:pos + 4 + n]); pos += 4 + n
    return bytes(out)

def rebuild(p12, image0):
    size = struct.unpack('<I', p12[4:8])[0]
    body = p12[512:512 + size]
    cnt, total = struct.unpack('<II', body[:8])
    offs = list(struct.unpack('<%dI' % cnt, body[8:8 + 4 * cnt])) + [total]
    streams = [body[offs[k]:offs[k + 1]] for k in range(cnt)]
    streams[0] = zlib.compress(image0, 9)
    offs, o = [], 8 + 4 * cnt
    for s in streams: offs.append(o); o += len(s)
    nb = struct.pack('<II', cnt, o) + struct.pack('<%dI' % cnt, *offs) + b''.join(streams)
    head = bytearray(p12[:512]); head[4:8] = struct.pack('<I', len(nb))
    out = bytes(head) + nb
    return out + b'\0' * (PART - len(out)), streams

def load_p12(path):
    src = open(path, 'rb').read()
    p12 = src[:PART] if src[:4] == b'\x88\x16\x88\x58' else unframe(src)
    assert hashlib.sha256(p12).hexdigest() == W1_SHA, "not Walkman One's LOGO partition"
    return p12

def streams_of(p12):
    size = struct.unpack('<I', p12[4:8])[0]
    body = p12[512:512 + size]
    cnt, total = struct.unpack('<II', body[:8])
    offs = list(struct.unpack('<%dI' % cnt, body[8:8 + 4 * cnt])) + [total]
    return size, [body[offs[k]:offs[k + 1]] for k in range(cnt)]

def build(p12):
    _, streams = streams_of(p12)
    image0, cov = splash(zlib.decompress(streams[0]))
    out, _ = rebuild(p12, image0)
    return out, image0, cov

def compare(p12, helper_out):
    """the helper's partition against this reference: what must hold whatever zlib wrote."""
    failures = []
    def check(ok, what):
        print(('ok    ' if ok else 'FAIL  ') + what)
        if not ok: failures.append(what)
    check(len(helper_out) == PART, 'output is 3 MB')
    check(helper_out[:4] == p12[:4] and helper_out[8:512] == p12[8:512], 'MediaTek header kept (magic, name, fill)')
    size, new = streams_of(helper_out)
    _, old = streams_of(p12)
    check(len(new) == len(old) == 39, '39 images')
    check(512 + size <= PART and set(helper_out[512 + size:]) <= {0}, 'zeros after the data')
    check(new[1:] == old[1:], 'images 1-38 byte for byte')
    _, ref_image0, _ = build(p12)
    # pmsplash has its own encoder (one fixed-code block): zlib itself must read it as one whole stream
    d = zlib.decompressobj()
    try:
        got = d.decompress(new[0]) + d.flush()
    except zlib.error as e:
        got = b''; print('note  zlib: %s' % e)
    check(d.eof and not d.unused_data, 'image 0 is one whole zlib stream (Adler-32 checked by zlib)')
    check(got == ref_image0, "image 0's pixels equal the reference's")
    print('note  image 0 stream %d bytes (Walkman One\'s %d)' % (len(new[0]), len(old[0])))
    return failures

def main():
    cmd = sys.argv[1]
    if cmd == 'unframe':
        src = open(sys.argv[2], 'rb').read()
        open(sys.argv[3], 'wb').write(src[:PART] if src[:4] == b'\x88\x16\x88\x58' else unframe(src))
    elif cmd == 'build':
        out, _, cov = build(load_p12(sys.argv[2]))
        open(sys.argv[3], 'wb').write(out)
        if '--pgm' in sys.argv:
            open(sys.argv[sys.argv.index('--pgm') + 1], 'wb').write(b'P5\n%d %d\n255\n' % (W, H) + bytes(cov))
        print(hashlib.sha256(out).hexdigest())
    elif cmd == 'compare':
        sys.exit(1 if compare(load_p12(sys.argv[2]), open(sys.argv[3], 'rb').read()) else 0)
    else:
        raise SystemExit(__doc__)

if __name__ == '__main__':
    main()
