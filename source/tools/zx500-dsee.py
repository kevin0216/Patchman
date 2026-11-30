"""Extract DSEE Ultimate (Sony's DSEE AI engine and model) from your own NW-ZX500 firmware.

    python3 source/tools/zx500-dsee.py NW-ZX500_0000_V4_06_00_NW_WM_FW.UPG KEY_FILE OUT_DIR

KEY_FILE holds the 48-character firmware key (the ZX500/A100 "KAS"): AES-256
key = first 32 characters, IV = last 16. Nothing here prints or stores it. The
UPG is "NWWM" + header (128 bytes), then AES-256-CBC of an Android A/B OTA ZIP
whose payload.bin carries the vendor partition. Only the byte ranges needed
are decrypted: the ZIP directory, the payload manifest and the vendor
partition's operations.

Writes OUT_DIR/audio.primary.icx1295.so (32-bit vendor/lib/hw, its Effect*DPFDSX
engine) and OUT_DIR/DseeAi.bin (vendor/etc/DseeAi_ICX1295.bin, the 60000-byte
model), each checked against the hashes below (firmware V4.06.00). These are
Sony's files: keep them out of the source tree. build-zx300.py takes OUT_DIR
with --zx500-dsee. This tool only reads local files and never talks to a device.
"""
import bz2, hashlib, importlib.util, io, lzma, os, pathlib, struct, sys, tempfile, zipfile
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
WANT = {
    'audio.primary.icx1295.so': ('/lib/hw/audio.primary.icx1295.so',
                                 'dfd3481e5be322f306acef4fac08ce85b204821570597e72c541a1978ce305b8'),
    'DseeAi.bin': ('/etc/DseeAi_ICX1295.bin',
                   'dfc87d4b071c8b6a295690daefc2df889e827c393ae0411d54bcd14d5d3956f4'),
}


class Decrypted(io.RawIOBase):
    """The UPG's plaintext as a seekable file, decrypted block by block on demand."""
    def __init__(self, path, key, iv):
        self.f = open(path, 'rb')
        self.key, self.iv, self.pos = key, iv, 0
        if self.f.read(4) != b'NWWM':
            raise SystemExit('not a ZX500/A100 style UPG (no NWWM header)')
        clen = os.path.getsize(path) - 128
        if clen <= 0 or clen % 16:
            raise SystemExit('UPG body is not whole AES blocks')
        last = self._blocks(clen - 16, 16)
        pad = last[-1]
        if not 1 <= pad <= 16 or last[-pad:] != bytes([pad]) * pad:
            raise SystemExit('wrong key: the last block does not decrypt to valid padding')
        self.size = clen - pad

    def _blocks(self, start, n):  # start, n: multiples of 16, plaintext offsets
        if start == 0:
            iv = self.iv
        else:
            self.f.seek(128 + start - 16)
            iv = self.f.read(16)
        self.f.seek(128 + start)
        d = Cipher(algorithms.AES(self.key), modes.CBC(iv)).decryptor()
        return d.update(self.f.read(n)) + d.finalize()

    def readable(self): return True
    def seekable(self): return True
    def tell(self): return self.pos

    def seek(self, off, whence=0):
        self.pos = {0: off, 1: self.pos + off, 2: self.size + off}[whence]
        return self.pos

    def readinto(self, b):
        n = min(len(b), self.size - self.pos)
        if n <= 0:
            return 0
        s = self.pos // 16 * 16
        e = (self.pos + n + 15) // 16 * 16
        data = self._blocks(s, e - s)
        b[:n] = data[self.pos - s:self.pos - s + n]
        self.pos += n
        return n


def varint(b, i):
    r = s = 0
    while True:
        c = b[i]; i += 1; r |= (c & 0x7f) << s; s += 7
        if not c & 0x80:
            return r, i


def fields(b):
    i, out = 0, []
    while i < len(b):
        k, i = varint(b, i)
        f, t = k >> 3, k & 7
        if t == 0: v, i = varint(b, i)
        elif t == 1: v = b[i:i + 8]; i += 8
        elif t == 5: v = b[i:i + 4]; i += 4
        elif t == 2:
            n, i = varint(b, i); v = b[i:i + n]; i += n
        else: raise SystemExit('unexpected protobuf wire type %d' % t)
        out.append((f, v))
    return out


def vendor_image(payload, out):
    """Writes the vendor partition of an A/B full-OTA payload.bin (stream) to out."""
    head = payload.read(24)
    if head[:4] != b'CrAU':
        raise SystemExit('payload.bin has no CrAU header')
    version, msize = struct.unpack('>QQ', head[4:20])
    sigsize = struct.unpack('>I', head[20:24])[0] if version >= 2 else 0
    if version < 2:
        payload.seek(20)
    manifest = payload.read(msize)
    data0 = (24 if version >= 2 else 20) + msize + sigsize
    block = 4096
    for f, v in fields(manifest):
        if f == 3: block = v
    for f, v in fields(manifest):
        if f != 13: continue
        part = fields(v)
        if dict(part).get(1) != b'vendor': continue
        size = next((dict(fields(x)).get(1, 0) for k, x in part if k == 7), 0)
        out.truncate(size)
        for k, x in part:
            if k != 8: continue
            op = {'type': 0, 'off': 0, 'len': 0, 'dst': []}
            for kk, xx in fields(x):
                if kk == 1: op['type'] = xx
                elif kk == 2: op['off'] = xx
                elif kk == 3: op['len'] = xx
                elif kk == 6:
                    e = dict(fields(xx)); op['dst'].append((e.get(1, 0), e.get(2, 0)))
            if op['type'] in (6, 7):            # ZERO, DISCARD
                continue
            payload.seek(data0 + op['off'])
            d = payload.read(op['len'])
            if op['type'] == 1: d = bz2.decompress(d)
            elif op['type'] == 8: d = lzma.decompress(d)
            elif op['type'] != 0: raise SystemExit('vendor uses a delta operation (%d): needs a full OTA' % op['type'])
            pos = 0
            for start, num in op['dst']:
                out.seek(start * block); out.write(d[pos:pos + num * block]); pos += num * block
        return
    raise SystemExit('no vendor partition in payload.bin')


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    upg, keyfile, outdir = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    kas = keyfile.read_text().strip().encode()
    if len(kas) != 48:
        raise SystemExit('the key file must hold one 48-character key')
    plain = io.BufferedReader(Decrypted(upg, kas[:32], kas[32:]), 1 << 20)
    zf = zipfile.ZipFile(plain)
    info = zf.getinfo('payload.bin')
    if info.compress_type != zipfile.ZIP_STORED:
        raise SystemExit('payload.bin is compressed in the ZIP')
    spec = importlib.util.spec_from_file_location('ext4_read', HERE / 'ext4-read.py')
    ext4 = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ext4)
    outdir.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=outdir, prefix='.vendor-', suffix='.img') as img:
        with zf.open(info) as payload:
            vendor_image(payload, img)
        img.flush()
        fs = ext4.Ext4(img.name)
        for name, (path, sha) in WANT.items():
            data = fs.read(fs.lookup(path))
            got = hashlib.sha256(data).hexdigest()
            if got != sha:
                raise SystemExit(f'{path}: unexpected SHA256 {got} (this tool knows firmware V4.06.00)')
            (outdir / name).write_bytes(data)
            print(f'{outdir / name}: {len(data)} bytes, sha256 {sha}')


if __name__ == '__main__':
    main()
