"""Write the cassette screen's tapes and reels from your own copy of Wampy.

    python3 source/tools/cassette-art.py WAMPY_INSTALLER.exe|cassette.tar.gz OUTDIR

Nextman r45 (owner's request): the cassette screen picks a tape and reels by the song's format, as
Wampy does (github.com/unknown321/wampy, USAGE.md "Cassette"). Wampy's tapes and reels are Sony's
NW-A100 cassette artwork, which Wampy ships as ETC1 textures (cassette.tar.gz: tape/NAME/tape.pkm,
800 x 480; reel/NAME/atlas.pkm, 57 frames of 528 x 116 listed in atlas.txt). Patchman v1.5.1 ships
one of them, the UCX tape and the standard reels, decoded the same way: its assets/tape.png is
Wampy's ucx tape pixel for pixel, and its assets/reels.png is Wampy's "other" reels, each frame
halved with Lanczos and padded by 2 px of its own edge (264 x 58 frames in 268 x 62 cells, 4 to a
row: 1072 x 930, under the 2048 px Sony's player keeps its textures to). This tool writes the rest
the same way. None of it is in this repository: tools/build-zx300.py takes the folder with
--cassette-art (overlay.json names its files $CASSETTE/NAME), as it takes Sony's ZX500 files.

OUTDIR gets tape-NAME.png for Wampy's nine tapes (ahf bhf chf duad jhf metal metal_master ucx ucx_s)
and reels-NAME.png for its three reels (chf metal_master other). The input is Wampy's Windows
installer (an NSIS installer: the payload tar holding cassette.tar.gz is found in it) or
cassette.tar.gz itself. Needs Pillow (for the Lanczos halving); ETC1 is decoded here.
This tool only reads and writes local files.
"""
import io, lzma, pathlib, struct, sys, tarfile, zlib

sys.dont_write_bytecode = True
TAPES = ('ahf', 'bhf', 'chf', 'duad', 'jhf', 'metal', 'metal_master', 'ucx', 'ucx_s')
REELS = ('chf', 'metal_master', 'other')
FRAME_W, FRAME_H, FRAMES, PAD, ACROSS = 264, 58, 57, 2, 4


def nsis_blobs(exe):
    """The files of an NSIS 2 installer, compressed one by one (LZMA or deflate) or as one."""
    off = next((o for o in range(0, len(exe) - 28, 512)
                if exe[o + 4:o + 8] == b'\xef\xbe\xad\xde' and exe[o + 8:o + 20] == b'NullsoftInst'), None)
    if off is None:
        raise SystemExit('not an NSIS installer')
    length = struct.unpack('<I', exe[off + 24:off + 28])[0]
    data = exe[off + 28:off + length]

    def unpack(buf):
        if buf[:1] == b'\x5d':          # LZMA: properties byte, dictionary size, raw stream
            props, dsz = buf[0], struct.unpack('<I', buf[1:5])[0]
            f = {'id': lzma.FILTER_LZMA1, 'dict_size': dsz, 'lc': props % 9, 'lp': props // 9 % 5, 'pb': props // 45}
            return lzma.LZMADecompressor(lzma.FORMAT_RAW, filters=[f]).decompress(buf[5:])
        return zlib.decompress(buf, -15)

    first = struct.unpack('<I', data[:4])[0]
    if data[:1] == b'\x5d' and not first & 0x80000000:   # solid: one stream of length-prefixed files
        data, solid = unpack(data), True
    else:
        solid = False
    i = 0
    while i + 4 <= len(data):
        w = struct.unpack('<I', data[i:i + 4])[0]
        n = w & 0x7fffffff
        blob = data[i + 4:i + 4 + n]
        if not solid and w & 0x80000000:
            try:
                blob = unpack(blob)
            except (lzma.LZMAError, zlib.error):
                blob = b''
        yield blob
        i += 4 + n


def cassette_tar(path):
    raw = pathlib.Path(path).read_bytes()
    if raw[:2] == b'\x1f\x8b':
        return raw
    for blob in nsis_blobs(raw):
        try:
            with tarfile.open(fileobj=io.BytesIO(blob)) as t:
                m = next((m for m in t.getmembers() if m.name.lstrip('./') == 'cassette.tar.gz'), None)
                if m:
                    return t.extractfile(m).read()
        except tarfile.TarError:
            pass
    raise SystemExit('no cassette.tar.gz in ' + str(path))


MODIFIERS = ((2, 8), (5, 17), (9, 29), (13, 42), (18, 60), (24, 80), (33, 106), (47, 183))


def etc1(pkm):
    """An ETC1 .pkm texture as (width, height, RGB bytes)."""
    if pkm[:6] != b'PKM 10':
        raise SystemExit('not an ETC1 PKM texture')
    ew, eh, w, h = struct.unpack('>4H', pkm[8:16])
    out = bytearray(w * h * 3)
    clamp = lambda v: 0 if v < 0 else 255 if v > 255 else v
    pos = 16
    for by in range(0, eh, 4):
        for bx in range(0, ew, 4):
            b = int.from_bytes(pkm[pos:pos + 8], 'big')
            pos += 8
            if b >> 33 & 1:     # differential: 5-bit base and a 3-bit signed difference
                def five(v): return v << 3 | v >> 2
                base, cols = [], []
                for shift in (59, 51, 43):
                    v, d = b >> shift & 31, b >> (shift - 3) & 7
                    d = d - 8 if d > 3 else d
                    cols.append((five(v), five((v + d) & 31)))
            else:               # individual: two 4-bit colours
                cols = [((b >> s & 15) * 17, (b >> (s - 4) & 15) * 17) for s in (60, 52, 44)]
            c1 = (cols[0][0], cols[1][0], cols[2][0])
            c2 = (cols[0][1], cols[1][1], cols[2][1])
            t1, t2 = MODIFIERS[b >> 37 & 7], MODIFIERS[b >> 34 & 7]
            flip = b >> 32 & 1
            for x in range(4):
                px = bx + x
                if px >= w:
                    continue
                for y in range(4):
                    py = by + y
                    if py >= h:
                        continue
                    i = x * 4 + y
                    idx = (b >> (16 + i) & 1) << 1 | (b >> i & 1)
                    second = (y >= 2) if flip else (x >= 2)
                    base, table = (c2, t2) if second else (c1, t1)
                    m = (table[0], table[1], -table[0], -table[1])[idx]
                    o = (py * w + px) * 3
                    out[o:o + 3] = bytes((clamp(base[0] + m), clamp(base[1] + m), clamp(base[2] + m)))
    return w, h, bytes(out)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    from PIL import Image
    out = pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    files = {}
    with tarfile.open(fileobj=io.BytesIO(cassette_tar(sys.argv[1]))) as t:
        for m in t.getmembers():
            if m.isfile():
                files[m.name.lstrip('./')] = t.extractfile(m).read()
    for name in TAPES:
        w, h, rgb = etc1(files[f'tape/{name}/tape.pkm'])
        assert (w, h) == (800, 480), (name, w, h)
        Image.frombytes('RGB', (w, h), rgb).save(out / f'tape-{name}.png', compress_level=9)
        print(f'tape-{name}.png')
    rows = (FRAMES + ACROSS - 1) // ACROSS
    for name in REELS:
        w, h, rgb = etc1(files[f'reel/{name}/atlas.pkm'])
        atlas = Image.frombytes('RGB', (w, h), rgb)
        frames = [tuple(map(int, line.split())) for line in files[f'reel/{name}/atlas.txt'].decode().split('\n') if line.strip()]
        assert len(frames) == FRAMES, (name, len(frames))
        sheet = Image.new('RGB', (ACROSS * (FRAME_W + 2 * PAD), rows * (FRAME_H + 2 * PAD)))
        for i, (fx, fy, fw, fh) in enumerate(frames):
            small = atlas.crop((fx, fy, fx + fw, fy + fh)).resize((FRAME_W, FRAME_H), Image.Resampling.LANCZOS)
            cell = Image.new('RGB', (FRAME_W + 2 * PAD, FRAME_H + 2 * PAD))
            # the frame, then its own edge rows and columns out to the cell's edge (no bleeding
            # between frames when the GPU filters at a frame's border)
            cell.paste(small, (PAD, PAD))
            for k in range(PAD):
                cell.paste(small.crop((0, 0, FRAME_W, 1)), (PAD, k))
                cell.paste(small.crop((0, FRAME_H - 1, FRAME_W, FRAME_H)), (PAD, PAD + FRAME_H + k))
            for k in range(PAD):
                cell.paste(cell.crop((PAD, 0, PAD + 1, cell.height)), (k, 0))
                cell.paste(cell.crop((PAD + FRAME_W - 1, 0, PAD + FRAME_W, cell.height)), (PAD + FRAME_W + k, 0))
            sheet.paste(cell, ((i % ACROSS) * cell.width, (i // ACROSS) * cell.height))
        sheet.save(out / f'reels-{name}.png', compress_level=9)
        print(f'reels-{name}.png')


if __name__ == '__main__':
    main()
