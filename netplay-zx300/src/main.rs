//! netplayd — Patchman's network player for the NW-ZX300 (signed-out YouTube Music, DLNA renderer).
//! `netplayd serve` is the daemon (serve.rs); the other commands are tests used on a computer.

mod auth;
mod cache;
mod decode;
mod dlna;
mod homecache;
mod http;
mod jsc;
mod library;
mod logq;
mod mtpdb;
mod net;
mod offline;
mod output;
mod pair;
mod renew;
mod player;
mod resample;
mod serve;
mod sonylrc;
mod spectrum;
mod yt;

pub const NAME: &str = "Walkman NW-ZX300";

use std::io::Write;

/// `netplayd serve` runs the daemon in a child and starts it again if it is killed (2026-11-29:
/// the kernel's low-memory killer took netplayd with its solver, and the page waited for it for
/// good). A child that ends normally (another daemon holds the lock) ends the supervisor too; a
/// child that keeps dying is given up after 5 starts in 10 minutes.
fn supervise() {
    let exe = std::env::current_exe().unwrap_or_else(|_| "/system/vendor/patchman/netplayd".into());
    let mut starts: Vec<std::time::Instant> = vec![];
    loop {
        starts.retain(|t| t.elapsed() < std::time::Duration::from_secs(600));
        if starts.len() >= 5 {
            eprintln!("[netplayd] stopped 5 times in 10 minutes; not starting it again");
            return;
        }
        starts.push(std::time::Instant::now());
        let status = match std::process::Command::new(&exe).arg("serve").env("NETPLAYD_CHILD", "1").status() {
            Ok(s) => s,
            Err(e) => { eprintln!("[netplayd] cannot start: {e}"); return; }
        };
        if status.success() {
            return;
        }
        eprintln!("[netplayd] daemon ended ({status}); starting it again");
        std::thread::sleep(std::time::Duration::from_secs(2));
    }
}

fn usage() -> ! {
    eprintln!(
        "usage: netplayd serve | yt-home | yt-search QUERY | yt-browse ID | yt-more 'ID PARAMS' | yt-next VIDEO\n\
         \x20      netplayd yt-player | jsc-store PLAYER FILE | jsc-solve PLAYER N [SIG]\n\
         \x20      netplayd yt-lyrics TITLE [ARTIST [SECONDS]] | library-song DB ID...\n\
         \x20      netplayd yt-decode VIDEO OUT.wav [SECONDS] | url-decode URL OUT.wav [SECONDS]"
    );
    std::process::exit(2)
}

fn print_page(p: &yt::Page) {
    println!("# {} | {}", p.title, p.subtitle);
    for s in &p.sections {
        println!("== {} ({} items)", if s.title.is_empty() { "-" } else { &s.title }, s.items.len());
        if !s.more.is_empty() {
            println!("   more: {}", s.more);   // (r41: yt-more ARG)
        }
        for i in s.items.iter().take(4) {
            println!("   [{}] {} | {} | v={} b={} d={}", i.k, trunc(&i.t, 40), trunc(&i.s, 40), i.v, i.b, i.d);
        }
    }
}

fn trunc(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}

fn write_wav(path: &str, rate: u32, ch: u16, samples: &[i16]) -> std::io::Result<()> {
    let mut f = std::fs::File::create(path)?;
    let data = (samples.len() * 2) as u32;
    f.write_all(b"RIFF")?;
    f.write_all(&(36 + data).to_le_bytes())?;
    f.write_all(b"WAVEfmt ")?;
    f.write_all(&16u32.to_le_bytes())?;
    f.write_all(&1u16.to_le_bytes())?;
    f.write_all(&ch.to_le_bytes())?;
    f.write_all(&rate.to_le_bytes())?;
    f.write_all(&(rate * ch as u32 * 2).to_le_bytes())?;
    f.write_all(&(ch * 2).to_le_bytes())?;
    f.write_all(&16u16.to_le_bytes())?;
    f.write_all(b"data")?;
    f.write_all(&data.to_le_bytes())?;
    for s in samples {
        f.write_all(&s.to_le_bytes())?;
    }
    Ok(())
}

fn decode_to_wav(src: http::HttpSource, url: &str, out: &str, secs: f64) -> Result<(), String> {
    let hint = decode::hint_from(src.content_type(), url);
    let mime = src.content_type().to_string();
    let t0 = std::time::Instant::now();
    let mut tr = decode::Track::open_streaming(Box::new(src), hint, &mime)?;
    println!("open {:.2}s: {} {} Hz {} ch {} bit, {:.1}s", t0.elapsed().as_secs_f64(), tr.codec, tr.rate, tr.channels, tr.bits, tr.seconds);
    if secs > 5.0 {
        let landed = tr.seek(secs / 2.0)?;
        println!("seek to {:.1}s landed at {:.2}s", secs / 2.0, landed);
    }
    let mut buf = vec![];
    let mut pcm: Vec<i16> = vec![];
    let want = (secs.min(30.0) * tr.rate as f64 * tr.channels as f64) as usize;
    while pcm.len() < want {
        match tr.next(&mut buf)? {
            Some(()) => pcm.extend(buf.iter().map(|s| (*s >> 16) as i16)),
            None => break,
        }
    }
    write_wav(out, tr.rate, tr.channels, &pcm).map_err(|e| e.to_string())?;
    println!("decoded {:.1}s in {:.2}s total", pcm.len() as f64 / (tr.rate as f64 * tr.channels as f64), t0.elapsed().as_secs_f64());
    Ok(())
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 2 {
        usage()
    }
    if a[1] == "serve" {
        // r41: quiet unless in debug mode, and the log kept under 256 KiB (the supervisor and the
        // daemon both look: the supervisor outlives a daemon that ends)
        logq::start();
        if std::env::var_os("NETPLAYD_CHILD").is_some() {
            serve::run();
        } else {
            supervise();
        }
        return;
    }
    let c = yt::Client::new();
    let r = match a[1].as_str() {
        "yt-home" => c.home().map(|p| print_page(&p)),
        "yt-search" if a.len() > 2 => c.search(&a[2]).map(|p| print_page(&p)),
        "yt-browse" if a.len() > 2 => c.browse(&a[2]).map(|p| print_page(&p)),
        "yt-more" if a.len() > 2 => c.more(&a[2]).map(|p| print_page(&p)),   // r41: a shelf's Show all
        "jsc-store" if a.len() > 3 => std::fs::read_to_string(&a[3]).map_err(|e| e.to_string()).and_then(|t| {
            // a prepared player, or a solver result holding one (`preprocessed_player`)
            let code = serde_json::from_str::<serde_json::Value>(&t).ok()
                .and_then(|v| v["preprocessed_player"].as_str().map(str::to_string)).unwrap_or(t);
            jsc::store_prepared(&a[2], &code).map(|_| println!("stored; sts {:?}", jsc::sts(&a[2])))
        }),
        "jsc-solve" if a.len() > 3 => jsc::solve(&a[2], &[a[3].clone()], &a[4..].to_vec()).map(|(n, s)| {
            println!("n {:?}", n);
            println!("sig {:?}", s);
        }),
        "yt-ids" => {
            // which signed-in sources carry the session's ids (field presence only, no values)
            let r = c.account().map(|a| println!("account menu: account {}", if a.is_some() { "named" } else { "none" }));
            if let Err(e) = r { println!("account menu: {e}"); }
            for (url, ua) in [("https://www.youtube.com/tv", "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version"),
                              ("https://music.youtube.com/", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36")] {
                match c.page_ids(url, ua) {
                    Ok((ids, li, n)) => println!("{url}: {n} bytes, logged in {li}, DATASYNC_ID {}, VISITOR_DATA {}, user session {}",
                        !ids.datasync.is_empty(), !ids.visitor.is_empty(), ids.sessions().1.is_some()),
                    Err(e) => println!("{url}: {e}"),
                }
            }
            Ok(())
        }
        // r45: one renewal of the saved sign-in, as renew.rs does it (cookie names only, no values)
        "yt-renew" => c.renew_session().map(|(next, names)| println!("renewed: {} cookies changed ({}); next in {next} s", names.len(), names.join(", "))),
        "yt-player" => c.player_id().map(|id| println!("player {id}; prepared {}", jsc::has_prepared(&id))),
        // r50: songs of Sony's library database (a copy of /db/MTPDB.dat, mtpdb.rs): ID, then the
        // file and the title, or why not
        "library-song" if a.len() > 3 => {
            for id in &a[3..] {
                match mtpdb::song(std::path::Path::new(&a[2]), id.parse().unwrap_or(0), mtpdb::STORAGES) {
                    Ok(s) => println!("{id}\t{}\t{}", s.path.display(), s.title),
                    Err(e) => println!("{id}\t-\t{e}"),
                }
            }
            Ok(())
        }
        // r50: Look up lyrics as Sony's player asks it (sonylrc.rs), signed out: what it matched and
        // how many timed lines it has (the words are not printed)
        "yt-songs" if a.len() > 2 => c.search_songs(&a[2]).map(|rows| {
            for i in rows.iter().take(8) {
                println!("{} | {} | {} d={}", trunc(&i.t, 40), trunc(&i.s, 60), i.v, i.d);
            }
        }),
        "yt-lyrics" if a.len() > 2 => {
            let lines = ["cli", a[2].as_str(), a.get(3).map(String::as_str).unwrap_or(""), "",
                         &a.get(4).and_then(|s| s.parse::<f64>().ok()).map(|s| ((s * 1000.0) as u64).to_string()).unwrap_or_default()];
            let ask = sonylrc::Ask::from_lines(&lines).expect("a title");
            let shown = |it: &yt::Item| format!("{} | {} | {}", trunc(&it.t, 50), trunc(&it.s, 60), it.v);
            match sonylrc::look_up(&ask, |q| c.search_songs(q), |v| c.song_lyrics(v)) {
                sonylrc::Found::Timed(it, l) => {
                    let at = |ms: u32| format!("{}:{:02}", ms / 60000, ms / 1000 % 60);
                    println!("timed: {} lines, {} to {}; {}", l.lines.len(), at(l.lines[0].0), at(l.lines[l.lines.len() - 1].0), shown(&it));
                    println!("lrc: {} bytes", sonylrc::lrc(&ask, &l).len());
                    Ok(())
                }
                sonylrc::Found::Untimed(it) => Ok(println!("untimed: {}", shown(&it))),
                sonylrc::Found::None(it) => Ok(println!("no lyrics: {}", shown(&it))),
                sonylrc::Found::NoMatch => Ok(println!("no match")),
                sonylrc::Found::Error(e) => Err(e),
            }
        }
        "yt-next" if a.len() > 2 => c.up_next(&a[2]).map(|q| {
            for i in q.iter().take(8) {
                println!("[{}] {} | {} | {} d={}", i.k, trunc(&i.t, 40), trunc(&i.s, 40), i.v, i.d);
            }
            println!("{} in the queue", q.len());
        }),
        "yt-decode" if a.len() > 3 => (if c.signed_in() { c.stream_tv(&a[2]) } else { c.stream(&a[2]) }).and_then(|s| {
            println!("{} — {} ({}s) {} {} bytes", s.title, s.author, s.seconds, s.mime, s.length);
            let src = http::HttpSource::open(http::stream_agent(), &s.url, vec![("User-Agent".into(), s.ua.clone())], Some(s.length), None)?;
            let secs = a.get(4).and_then(|x| x.parse().ok()).unwrap_or(10.0);
            decode_to_wav(src, &s.url, &a[3], secs)
        }),
        "url-decode" if a.len() > 3 => http::HttpSource::open(http::stream_agent(), &a[2], vec![], None, None).and_then(|src| {
            let secs = a.get(4).and_then(|x| x.parse().ok()).unwrap_or(10.0);
            decode_to_wav(src, &a[2], &a[3], secs)
        }),
        _ => usage(),
    };
    if let Err(e) = r {
        eprintln!("error: {e}");
        std::process::exit(1);
    }
}
