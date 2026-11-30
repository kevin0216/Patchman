"""Minimal read-only ext4 image reader (no mount, no root, no dependencies).

    python3 ext4-read.py IMAGE ls   /path
    python3 ext4-read.py IMAGE get  /path/in/image  LOCAL_FILE
    python3 ext4-read.py IMAGE stat /path
    python3 ext4-read.py IMAGE find [/path]          # recursive listing

Supports extents and classic block maps, linear/htree directories (read
linearly), fast and slow symlinks. Intended for inspecting Sony system images
on a build host. It never writes to the image.
"""
import os, stat as st, struct, sys


class Ext4:
    def __init__(self, path):
        self.f = open(path, 'rb')
        sb = self._raw(1024, 1024)
        if struct.unpack_from('<H', sb, 0x38)[0] != 0xEF53:
            raise SystemExit('not an ext2/3/4 image')
        self.bs = 1024 << struct.unpack_from('<I', sb, 0x18)[0]
        self.ipg = struct.unpack_from('<I', sb, 0x28)[0]
        self.isz = struct.unpack_from('<H', sb, 0x58)[0]
        self.first = struct.unpack_from('<I', sb, 0x14)[0]
        incompat = struct.unpack_from('<I', sb, 0x60)[0]
        self.b64 = bool(incompat & 0x80)
        self.dsz = struct.unpack_from('<H', sb, 0xFE)[0] if self.b64 else 32
        self.dsz = self.dsz or 32
        self.gdt = (self.first + 1) * self.bs

    def _raw(self, off, n):
        self.f.seek(off)
        return self.f.read(n)

    def inode(self, ino):
        g, i = divmod(ino - 1, self.ipg)
        d = self._raw(self.gdt + g * self.dsz, self.dsz)
        table = struct.unpack_from('<I', d, 8)[0]
        if self.b64 and self.dsz >= 64:
            table |= struct.unpack_from('<I', d, 0x28)[0] << 32
        return self._raw(table * self.bs + i * self.isz, self.isz)

    @staticmethod
    def meta(raw):
        mode, uid, size_lo = struct.unpack_from('<HHI', raw, 0)
        gid = struct.unpack_from('<H', raw, 0x18)[0]
        flags = struct.unpack_from('<I', raw, 0x20)[0]
        size_hi = struct.unpack_from('<I', raw, 0x6C)[0]
        uid |= struct.unpack_from('<H', raw, 0x78)[0] << 16
        gid |= struct.unpack_from('<H', raw, 0x7A)[0] << 16
        return mode, uid, gid, size_lo | size_hi << 32, flags

    def _extents(self, node):
        magic, entries, _, depth = struct.unpack_from('<HHHH', node, 0)
        assert magic == 0xF30A, 'bad extent header'
        for k in range(entries):
            e = node[12 + 12 * k:24 + 12 * k]
            if depth == 0:
                lblk, ln, hi, lo = struct.unpack('<IHHI', e)
                if ln > 32768:
                    ln -= 32768  # uninitialised extent: reads as zeroes
                    yield lblk, None, ln
                else:
                    yield lblk, (hi << 32) | lo, ln
            else:
                _, lo, hi = struct.unpack_from('<IIH', e)
                yield from self._extents(self._raw(((hi << 32) | lo) * self.bs, self.bs))

    def _blockmap(self, raw):
        ptrs = struct.unpack_from('<15I', raw, 0x28)
        per = self.bs // 4
        lblk = 0

        def walk(b, level):
            nonlocal lblk
            if level == 0:
                yield lblk, b or None, 1
                lblk += 1
                return
            if b == 0:
                lblk += per ** level
                return
            for p in struct.unpack(f'<{per}I', self._raw(b * self.bs, self.bs)):
                yield from walk(p, level - 1)
        for p in ptrs[:12]:
            yield from walk(p, 0)
        for lvl, p in zip((1, 2, 3), ptrs[12:]):
            yield from walk(p, lvl)

    def read(self, ino):
        raw = self.inode(ino)
        mode, _, _, size, flags = self.meta(raw)
        if st.S_ISLNK(mode) and size < 60 and not flags & 0x80000:
            return raw[0x28:0x28 + size]
        out = bytearray(size)
        runs = self._extents(raw[0x28:0x28 + 60]) if flags & 0x80000 else self._blockmap(raw)
        for lblk, pblk, ln in runs:
            start = lblk * self.bs
            if start >= size:
                continue
            n = min(ln * self.bs, size - start)
            if pblk is not None:
                out[start:start + n] = self._raw(pblk * self.bs, n)
        return bytes(out)

    def listdir(self, ino):
        data, pos = self.read(ino), 0
        while pos + 8 <= len(data):
            child, reclen, nlen, _ = struct.unpack_from('<IHBB', data, pos)
            if reclen < 8:
                break
            if child:
                name = data[pos + 8:pos + 8 + nlen].decode('utf-8', 'replace')
                if name not in ('.', '..'):
                    yield name, child
            pos += reclen

    def lookup(self, path, follow=True, depth=0):
        ino = 2
        parts = [p for p in path.split('/') if p]
        for idx, part in enumerate(parts):
            found = dict(self.listdir(ino)).get(part)
            if found is None:
                raise FileNotFoundError(path)
            mode = self.meta(self.inode(found))[0]
            last = idx == len(parts) - 1
            if st.S_ISLNK(mode) and (follow or not last) and depth < 16:
                target = self.read(found).decode()
                base = '/' + '/'.join(parts[:idx])
                nxt = target if target.startswith('/') else os.path.normpath(base + '/' + target)
                rest = '/'.join(parts[idx + 1:])
                return self.lookup(nxt + ('/' + rest if rest else ''), follow, depth + 1)
            ino = found
        return ino


def describe(fs, ino, name):
    mode, uid, gid, size, _ = fs.meta(fs.inode(ino))
    extra = ' -> ' + fs.read(ino).decode('utf-8', 'replace') if st.S_ISLNK(mode) else ''
    return f'{st.filemode(mode)} {uid:>5}:{gid:<5} {size:>10} {name}{extra}'


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    fs, cmd = Ext4(sys.argv[1]), sys.argv[2]
    path = sys.argv[3] if len(sys.argv) > 3 else '/'
    if cmd == 'ls':
        for name, child in sorted(fs.listdir(fs.lookup(path))):
            print(describe(fs, child, name))
    elif cmd == 'stat':
        print(describe(fs, fs.lookup(path, follow=False), path))
    elif cmd == 'get':
        data = fs.read(fs.lookup(path))
        open(sys.argv[4], 'wb').write(data)
        print(f'{path}: {len(data)} bytes')
    elif cmd == 'find':
        def walk(ino, prefix):
            for name, child in sorted(fs.listdir(ino)):
                full = prefix.rstrip('/') + '/' + name
                print(describe(fs, child, full))
                if st.S_ISDIR(fs.meta(fs.inode(child))[0]):
                    walk(child, full)
        walk(fs.lookup(path), path)
    else:
        raise SystemExit(__doc__)


if __name__ == '__main__':
    main()
