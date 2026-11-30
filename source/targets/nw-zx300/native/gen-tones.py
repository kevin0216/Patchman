"""Write zhuyin-tones.bin: the tones each character can take for each syllable.

    python3 source/targets/nw-zx300/native/gen-tones.py Unihan_Readings.txt source/targets/nw-zx300/bin/zhuyin-tones.bin

Unihan_Readings.txt is from Unicode's Unihan database (Unihan.zip,
https://www.unicode.org/Public/UCD/latest/ucd/, Unicode License V3). Readings
come from kMandarin, kHanyuPinyin and kXHC1983 for the CJK Unified Ideographs
(U+4E00..U+9FFF) and Extension A (U+3400..U+4DBF). Syllables are written as
Sony's Chinese input dictionary writes them: toneless, ü as "v". listsearch
uses the table to keep the Zhuyin candidates that can take the tone typed.

Format, little-endian:
  "PMTN", uint32 version (1), uint32 syllables, uint32 entries
  syllables x 8 bytes: the syllable, NUL padded, sorted
  entries x 8 bytes, sorted by (code point, syllable):
      uint32 code point, uint16 syllable index, uint8 tone mask (bit 1..5;
      5 is the neutral tone), uint8 0
"""
import re
import struct
import sys
import unicodedata

RANGES = ((0x3400, 0x4DBF), (0x4E00, 0x9FFF))
FIELDS = ('kMandarin', 'kHanyuPinyin', 'kXHC1983')
TONE_MARKS = {'̄': 1, '́': 2, '̌': 3, '̀': 4}


def split(reading):
    """'qì' -> ('qi', 4); 'lǜ' -> ('lv', 4); 'de' -> ('de', 5). None if not plain pinyin."""
    tone = 5
    base = []
    for ch in unicodedata.normalize('NFD', reading.strip().lower()):
        if ch in TONE_MARKS:
            tone = TONE_MARKS[ch]
        elif ch == '̈':          # diaeresis: u -> v (ü)
            if base and base[-1] == 'u':
                base[-1] = 'v'
        elif 'a' <= ch <= 'z':
            base.append(ch)
        elif ch == '̂':          # ê
            continue
        else:
            return None
    syllable = ''.join(base)
    if not re.fullmatch(r'[a-z]{1,6}', syllable):
        return None
    return syllable, tone


def readings(field, value):
    if field == 'kMandarin':
        return value.split()
    # kHanyuPinyin "10019.020:tiàn" (several groups); kXHC1983 "0001.010:ā"
    out = []
    for group in value.split():
        if ':' in group:
            out.extend(group.split(':', 1)[1].split(','))
    return out


def main():
    src, dst = sys.argv[1], sys.argv[2]
    tones = {}
    for line in open(src, encoding='utf-8'):
        if not line.startswith('U+'):
            continue
        code, field, value = line.rstrip('\n').split('\t', 2)
        if field not in FIELDS:
            continue
        cp = int(code[2:], 16)
        if not any(lo <= cp <= hi for lo, hi in RANGES):
            continue
        for r in readings(field, value):
            parsed = split(r)
            if parsed:
                syllable, tone = parsed
                tones[(cp, syllable)] = tones.get((cp, syllable), 0) | (1 << tone)
    syllables = sorted({s for _, s in tones})
    index = {s: i for i, s in enumerate(syllables)}
    entries = sorted((cp, index[s], mask) for (cp, s), mask in tones.items())
    with open(dst, 'wb') as f:
        f.write(b'PMTN' + struct.pack('<III', 1, len(syllables), len(entries)))
        for s in syllables:
            f.write(s.encode('ascii').ljust(8, b'\0'))
        for cp, i, mask in entries:
            f.write(struct.pack('<IHBB', cp, i, mask, 0))
    print('%d syllables, %d entries, %d bytes' % (len(syllables), len(entries), 16 + 8 * (len(syllables) + len(entries))))


if __name__ == '__main__':
    main()
