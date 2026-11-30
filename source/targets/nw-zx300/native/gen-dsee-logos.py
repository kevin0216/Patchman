"""Draw the status bar's DSEE logos (r41): ui/topbar/dsee-hx.png, ui/topbar/dsee-ultimate.png (two
lines) and ui/topbar/dsee-ultimate-wide.png (one line), white on clear (8-bit RGBA), each at the exact
pixel size it is shown at: ui/topbar/DseeBadge.qml draws them unscaled, on whole pixels, beside Sony's
BALANCED / Bluetooth / USB AUDIO badge (which the status bar draws at 75%) or in its place, centred on
the badge's pill. DSEE Ultimate is two lines beside a badge, one line without one.

    python3 -I source/targets/nw-zx300/native/gen-dsee-logos.py ULTIMATE.png HX.png ULTIMATE-WIDE.png OUT_DIR

From: three pictures of Sony's logotypes, supplied by the owner, dark text on a light background:
  ULTIMATE.png       400x180, "DSEE" over "Ultimate", centred
                     sha256 a6793107f7307ba3b8a8d66b3e8a8accbbfae0eb2abfa91cfe04ff4e8e7e1695
  HX.png             392x90, "DSEE HX"
                     sha256 be43681ae434b1ebacc7084e4a1d12475f12383d6111a227d2ac3e8bf318baa7
  ULTIMATE-WIDE.png  560x106, "DSEE Ultimate" on one line
                     sha256 6572ba36a9c6fbc8e233018239caef40ee40586fc34a7204ff214432a423833b
DSEE, DSEE HX and DSEE Ultimate are Sony trademarks. The pictures are not kept in this repository;
only the three PNGs made from them are. Nothing else goes in (no font, nothing random).

How: each picture pixel's ink is its darkness between the picture's background and its text (a partly
inked pixel is taken as the anti-aliased edge of a stroke), and each output pixel is the ink of the
part of the picture it maps from. The lines are measured on the pictures themselves:
- "DSEE" (both logos) and "DSEE HX": capitals 10 px high, the BALANCED badge's lettering as the status
  bar shows it (13 px in Sony's 46 px ic_volumebar_input_balance.png, at 75%), cap top and baseline on
  pixel edges; each letter starts on a whole pixel and is a whole number of pixels wide.
- "Ultimate", under "DSEE" and centred on it, as in the picture and at its spacing (rounded: 2 rows),
  7 px high (2 rows above the x-height for the ascenders and the i's dot, 5 for the x-height: bar,
  counter, bar, counter, bar as in the picture's "e"), set on the pixel grid so it is legible at that
  size: every vertical stroke 1 px wide and every horizontal stroke 1 row high, on whole pixels; the
  counters, the parts beside the strokes and the space between letters at the line's scale, rounded.
- One line ("DSEE Ultimate"): both words at one scale, DSEE's capitals 10 px as above; "Ultimate" as
  high and heavy as the picture makes it at that scale, on the pixel grid: its heights (the dot, the
  x-height, the e's bars and counters) rounded to whole rows, at least a row each, its baseline on
  DSEE's; its vertical strokes all as wide as their median, rounded (2 px); the space between the
  words and between letters at the scale, rounded.
The PNGs are written with stored (uncompressed) deflate blocks, so their bytes do not depend on the
zlib version, and the arithmetic is Python's own (no imaging library).

Verify: the script checks the pictures' hashes and prints each output's sha256, comparing it with
the shipped files' (exit status 0 only when all three are the same):
  dsee-hx.png             77x10  ef5960827e938f499678f334556b8f0a20212a435932fb70524f2d8a054e1a4c
  dsee-ultimate.png       47x19  8135a81f74ea57a77b66b5797ec3223c5e2e4e1d7a8b96c5f36707c14fcd0501
  dsee-ultimate-wide.png  118x10 21bb577b1e1bc20f23a34ecb19f295046d5f026b96ae82f2fafb92a88cc54a2e
"""
import hashlib, math, pathlib, struct, sys, zlib

PICTURES = {'ultimate': 'a6793107f7307ba3b8a8d66b3e8a8accbbfae0eb2abfa91cfe04ff4e8e7e1695',
            'hx': 'be43681ae434b1ebacc7084e4a1d12475f12383d6111a227d2ac3e8bf318baa7',
            'wide': '6572ba36a9c6fbc8e233018239caef40ee40586fc34a7204ff214432a423833b'}
SHIPPED = {'dsee-hx.png': 'ef5960827e938f499678f334556b8f0a20212a435932fb70524f2d8a054e1a4c',
           'dsee-ultimate.png': '8135a81f74ea57a77b66b5797ec3223c5e2e4e1d7a8b96c5f36707c14fcd0501',
           'dsee-ultimate-wide.png': '21bb577b1e1bc20f23a34ecb19f295046d5f026b96ae82f2fafb92a88cc54a2e'}
CAP = 10            # "DSEE": capital height (px)
ASCENT, XHEIGHT = 2, 5      # "Ultimate": rows above the x-height (ascenders, the i's dot), x-height


def rnd(v):
    return math.floor(v + 0.5)


def read_png(path):
    """an 8-bit, non-interlaced, opaque RGB or RGBA PNG -> (width, height, luminance of each pixel)"""
    b = pathlib.Path(path).read_bytes()
    assert b[:8] == b'\x89PNG\r\n\x1a\n', path
    i, idat = 8, b''
    while i < len(b):
        n, kind = struct.unpack('>I4s', b[i:i + 8])
        body = b[i + 8:i + 8 + n]
        if kind == b'IHDR':
            w, h, depth, ctype, _, _, lace = struct.unpack('>IIBBBBB', body)
            assert depth == 8 and ctype in (2, 6) and lace == 0, (path, depth, ctype, lace)
            bpp = 4 if ctype == 6 else 3
        elif kind == b'IDAT':
            idat += body
        i += 12 + n
    raw, stride = zlib.decompress(idat), w * bpp
    lum, prev = [], bytearray(stride)
    for y in range(h):
        f = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            c = prev[x - bpp] if x >= bpp else 0
            up = prev[x]
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + up) & 255
            elif f == 3:
                line[x] = (line[x] + (a + up) // 2) & 255
            elif f == 4:
                p = a + up - c
                pa, pb, pc = abs(p - a), abs(p - up), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else up if pb <= pc else c)) & 255
            else:
                assert f == 0, f
        for x in range(w):
            assert bpp == 3 or line[x * 4 + 3] == 255, 'not opaque'
            r, g, bl = line[x * bpp:x * bpp + 3]
            lum.append((299 * r + 587 * g + 114 * bl) / 1000)
        prev = line
    return w, h, lum


class Ink:
    """each picture pixel's ink, 0..1: its luminance between `paper` (a little darker than the
    background's own, so its noise is clear) and `ink` (the text's). A partly inked pixel is taken
    as the anti-aliasing of a straight edge: its ink fills a slab of it on its inked side (against
    the neighbour with more ink, across the direction in which its neighbours differ most), so that
    an output pixel whose edges are a stroke's edges gets the stroke's whole ink."""
    def __init__(self, path, paper, ink):
        self.w, self.h, lum = read_png(path)
        border = lum[:self.w] + lum[-self.w:]
        assert min(border) > paper, 'background darker than expected'
        self.c = [max(0.0, min(1.0, (paper - v) / (paper - ink))) for v in lum]
        self.slabs = [self.slab(i % self.w, i // self.w) for i in range(len(self.c))]

    def at(self, x, y):
        return self.c[y * self.w + x] if 0 <= x < self.w and 0 <= y < self.h else 0.0

    def slab(self, x, y):
        """(x0, x1, y0, y1, density) of pixel x, y's ink, within the pixel"""
        v = self.at(x, y)
        if v == 0.0 or v >= 0.99:
            return 0.0, 1.0, 0.0, 1.0, v
        l, r, u, d = self.at(x - 1, y), self.at(x + 1, y), self.at(x, y - 1), self.at(x, y + 1)
        if abs(l - r) >= abs(u - d):
            return (0.0, v, 0.0, 1.0, 1.0) if l > r else (1.0 - v, 1.0, 0.0, 1.0, 1.0)
        return (0.0, 1.0, 0.0, v, 1.0) if u > d else (0.0, 1.0, 1.0 - v, 1.0, 1.0)

    def area(self, x0, x1, y0, y1, cols):
        """mean ink of the rectangle [x0, x1) x [y0, y1), counting only the columns in range `cols`"""
        tot = 0.0
        for y in range(math.floor(y0), math.ceil(y1)):
            for x in range(max(cols.start, math.floor(x0)), min(cols.stop, math.ceil(x1))):
                sx0, sx1, sy0, sy1, dens = self.slabs[y * self.w + x] if 0 <= x < self.w and 0 <= y < self.h else (0, 1, 0, 1, 0.0)
                fx = min(x1, x + sx1) - max(x0, x + sx0)
                fy = min(y1, y + sy1) - max(y0, y + sy0)
                if fx > 0 and fy > 0 and dens:
                    tot += fx * fy * dens
        return tot / ((x1 - x0) * (y1 - y0))


def stroke(vals, start, i):
    """edges of the stroke through cell i of a profile (its cells with ink, to the first empty cell on
    each side): its first and last fully inked cells, less and plus the partly inked cells outside
    them (the picture's anti-aliasing); without a fully inked cell, its centre -/+ half its ink"""
    a, b = i, i
    while a > 0 and vals[a - 1] > 0.0:
        a -= 1
    while b + 1 < len(vals) and vals[b + 1] > 0.0:
        b += 1
    full = [k for k in range(a, b + 1) if vals[k] >= 0.99]
    if full:
        return start + full[0] - sum(vals[a:full[0]]), start + full[-1] + 1 + sum(vals[full[-1] + 1:b + 1])
    tot = sum(vals[a:b + 1])
    mid = sum((k + 0.5) * vals[k] for k in range(a, b + 1)) / tot
    return start + mid - tot / 2, start + mid + tot / 2


def col(ink, x, y0, y1):
    return [ink.at(x, y) for y in range(y0, y1)]


def row(ink, y, x0, x1):
    return [ink.at(x, y) for x in range(x0, x1)]


class Line:
    """one line of text in the picture region `box` (x0, y0, x1, y1), which holds only it"""
    def __init__(self, ink, box):
        self.ink, self.box = ink, box
        x0, y0, x1, y1 = box
        assert not any(col(ink, x0, y0, y1) + col(ink, x1 - 1, y0, y1) + row(ink, y0, x0, x1) + row(ink, y1 - 1, x0, x1)), 'box cuts ink'
        # letters: runs of columns with ink (above a trace: the picture has faint smudges between some)
        has = [max(col(ink, x, y0, y1)) > 0.1 for x in range(x0, x1)]
        self.letters, x = [], 0
        while x < len(has):
            if has[x]:
                s = x
                while has[x]:
                    x += 1
                self.letters.append(range(x0 + s - 1, x0 + x + 1))
            x += 1

    def tall(self, x):
        """the longest run of rows in column x with at least half ink"""
        best = run = 0
        for v in col(self.ink, x, self.box[1], self.box[3]):
            run = run + 1 if v >= 0.5 else 0
            best = max(best, run)
        return best

    def vertical(self, x):
        """edges (y) of the longest stroke through column x"""
        x0, y0, x1, y1 = self.box
        vals = col(self.ink, x, y0, y1)
        best, run, at = 0, 0, 0
        for i, v in enumerate(vals):
            run = run + 1 if v >= 0.5 else 0
            if run > best:
                best, at = run, i
        return stroke(vals, y0, at)

    def fullest(self, xs):
        """of columns xs, the one with the most ink (the middle of a vertical stroke)"""
        return max(xs, key=lambda x: sum(col(self.ink, x, self.box[1], self.box[3])))

    def caps(self):
        """capital top and baseline: the edges of the line's fullest column (a capital's stem)"""
        return self.vertical(self.fullest([x for l in self.letters for x in l]))

    def edges(self, letter):
        """a letter's left and right edge: the furthest of its rows' outer strokes"""
        x0, y0, x1, y1 = self.box
        left, right = math.inf, -math.inf
        for y in range(y0, y1):
            vals = [self.ink.at(x, y) for x in letter]
            hits = [i for i, v in enumerate(vals) if v >= 0.5]
            if hits:
                left = min(left, stroke(vals, letter.start, hits[0])[0])
                right = max(right, stroke(vals, letter.start, hits[-1])[1])
        return left, right

    def stems(self, letter, least):
        """a letter's vertical strokes at least `least` rows long: [(left, right)], measured across each
        where it stands alone (the row in which its stroke is narrowest)"""
        cols = [x for x in letter if self.tall(x) >= least]
        groups = []
        for x in cols:
            if groups and x == groups[-1][-1] + 1:
                groups[-1].append(x)
            else:
                groups.append([x])
        out = []
        for g in groups:
            x = self.fullest(g)
            top, bottom = self.vertical(x)
            ys = range(math.ceil(top), math.floor(bottom))
            cuts = [stroke(row(self.ink, y, letter.start, letter.stop), letter.start, x - letter.start) for y in ys]
            out.append(min(cuts, key=lambda c: c[1] - c[0]))
        return out


def resample(ink, letter, xkeys, ykeys):
    """a letter through two piecewise-linear maps, [(source, output)] keys in x and in y: each output
    pixel is the mean ink of the source rectangle it maps from"""
    def back(keys, t):
        for (s0, t0), (s1, t1) in zip(keys, keys[1:]):
            if t0 <= t <= t1 and t1 > t0:
                return s0 + (s1 - s0) * (t - t0) / (t1 - t0)
        raise AssertionError(t)
    W, H = xkeys[-1][1], ykeys[-1][1]
    return [[ink.area(back(xkeys, tx), back(xkeys, tx + 1), back(ykeys, ty), back(ykeys, ty + 1), letter)
             for tx in range(W)] for ty in range(H)]


def set_line(line, ykeys, scale, xkeys_of):
    """the line's letters side by side, each from xkeys_of(letter, left, right) (output x from 0),
    the space between letters at `scale`, rounded, at least 1 px -> (rows of ink, [(x, w)])"""
    placed, x, prev = [], 0, None
    for letter in line.letters:
        left, right = line.edges(letter)
        if prev is not None:
            x += max(1, rnd((left - prev) * scale))
        xk = xkeys_of(letter, left, right)
        placed.append((x, resample(line.ink, letter, xk, ykeys)))
        x += xk[-1][1]
        prev = right
    H = ykeys[-1][1]
    img = [[0.0] * x for _ in range(H)]
    for px, g in placed:
        for y in range(H):
            for i, v in enumerate(g[y]):
                img[y][px + i] = v
    return img, [(px, len(g[0])) for px, g in placed]


def plain(scale):
    """x keys of a letter at `scale`: its left edge on a pixel edge, its width rounded"""
    return lambda letter, left, right: [(left, 0), (right, max(1, rnd((right - left) * scale)))]


def png(img, path):
    """white with the ink as alpha, 8-bit RGBA, in stored deflate blocks"""
    H, W = len(img), len(img[0])
    assert all(any(v > 0 for v in r) for r in (img[0], img[-1])) and all(any(r[x] > 0 for r in img) for x in (0, W - 1)), 'margin'
    raw = b''.join(b'\0' + bytes(c for v in r for c in (255, 255, 255, max(0, min(255, rnd(v * 255))))) for r in img)
    z = b'\x78\x01'
    for i in range(0, len(raw), 65535):
        part = raw[i:i + 65535]
        z += bytes([i + 65535 >= len(raw)]) + struct.pack('<HH', len(part), len(part) ^ 0xffff) + part
    z += struct.pack('>I', zlib.adler32(raw))
    chunk = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
    data = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', z) + chunk(b'IEND', b''))
    pathlib.Path(path).write_bytes(data)
    sha = hashlib.sha256(data).hexdigest()
    name = pathlib.Path(path).name
    print(f'{name}: {W}x{H}, sha256 {sha}', '(same as shipped)' if SHIPPED[name] == sha else '(NOT the shipped file)')
    return sha == SHIPPED[name]


def lowercase(ink, line):
    """the heights that set a lowercase line ("Ultimate") on the pixel grid, in the picture: its cap
    top, the bottom of the i's dot, and the three bars of its "e" (the last letter), which run from
    the x-height to the baseline"""
    utop, ubase = line.caps()
    e = line.letters[-1]
    el, er = line.edges(e)
    xtop, xbase = line.vertical(line.fullest(e))     # the e's left stem runs the x-height
    assert abs(xbase - ubase) < 0.6, (xbase, ubase)
    vals = col(ink, rnd((el + er) / 2), line.box[1], line.box[3])     # its middle column crosses its bars
    bars, y = [], 0
    while y < len(vals):
        if vals[y] >= 0.5:
            bars.append(stroke(vals, line.box[1], y))
            while y < len(vals) and vals[y] > 0.0:
                y += 1
        y += 1
    assert len(bars) == 3, bars
    # the i's dot: the letter whose ink has a gap above the x-height
    dots = [stroke(col(ink, x, line.box[1], rnd(xtop) - 1), line.box[1], rnd(utop) + 1 - line.box[1])
            for x in [line.fullest(l) for l in line.letters]
            if ink.at(x, rnd(utop) + 1) >= 0.5 and min(col(ink, x, rnd(utop) + 1, rnd(xtop))) == 0.0]
    assert len(dots) == 1, dots
    return utop, dots[0][1], bars


def grid(line, scale, stem_px, least):
    """x keys of the letters of a lowercase line: each vertical stroke (`least` rows or longer)
    `stem_px` px wide on whole pixels; the counters between strokes (at least 1 px) and the parts left
    of the first and right of the last at `scale`, rounded (a part that rounds to nothing is left out:
    the stroke's own anti-aliased edge)"""
    def keys(letter, left, right):
        st = line.stems(letter, least)
        lead = rnd((st[0][0] - left) * scale)
        pairs, x = ([(left, 0)] if lead else []), lead
        for i, (sl, sr) in enumerate(st):
            if i:
                x += max(1, rnd((sl - st[i - 1][1]) * scale))
            pairs += [(sl, x), (sr, x + stem_px)]
            x += stem_px
        tail = rnd((right - st[-1][1]) * scale)
        return pairs + ([(right, x + tail)] if tail else [])
    return keys


def ultimate(path):
    """DSEE over Ultimate: the picture's background is luminance 231, its text about 62"""
    ink = Ink(path, 225, 62)
    dsee = Line(ink, (95, 45, 305, 101))
    top, base = dsee.caps()
    s1 = CAP / (base - top)
    d, _ = set_line(dsee, [(top, 0), (base, CAP)], s1, plain(s1))
    ult = Line(ink, (95, 101, 305, 131))
    utop, dot, bars = lowercase(ink, ult)
    ykeys = [(utop, 0), (dot, 1), (bars[0][0], ASCENT), (bars[0][1], ASCENT + 1), (bars[1][0], ASCENT + 2),
             (bars[1][1], ASCENT + 3), (bars[2][0], ASCENT + 4), (bars[2][1], ASCENT + XHEIGHT)]
    s2 = XHEIGHT / (bars[2][1] - bars[0][0])
    u, upl = set_line(ult, ykeys, s2, grid(ult, s2, 1, rnd(0.4 * (bars[2][1] - bars[0][0]))))
    gap = rnd((utop - base) * s1)
    # centred on each other as in the picture
    cd = (dsee.edges(dsee.letters[0])[0] + dsee.edges(dsee.letters[-1])[1]) / 2
    cu = (ult.edges(ult.letters[0])[0] + ult.edges(ult.letters[-1])[1]) / 2
    shift = rnd((cu - cd) * s1 + (len(d[0]) - len(u[0])) / 2)
    left = min(0, shift)
    W = max(len(d[0]), shift + len(u[0])) - left
    img = [[0.0] * W for _ in range(CAP + gap + len(u))]
    for y, r in enumerate(d):
        for x, v in enumerate(r):
            img[y][x - left] = v
    for y, r in enumerate(u):
        for x, v in enumerate(r):
            img[CAP + gap + y][x + shift - left] = v
    print(f'DSEE Ultimate: DSEE {len(d[0])}x{CAP} at x {-left}, gap {gap}, Ultimate {len(u[0])}x{len(u)} at x {shift - left}'
          f' (scale {s1:.4f} / {s2:.4f}), letters {[w for _, w in upl]}')
    return img


def wide(path):
    """DSEE Ultimate on one line: the picture's background is white (noise down to 242 beside the
    letters), its text about 2. One scale for both words: DSEE's capitals 10 px; Ultimate's heights
    from the picture rounded on the grid, its baseline on DSEE's."""
    ink = Ink(path, 240, 2)
    dsee, ult = Line(ink, (8, 20, 245, 92)), Line(ink, (245, 20, 556, 92))
    top, base = dsee.caps()
    s = CAP / (base - top)
    d, _ = set_line(dsee, [(top, 0), (base, CAP)], s, plain(s))
    utop, dot, bars = lowercase(ink, ult)
    asc = rnd((bars[0][0] - utop) * s)
    src = [utop, dot, bars[0][0], bars[0][1], bars[1][0], bars[1][1], bars[2][0], bars[2][1]]
    rows = [0, min(asc - 1, max(1, rnd((dot - utop) * s))), asc] + [asc + rnd((k - bars[0][0]) * s) for k in src[3:]]
    for i in range(1, len(rows)):
        rows[i] = max(rows[i], rows[i - 1] + 1)     # every band at least a row
    assert rows[-1] == CAP, rows                    # Ultimate's baseline on DSEE's
    least = rnd(0.4 * (bars[2][1] - bars[0][0]))
    widths = sorted(r - l for letter in ult.letters for l, r in ult.stems(letter, least))
    stem = max(1, rnd(widths[len(widths) // 2] * s))
    u, upl = set_line(ult, list(zip(src, rows)), s, grid(ult, s, stem, least))
    gap = rnd((ult.edges(ult.letters[0])[0] - dsee.edges(dsee.letters[-1])[1]) * s)
    img = [d[y] + [0.0] * gap + u[y] for y in range(CAP)]
    print(f'DSEE Ultimate (one line): DSEE {len(d[0])}x{CAP}, gap {gap}, Ultimate {len(u[0])}x{CAP} (scale {s:.4f}),'
          f' rows {rows}, strokes {stem} px, letters {[w for _, w in upl]}')
    return img


def hx(path):
    """DSEE HX: the picture's background is white, its text about 61"""
    ink = Ink(path, 249, 61)
    line = Line(ink, (5, 15, 391, 89))
    top, base = line.caps()
    s = CAP / (base - top)
    img, pl = set_line(line, [(top, 0), (base, CAP)], s, plain(s))
    print(f'DSEE HX: {len(img[0])}x{CAP} (scale {s:.4f}), letters {[w for _, w in pl]}')
    return img


def main():
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    ult_src, hx_src, wide_src, out = sys.argv[1], sys.argv[2], sys.argv[3], pathlib.Path(sys.argv[4])
    for p, k in ((ult_src, 'ultimate'), (hx_src, 'hx'), (wide_src, 'wide')):
        if hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest() != PICTURES[k]:
            print(f'{p}: not the picture the shipped files were made from')
    ok = png(ultimate(ult_src), out / 'dsee-ultimate.png')
    ok = png(hx(hx_src), out / 'dsee-hx.png') and ok
    ok = png(wide(wide_src), out / 'dsee-ultimate-wide.png') and ok
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
