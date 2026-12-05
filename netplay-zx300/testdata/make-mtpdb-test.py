#!/usr/bin/env python3
"""Make mtpdb-test.db for src/mtpdb.rs: a made-up music library laid out as Sony's media database
on the NW-ZX300 (/db/MTPDB.dat: object_body rows for storages, folders and songs, each with its
parent_id and filename). 512-byte pages, so object_body and sqlite_master span interior pages; one
long file name and one long CREATE TABLE are in overflow pages."""
import os
import sqlite3

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'mtpdb-test.db')
if os.path.exists(out):
    os.remove(out)
c = sqlite3.connect(out)
c.execute('PRAGMA page_size = 512')
c.execute('CREATE TABLE object_body ( object_id INTEGER PRIMARY KEY AUTOINCREMENT, tree_id INTEGER DEFAULT 0, '
          'parent_id INTEGER, reference_id INTEGER, object_type INTEGER NOT NULL, sort_str TEXT, title TEXT, '
          'mtime INTEGER, filename TEXT, filesize INTEGER )')
for i in range(12):
    cols = ', '.join('column_with_a_long_name_%d TEXT' % k for k in range(8 if i else 20))
    c.execute('CREATE TABLE extra%d ( id INTEGER PRIMARY KEY, %s )' % (i, cols))
    c.execute('CREATE INDEX extra%d_index ON extra%d (column_with_a_long_name_1, column_with_a_long_name_2)' % (i, i))


def add(oid, parent, kind, title, name):
    c.execute('INSERT INTO object_body (object_id, parent_id, reference_id, object_type, sort_str, title, mtime, '
              'filename, filesize) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
              (oid, parent, oid, kind, title.upper(), title, 1700000000 + oid, name, 1000 * oid))


for oid, name in ((1, 'internal'), (63, 'external'), (64, 'external1')):
    add(oid, 0, 1, name, name)
add(70, 63, 1, 'MUSIC', 'MUSIC')
add(71, 70, 1, 'Artist A', 'Artist A')
add(72, 71, 1, 'Album A', 'Album A')
add(1001, 72, 2, 'Song A', '01 Song A.flac')
add(80, 1, 1, 'MUSIC', 'MUSIC')
add(81, 80, 1, 'Artist B', 'Artist B')
add(1002, 81, 2, 'Song B', '02 Song B.mp3')
add(1003, 81, 2, 'Long', ('Long ' * 120).strip() + '.flac')
add(90, 64, 1, 'MUSIC', 'MUSIC')
add(1004, 90, 2, 'Song C', '03 Song C.flac')
add(82, 80, 1, 'Filler', 'Filler')
for oid in range(2000, 2400):
    add(oid, 82, 2, 'Track %d' % oid, '%05d Track.m4a' % oid)
c.commit()
c.execute('VACUUM')
c.close()
