#!/usr/bin/env python3
"""make-yeardb.py OUT_DIR: deterministic year-builder fixtures (Sony's MediaStore columns that
cache-builder.c reads), for running the old and new year-builder on the same inputs.

big.db       300 album artists x 1-4 albums (750 pairs; small enough that the builder's own 3 s budget
             holds under qemu with its photo lookups): names with
             quotes, backslashes, control characters, U+2028/U+2029, non-ASCII, '/', very long names;
             release years as integers, text, dates, 0, out of range, NULL, conflicting per album;
             non-music rows (media_type != 1) and out-of-range ids that the query must skip
huge.db      the same with 1600 artists (4000 pairs), run without photos
photos/      artist photos for some of big.db's artists: .jpg/.png/.JPG/.PNG, empty, over 8 MB
             (sparse), a symlink, a folder named like a photo, percent-encoded reserved characters
toobig.db    9000 pairs (over YEAR_LIMIT: the builder must refuse and write the empty script)
noschema.db  a valid SQLite file without Sony's tables
corrupt.db   not a database
"""
import os, random, sqlite3, sys, pathlib
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
rnd = random.Random(1730)
SCHEMA = '''CREATE TABLE object_body(object_id INTEGER PRIMARY KEY, media_type, albumartist_id, album_id, releaseyear_id, artist_id, title);
CREATE TABLE albumartists(id PRIMARY KEY, value UNIQUE); CREATE TABLE releaseyears(id PRIMARY KEY, value);'''
pieces = ["Kate Bush", "Björk", "坂本龍一", "AC/DC", "Guns N' Roses", 'The "Band"', "Back\\slash", "Tab\there",
          "Line Sep", "Para Sep", "Ctrl\x01\x1f", "Emoji \U0001F3B5", "Ünïcödé", "100%", "a<b>c", "x:y|z?*",
          "Sigur Rós", "Mötley Crüe", "Ελληνικά", "Русский", "עברית", "日本語のアーティスト", "  spaces  ", "dot."]
def name(i):
    p = pieces[i % len(pieces)]
    if i % 97 == 0: return p + " " + "L" * (300 + i % 900)      # long, still under 4096
    return f"{p} {i}" if i >= len(pieces) else p
def make(db, artists, albums_per, extra=True):
    if db.exists(): db.unlink()
    c = sqlite3.connect(db); c.executescript(SCHEMA)
    years = [1979, 2016, 0, 2020, "1999", "2001-05-17", "abc", None, 3000, 999, 1000, 2999, -5, "  1984", 1987.6, "0x7D0"]
    c.executemany("INSERT INTO releaseyears VALUES(?,?)", [(k + 1, v) for k, v in enumerate(years)])
    c.executemany("INSERT INTO albumartists VALUES(?,?)", [(a + 1, name(a)) for a in range(artists)])
    rows = []; oid = 1
    for a in range(artists):
        for b in range(albums_per(a)):
            for t in range(1 + (a + b) % 3):
                y = rnd.choice(range(1, len(years) + 1)) if (a + b + t) % 5 else (a + b) % len(years) + 1
                rows.append((oid, 1, a + 1, b + 1, y if (a * 7 + b) % 11 else None, a + 1, f"t{oid}")); oid += 1
    if extra:
        rows += [(oid, 2, 1, 1, 1, 1, "video"), (oid + 1, 1, 0, 1, 1, 1, "id 0"), (oid + 2, 1, 1, 16777216, 1, 1, "big id"),
                 (oid + 3, 1, 999999, 1, 1, 1, "no artist row")]
    rnd.shuffle(rows)
    c.executemany("INSERT INTO object_body VALUES(?,?,?,?,?,?,?)", rows); c.commit(); c.close()
make(out / "big.db", 300, lambda a: 1 + a % 4)
make(out / "huge.db", 1600, lambda a: 1 + a % 4)
make(out / "toobig.db", 3000, lambda a: 3, extra=False)
c = sqlite3.connect(out / "noschema.db"); c.execute("CREATE TABLE x(y)"); c.commit(); c.close()
(out / "corrupt.db").write_bytes(bytes(rnd.randrange(256) for _ in range(8192)))
ph = out / "photos"; ph.mkdir(exist_ok=True)
def enc(s): return "".join("%%%02X" % ord(ch) if (ch in '<>:"/\\|?*%' or ord(ch) < 32) else ch for ch in s)
for a in range(0, 300, 3):
    ext = [".jpg", ".png", ".JPG", ".PNG"][a % 4]
    f = ph / (enc(name(a)) + ext)
    try:
        if a % 21 == 0: f.write_bytes(b"")                       # empty: skipped
        elif a % 39 == 0:
            with open(f, "wb") as h: h.truncate(8 * 1024 * 1024 + 1)   # over 8 MB: skipped
        else: f.write_bytes(b"photo %d" % a)
    except OSError: pass                                     # names over the file system limit
for a in (14, 28):
    t = ph / (enc(name(a)) + ".png")
    if not t.exists(): t.write_bytes(b"png")
link = ph / (enc(name(36)) + ".jpg")
if link.exists() or link.is_symlink(): link.unlink()
os.symlink("elsewhere.jpg", link)                                # a symlink: lstat says not regular
(ph / (enc(name(43)) + ".jpg")).mkdir(exist_ok=True)             # a folder: skipped
print("fixtures in", out)
