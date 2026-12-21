"""write zhuyin-phrases.bin (McBopomofo's phrases by Zhuyin syllables)"""
import struct
import sys

TONES = {'ˊ': 2, 'ˇ': 3, 'ˋ': 4, '˙': 5}
BOPOMOFO = set(chr(c) for c in range(0x3105, 0x312A))
MIN_SYL, MAX_SYL = 2, 6
SLOT = 12                           # syllable slot: toneless Zhuyin, UTF-8, NUL-padded


def split(syllable):
    """'ㄑㄧˋ' -> ('ㄑㄧ', 4), 'ㄊㄧㄢ' -> ('ㄊㄧㄢ', 1), None if not plain Zhuyin"""
    tone = 1
    if syllable and syllable[-1] in TONES:
        tone = TONES[syllable[-1]]
        syllable = syllable[:-1]
    if not syllable or len(syllable) > 3 or any(c not in BOPOMOFO for c in syllable):
        return None
    return syllable, tone


def main():
    mappings, occ_path, dst = sys.argv[1], sys.argv[2], sys.argv[3]
    occ = {}
    for line in open(occ_path, encoding='utf-8'):
        f = line.split()
        if len(f) == 2 and f[1].isdigit():
            occ[f[0]] = int(f[1])
    phrases = set()
    for line in open(mappings, encoding='utf-8'):
        f = line.split()
        if len(f) < 1 + MIN_SYL or len(f) > 1 + MAX_SYL:
            continue
        text, reading = f[0], [split(s) for s in f[1:]]
        if len(reading) != len(text) or None in reading or len(text.encode()) > 255:
            continue
        phrases.add((text, tuple(reading)))
    syllables = sorted({s for _, r in phrases for s, _ in r}, key=lambda s: s.encode())
    assert len(syllables) < 8192 and all(len(s.encode()) < SLOT for s in syllables)
    index = {s: i for i, s in enumerate(syllables)}
    # Most used first (listsearch keeps the first it finds)
    ordered = sorted(phrases, key=lambda p: (-occ.get(p[0], 0), p[0].encode(), p[1]))
    with open(dst, 'wb') as out:
        out.write(b'PMPH' + struct.pack('<III', 1, len(syllables), len(ordered)))
        for s in syllables:
            out.write(s.encode().ljust(SLOT, b'\0'))
        for text, reading in ordered:
            t = text.encode()
            out.write(struct.pack('<B', len(reading)))
            for s, tone in reading:
                out.write(struct.pack('<H', index[s] << 3 | tone))
            out.write(struct.pack('<B', len(t)) + t)
        size = out.tell()
    print('%d syllables, %d phrases, %d bytes' % (len(syllables), len(ordered), size))


if __name__ == '__main__':
    main()
