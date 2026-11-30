"""Read and write Sony NW (V2, AES) UPG firmware containers.

Python port of the Rockbox nwztools ``upgtool`` UPG V2 format with the
Walkman One key/IV pair used by Wampy's nw-installer. Only the AES (V2) format
used by NW-A30/A40/A50/ZX300/WM1 is implemented.

    python3 nwz-upg.py list    [-m MODEL] [-w] FILE.UPG
    python3 nwz-upg.py extract [-m MODEL] [-w] FILE.UPG OUTDIR [--only N ...]
    python3 nwz-upg.py create  [-m MODEL] [-w] FILE.UPG PART0 PART1 [...]

Walkman One firmware on every supported model accepts ``-m nw-wm1a -w``.
This tool only reads/writes local files. It never talks to a device.
"""
import argparse, hashlib, pathlib, struct, sys, zlib
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes


class AES:
    MODE_ECB, MODE_CBC = 'ecb', 'cbc'

    def __init__(self, key, mode, iv=None):
        self.c = Cipher(algorithms.AES(key), modes.ECB() if mode == 'ecb' else modes.CBC(iv))

    @classmethod
    def new(cls, key, mode, iv=None):
        return cls(key, mode, iv)

    def decrypt(self, data):
        d = self.c.decryptor()
        return d.update(data) + d.finalize()

    def encrypt(self, data):
        e = self.c.encryptor()
        return e.update(data) + e.finalize()

MODELS = {
    'nw-wm1a': 'e8d171a5d92f35eed9658c03fb9f86a169591659851fd7c49525f587a70b526c',
    'nw-wm1z': '2b07114f06d0f63b8ef8e31c8bc9332c7bd70281f7f8d2f80dab58cd36f82c82',
    'nw-zx300': '3ab5bbcb999463c50aaa957496b066c6b76a25f4505bf5b42c0bc4815cbe3db6',
    'nw-a30': 'c40d91e7efff3e3aa5c8831dd85526fe4972086283419c8cd8fa3b7dcd39dee4',
    'nw-a40': 'a0d2b1317794074aff77dd2afb9c7aa6b28d6cf24a5e5eb60df87a87eb562de5',
    'nw-a50': 'dd49de9dab2bce5a59090c01049576d537af6a313e5c0a2c24353937a87352d6',
}
PASS = {False: (b'9cc4419c8bef488c', b'6063ce1efa1d543a'),
        True: (b'9cc4419c8bef488e', b'6063ce1efa1d543b')}  # Walkman One
CHUNK = 4096


def keysig(model, walkman_one):
    passkey, iv = PASS[walkman_one]
    raw = AES.new(passkey, AES.MODE_CBC, iv).decrypt(bytes.fromhex(MODELS[model]))
    return raw[:16], raw[16:], iv


def read(path, model='nw-wm1a', walkman_one=True, only=None):
    data = bytearray(pathlib.Path(path).read_bytes())
    if hashlib.md5(data[16:]).digest() != bytes(data[:16]):
        raise SystemExit('MD5 mismatch: damaged UPG')
    key, sig, iv = keysig(model, walkman_one)
    ecb = AES.new(key, AES.MODE_ECB)
    hdr = ecb.decrypt(bytes(data[16:48]))
    if hdr[:16] != sig:
        raise SystemExit('Signature mismatch: wrong model/key for this UPG')
    count = struct.unpack_from('<I', hdr, 16)[0]
    table = ecb.decrypt(bytes(data[48:48 + 16 * count]))
    parts = []
    for i in range(count):
        off, size = struct.unpack_from('<II', table, 16 * i)
        if only is not None and i not in only:
            parts.append((off, size, None))
            continue
        padded = (size + 15) // 16 * 16
        body = AES.new(key, AES.MODE_CBC, iv).decrypt(bytes(data[off:off + padded]))
        parts.append((off, size, body[:size]))
    return parts


def create(path, files, model='nw-wm1a', walkman_one=True):
    key, sig, iv = keysig(model, walkman_one)
    blobs = [pathlib.Path(f).read_bytes() for f in files]
    if len(blobs) < 2:
        raise SystemExit('V2 UPG needs at least two files (script and md5/list)')
    header_size = 32 + 16 * len(blobs)
    offset = 16 + header_size
    table, body = b'', b''
    for blob in blobs:
        padded = (len(blob) + CHUNK - 1) // CHUNK * CHUNK
        chunk = blob + b'\0' * (padded - len(blob))
        body += AES.new(key, AES.MODE_CBC, iv).encrypt(chunk)
        table += struct.pack('<IIII', offset, padded, 0, 0)
        offset += padded
    header = sig + struct.pack('<IIII', len(blobs), 0, 0, 0) + table
    enc = AES.new(key, AES.MODE_ECB).encrypt(header)
    out = enc + body
    pathlib.Path(path).write_bytes(hashlib.md5(out).digest() + out)


def inflate(body):
    """Undo ``fwpup -z`` framing: repeated [u32 LE length][zlib stream]."""
    out, pos = bytearray(), 0
    while pos + 4 <= len(body):
        n = struct.unpack_from('<I', body, pos)[0]
        if n == 0 or pos + 4 + n > len(body):
            break
        out += zlib.decompress(body[pos + 4:pos + 4 + n])
        pos += 4 + n
    return bytes(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('action', choices=['list', 'extract', 'create'])
    ap.add_argument('-m', '--model', default='nw-wm1a', choices=sorted(MODELS))
    ap.add_argument('-w', '--walkman-one', action='store_true')
    ap.add_argument('-z', '--inflate', type=int, action='append', default=[],
                    help='undo fwpup -z chunked zlib framing for part N (repeatable)')
    ap.add_argument('--only', type=int, nargs='*')
    ap.add_argument('upg')
    ap.add_argument('rest', nargs='*')
    a = ap.parse_args()
    if a.action == 'create':
        create(a.upg, a.rest, a.model, a.walkman_one)
        print('wrote', a.upg)
        return
    only = set(a.only) if a.only else (set() if a.action == 'list' else None)
    parts = read(a.upg, a.model, a.walkman_one, only)
    for i, (off, size, body) in enumerate(parts):
        print(f'{i}: offset=0x{off:x} size={size}')
    if a.action == 'extract':
        out = pathlib.Path(a.rest[0])
        out.mkdir(parents=True, exist_ok=True)
        for i, (_, _, body) in enumerate(parts):
            if body is None:
                continue
            if i in a.inflate:
                body = inflate(body)
            (out / f'{i}.bin').write_bytes(body)
            print('extracted', out / f'{i}.bin', len(body))


if __name__ == '__main__':
    main()
