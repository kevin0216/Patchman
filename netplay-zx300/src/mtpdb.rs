//! r50: where a song of Sony's music library is, from the library's database (/db/MTPDB.dat,
//! SQLite, written by Sony's media service). Sony's player screen knows the song by its id there
//! (the screen's entry_id is 0x10000000 | the object_id of the song's row in object_body, whose
//! tree_id is 1: on the Walkman, 268436707 for row 1251, the song on the screen); the row names the
//! file (filename) and its folder (parent_id), each folder's row its own, up to the storage's row
//! (no parent): "internal" is /contents, "external" the microSD card, /contents_ext.
//!
//! Why the file is read here and not asked of SQLite: netplayd has no SQLite, and a plain read
//! takes no lock, so the media service, which writes the database, never waits for netplayd. A
//! read that one of its writes crosses is noticed by the file change counter (header offset 24)
//! and done again. Only what this needs is read: the table b-trees (interior and leaf pages, with
//! overflow pages) and records with UTF-8 text.
//!
//! Why the database: netplayd runs as the media service's user, but the kernel does not show it
//! the service's open files (/proc/PID/fd: the service holds a capability netplayd has not), and
//! the file the service holds open is not always the song playing (it reads others of the album).

use std::fs::File;
use std::os::unix::fs::FileExt;
use std::path::{Path, PathBuf};

pub const DB: &str = "/db/MTPDB.dat";
/// the storages' rows and where they are
pub const STORAGES: &[(&str, &str)] = &[("internal", "/contents"), ("external", "/contents_ext")];

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    Null,
    Int(i64),
    Real(f64),
    Text(String),
    Blob(Vec<u8>),
}

impl Value {
    fn text(&self) -> String {
        match self {
            Value::Text(s) => s.clone(),
            _ => String::new(),
        }
    }
    fn int(&self) -> i64 {
        match self {
            Value::Int(v) => *v,
            _ => 0,
        }
    }
}

/// a SQLite varint at `at`: its value and length
fn varint(b: &[u8], at: usize) -> Option<(u64, usize)> {
    let mut v: u64 = 0;
    for i in 0..9 {
        let c = *b.get(at + i)?;
        if i == 8 {
            return Some(((v << 8) | c as u64, 9));
        }
        v = (v << 7) | (c & 0x7f) as u64;
        if c & 0x80 == 0 {
            return Some((v, i + 1));
        }
    }
    None
}

fn be16(b: &[u8], at: usize) -> Option<usize> {
    Some(u16::from_be_bytes(b.get(at..at + 2)?.try_into().ok()?) as usize)
}

fn be32(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_be_bytes(b.get(at..at + 4)?.try_into().ok()?))
}

/// a record's values
pub fn record(b: &[u8]) -> Result<Vec<Value>, String> {
    let bad = || "record".to_string();
    let (head, n) = varint(b, 0).ok_or_else(bad)?;
    let head = head as usize;
    if head > b.len() {
        return Err(bad());
    }
    let mut types = vec![];
    let mut at = n;
    while at < head {
        let (t, k) = varint(b, at).ok_or_else(bad)?;
        types.push(t);
        at += k;
    }
    let mut out = vec![];
    let mut at = head;
    for t in types {
        let size = match t {
            0 | 8 | 9 => 0,
            1..=4 => t as usize,
            5 => 6,
            6 | 7 => 8,
            10 | 11 => return Err(bad()),
            n => ((n - 12 - n % 2) / 2) as usize,
        };
        let v = b.get(at..at + size).ok_or_else(bad)?;
        out.push(match t {
            0 => Value::Null,
            8 => Value::Int(0),
            9 => Value::Int(1),
            1..=6 => Value::Int(v.iter().fold(if v[0] & 0x80 != 0 { -1i64 } else { 0 }, |a, c| (a << 8) | *c as i64)),
            7 => Value::Real(f64::from_be_bytes(v.try_into().map_err(|_| bad())?)),
            n if n % 2 == 0 => Value::Blob(v.to_vec()),
            _ => Value::Text(String::from_utf8_lossy(v).into_owned()),
        });
        at += size;
    }
    Ok(out)
}

/// A table's columns, from its CREATE TABLE: each name, and whether it is the row id (INTEGER
/// PRIMARY KEY: the record holds NULL there, the row's key is the value).
pub fn columns(sql: &str) -> Vec<(String, bool)> {
    let (Some(a), Some(b)) = (sql.find('('), sql.rfind(')')) else { return vec![] };
    if b <= a {
        return vec![];
    }
    let mut parts = vec![];
    let (mut depth, mut quote, mut cur) = (0i32, None::<char>, String::new());
    for c in sql[a + 1..b].chars() {
        match (quote, c) {
            (Some(q), _) if c == q => quote = None,
            (Some(_), _) => {}
            (None, '\'' | '"' | '`') => quote = Some(c),
            (None, '[') => quote = Some(']'),
            (None, '(') => depth += 1,
            (None, ')') => depth -= 1,
            (None, ',') if depth == 0 => {
                parts.push(std::mem::take(&mut cur));
                continue;
            }
            _ => {}
        }
        cur.push(c);
    }
    parts.push(cur);
    let mut out = vec![];
    for p in parts {
        let p = p.trim();
        let words: Vec<String> = p.split_whitespace().map(|w| w.to_ascii_uppercase()).collect();
        let Some(first) = words.first() else { continue };
        let first = first.split('(').next().unwrap_or("");
        if ["CONSTRAINT", "PRIMARY", "UNIQUE", "CHECK", "FOREIGN"].contains(&first) {
            continue;
        }
        let name = match p.chars().next() {
            Some(q @ ('"' | '`' | '[')) => {
                let end = if q == '[' { ']' } else { q };
                p[1..].split(end).next().unwrap_or("").to_string()
            }
            _ => p.split_whitespace().next().unwrap_or("").to_string(),
        };
        let key = words.windows(2).position(|w| w[0] == "PRIMARY" && w[1] == "KEY");
        let rowid = words.get(1).map(String::as_str) == Some("INTEGER")
            && key.is_some_and(|k| words.get(k + 2).map(String::as_str) != Some("DESC"));
        out.push((name, rowid));
    }
    out
}

struct Db {
    f: File,
    page: usize,
    usable: usize,
    reads: usize,
}

impl Db {
    /// the database and its change counter
    fn open(path: &Path) -> Result<(Db, u32), String> {
        let f = File::open(path).map_err(|e| format!("open: {e}"))?;
        let mut h = [0u8; 100];
        f.read_exact_at(&mut h, 0).map_err(|e| format!("header: {e}"))?;
        if &h[..16] != b"SQLite format 3\0" {
            return Err("not SQLite".into());
        }
        let page = match be16(&h, 16).unwrap_or(0) {
            1 => 65536,
            n => n,
        };
        if page < 512 || !page.is_power_of_two() || (h[20] as usize) >= page - 480 {
            return Err("page size".into());
        }
        if be32(&h, 56) != Some(1) {
            return Err("text not UTF-8".into());
        }
        let counter = be32(&h, 24).unwrap_or(0);
        Ok((Db { f, page, usable: page - h[20] as usize, reads: 0 }, counter))
    }

    fn read(&mut self, n: u32) -> Result<Vec<u8>, String> {
        self.reads += 1;
        if n == 0 || self.reads > 20_000 {
            return Err(format!("page {n}"));
        }
        let mut b = vec![0u8; self.page];
        self.f.read_exact_at(&mut b, (n as u64 - 1) * self.page as u64).map_err(|e| format!("page {n}: {e}"))?;
        Ok(b)
    }

    /// a table leaf cell at `at`: its row id, payload size and where the payload starts
    fn cell(b: &[u8], at: usize) -> Result<(i64, usize, usize), String> {
        let (size, n1) = varint(b, at).ok_or("cell")?;
        let (rowid, n2) = varint(b, at + n1).ok_or("cell")?;
        Ok((rowid as i64, size as usize, at + n1 + n2))
    }

    /// a cell's payload, with its overflow pages
    fn payload(&mut self, b: &[u8], size: usize, start: usize) -> Result<Vec<u8>, String> {
        let u = self.usable;
        if size > 1 << 24 {
            return Err("payload".into());
        }
        let local = if size <= u - 35 {
            size
        } else {
            let m = (u - 12) * 32 / 255 - 23;
            let k = m + (size - m) % (u - 4);
            if k <= u - 35 { k } else { m }
        };
        let mut out = b.get(start..start + local).ok_or("payload")?.to_vec();
        if local < size {
            let mut next = be32(b, start + local).ok_or("payload")?;
            while out.len() < size {
                let o = self.read(next)?;
                next = be32(&o, 0).ok_or("overflow")?;
                let take = (size - out.len()).min(u - 4);
                out.extend_from_slice(&o[4..4 + take]);
            }
        }
        Ok(out)
    }

    /// a b-tree page: its header's offset, kind and cells' offsets
    fn cells(&self, n: u32, b: &[u8]) -> Result<(usize, u8, Vec<usize>), String> {
        let off = if n == 1 { 100 } else { 0 };
        let kind = *b.get(off).ok_or("page")?;
        let count = be16(b, off + 3).ok_or("page")?;
        let first = off + if kind == 0x05 { 12 } else { 8 };
        let ptrs = (0..count).map(|i| be16(b, first + 2 * i).filter(|p| *p < b.len()).ok_or("cell pointer".to_string())).collect::<Result<Vec<_>, _>>()?;
        Ok((off, kind, ptrs))
    }

    /// the row `rowid` of the table at `root`
    fn find(&mut self, root: u32, rowid: i64) -> Result<Option<Vec<Value>>, String> {
        let mut n = root;
        for _ in 0..32 {
            let b = self.read(n)?;
            let (off, kind, cells) = self.cells(n, &b)?;
            match kind {
                0x05 => {
                    let mut next = be32(&b, off + 8).ok_or("page")?;
                    for at in cells {
                        let (key, _) = varint(&b, at + 4).ok_or("cell")?;
                        if rowid <= key as i64 {
                            next = be32(&b, at).ok_or("cell")?;
                            break;
                        }
                    }
                    n = next;
                }
                0x0d => {
                    for at in cells {
                        let (id, size, start) = Self::cell(&b, at)?;
                        if id == rowid {
                            return record(&self.payload(&b, size, start)?).map(Some);
                        }
                    }
                    return Ok(None);
                }
                _ => return Err(format!("page {n} is not a table's")),
            }
        }
        Err("too deep".into())
    }

    /// every row of the table at `n`
    fn scan(&mut self, n: u32, depth: usize, out: &mut Vec<Vec<Value>>) -> Result<(), String> {
        if depth > 32 || out.len() > 100_000 {
            return Err("too deep".into());
        }
        let b = self.read(n)?;
        let (off, kind, cells) = self.cells(n, &b)?;
        match kind {
            0x05 => {
                for at in cells {
                    self.scan(be32(&b, at).ok_or("cell")?, depth + 1, out)?;
                }
                self.scan(be32(&b, off + 8).ok_or("page")?, depth + 1, out)
            }
            0x0d => {
                for at in cells {
                    let (_, size, start) = Self::cell(&b, at)?;
                    out.push(record(&self.payload(&b, size, start)?)?);
                }
                Ok(())
            }
            _ => Err(format!("page {n} is not a table's")),
        }
    }

    /// a table's root page and columns, from sqlite_master
    fn table(&mut self, name: &str) -> Result<(u32, Vec<(String, bool)>), String> {
        let mut rows = vec![];
        self.scan(1, 0, &mut rows)?;
        let row = rows.iter().find(|r| r.first().map(Value::text).as_deref() == Some("table") && r.get(1).map(Value::text).as_deref() == Some(name)).ok_or(format!("no table {name}"))?;
        let root = row.get(3).map(Value::int).filter(|r| *r > 0 && *r <= u32::MAX as i64).ok_or("root page")?;
        Ok((root as u32, columns(&row.get(4).map(Value::text).unwrap_or_default())))
    }
}

/// a song as the library has it
#[derive(Clone, Debug, PartialEq)]
pub struct Song {
    pub path: PathBuf,
    pub title: String,
}

fn read_song(db: &Path, id: i64, storages: &[(&str, &str)]) -> Result<Song, String> {
    let (mut d, before) = Db::open(db)?;
    let (root, cols) = d.table("object_body")?;
    let at = |name: &str| cols.iter().position(|c| c.0 == name).ok_or(format!("no column {name}"));
    let (parent, file, title) = (at("parent_id")?, at("filename")?, at("title")?);
    let get = |r: &Vec<Value>, i: usize| r.get(i).cloned().unwrap_or(Value::Null);
    let mut names = vec![];
    let mut song_title = None;
    let mut cur = id;
    for _ in 0..64 {
        let row = d.find(root, cur)?.ok_or(format!("no row {cur}"))?;
        song_title.get_or_insert_with(|| get(&row, title).text());
        let name = get(&row, file).text();
        if name.is_empty() || name.contains('/') || name == "." || name == ".." {
            return Err(format!("row {cur}: no file name"));
        }
        names.push(name);
        cur = get(&row, parent).int();
        if cur <= 0 {
            break;
        }
    }
    if cur > 0 || names.len() < 2 {
        return Err("no storage".into());
    }
    names.reverse();
    let top = storages.iter().find(|s| s.0 == names[0]).ok_or("not on a known storage")?;
    let mut path = PathBuf::from(top.1);
    path.extend(&names[1..]);
    let (_, after) = Db::open(db)?;
    if after != before {
        return Err("written while read".into());
    }
    Ok(Song { path, title: song_title.unwrap_or_default() })
}

/// The song `id` of the library in `db` (the player screen's entry_id, or the row's object_id), on
/// one of `storages`: read again (up to 3 times, 150 ms apart) when the media service wrote while
/// it was read or the read failed.
pub fn song(db: &Path, id: i64, storages: &[(&str, &str)]) -> Result<Song, String> {
    let id = id & 0x0FFF_FFFF;   // (entry_id's top bits: 0x10000000)
    if id <= 0 {
        return Err("no id".into());
    }
    let mut last = String::new();
    for i in 0..3 {
        if i > 0 {
            std::thread::sleep(std::time::Duration::from_millis(150));
        }
        match read_song(db, id, storages) {
            Ok(s) => return Ok(s),
            Err(e) => last = e,
        }
    }
    Err(last)
}

#[cfg(test)]
mod tests {
    use super::*;

    // testdata/mtpdb-test.db: a made-up library as Sony's (made by testdata/make-mtpdb-test.py):
    // 512-byte pages, so object_body and sqlite_master span interior pages, and one long file name
    // in overflow pages
    fn db() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("testdata/mtpdb-test.db")
    }
    const AT: &[(&str, &str)] = &[("internal", "/contents"), ("external", "/contents_ext")];

    #[test]
    fn varints_and_records() {
        assert_eq!(varint(&[0x05], 0), Some((5, 1)));
        assert_eq!(varint(&[0x81, 0x00], 0), Some((128, 2)));
        assert_eq!(varint(&[0xff; 9], 0), Some((u64::MAX, 9)));
        assert_eq!(varint(&[0x81], 0), None);
        // header 5 bytes: NULL, 1-byte int -2, 2-byte int 300, text "ab"
        let r = record(&[5, 0, 1, 2, 17, 0xfe, 0x01, 0x2c, b'a', b'b']).unwrap();
        assert_eq!(r, vec![Value::Null, Value::Int(-2), Value::Int(300), Value::Text("ab".into())]);
        assert!(record(&[3, 1, 17, 7]).is_err());
    }

    #[test]
    fn columns_from_create_table() {
        let c = columns("CREATE TABLE object_body ( object_id INTEGER PRIMARY KEY AUTOINCREMENT, parent_id INTEGER, \"file name\" TEXT DEFAULT 'a,b', size NUMERIC(10, 2), PRIMARY KEY (x), UNIQUE (y) )");
        assert_eq!(c, vec![("object_id".into(), true), ("parent_id".into(), false), ("file name".into(), false), ("size".into(), false)]);
        assert_eq!(columns("CREATE TABLE t (id INTEGER PRIMARY KEY DESC, b)"), vec![("id".into(), false), ("b".into(), false)]);
        assert_eq!(columns("CREATE TABLE t (id INT PRIMARY KEY)"), vec![("id".into(), false)]);
    }

    #[test]
    fn songs_and_their_files() {
        let s = song(&db(), 1001, AT).unwrap();
        assert_eq!(s, Song { path: "/contents_ext/MUSIC/Artist A/Album A/01 Song A.flac".into(), title: "Song A".into() });
        // as the player screen's entry_id gives it
        assert_eq!(song(&db(), 0x1000_0000 | 1001, AT).unwrap(), s);
        let s = song(&db(), 1002, AT).unwrap();
        assert_eq!(s, Song { path: "/contents/MUSIC/Artist B/02 Song B.mp3".into(), title: "Song B".into() });
        // a long name, in overflow pages
        let s = song(&db(), 1003, AT).unwrap();
        assert_eq!(s.path, PathBuf::from(format!("/contents/MUSIC/Artist B/{}.flac", "Long ".repeat(120).trim_end())));
        // every song row of the filler, whatever page it is on
        for id in 2000..2400 {
            let s = song(&db(), id, AT).unwrap();
            assert_eq!(s.path, PathBuf::from(format!("/contents/MUSIC/Filler/{id:05} Track.m4a")), "{id}");
            assert_eq!(s.title, format!("Track {id}"));
        }
    }

    #[test]
    fn what_is_not_a_song_here() {
        assert_eq!(song(&db(), 999_999, AT), Err("no row 999999".into()));
        assert_eq!(song(&db(), 0, AT), Err("no id".into()));
        assert_eq!(song(&db(), 0x1000_0000, AT), Err("no id".into()));
        // on a storage it does not know
        assert_eq!(song(&db(), 1004, AT), Err("not on a known storage".into()));
        assert_eq!(song(&db(), 1001, &AT[..1]), Err("not on a known storage".into()));
        // a storage's own row is not a song's
        assert_eq!(song(&db(), 63, AT), Err("no storage".into()));
        assert!(song(Path::new("/nonexistent/x.db"), 1001, AT).unwrap_err().starts_with("open"));
        assert_eq!(song(Path::new(file!()), 1001, AT), Err("not SQLite".into()));
    }
}
