//! YouTube "n" and "sig" challenge solver in QuickJS-ng

use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::Read;
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

fn env_or(key: &str, default: &str) -> String {
    std::env::var(key).unwrap_or_else(|_| default.to_string())
}

pub fn qjs_path() -> PathBuf {
    env_or("NETPLAY_QJS", "/system/vendor/patchman/qjs").into()
}
pub fn solver_dir() -> PathBuf {
    env_or("NETPLAY_SOLVER", "/system/vendor/patchman/yt-solver").into()
}
pub fn prepared_dir() -> PathBuf {
    env_or("NETPLAY_PREPARED", "/data/sony-peq/runtime/yt-player").into()
}

pub fn prepared_path(player_id: &str) -> PathBuf {
    prepared_dir().join(format!("{}.js", player_id.chars().filter(|c| c.is_ascii_hexdigit()).collect::<String>()))
}

/// most recently prepared player version, if any
pub fn latest_prepared() -> Option<String> {
    std::fs::read_dir(prepared_dir()).ok()?.flatten()
        .filter(|e| e.path().extension().map_or(false, |x| x == "js"))
        .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path().file_stem()?.to_string_lossy().into_owned())))
        .max().map(|(_, id)| id)
}

pub fn has_prepared(player_id: &str) -> bool {
    prepared_path(player_id).exists()
}

/// solver scripts joined as yt-dlp does
pub fn solver_script() -> Result<String, String> {
    let d = solver_dir();
    let lib = std::fs::read_to_string(d.join("yt.solver.lib.min.js")).map_err(|e| format!("solver: {e}"))?;
    let core = std::fs::read_to_string(d.join("yt.solver.core.min.js")).map_err(|e| format!("solver: {e}"))?;
    Ok(format!("{lib}\nObject.assign(globalThis, lib);\n{core}\n"))
}

/// signature timestamp YouTube wants with the player request
pub fn sts(player_id: &str) -> Option<u64> {
    static CACHE: std::sync::Mutex<Option<(String, u64)>> = std::sync::Mutex::new(None);
    if let Some((id, v)) = CACHE.lock().unwrap().as_ref() {
        if id == player_id && has_prepared(player_id) {
            return Some(*v);
        }
    }
    let v = sts_read(player_id)?;
    *CACHE.lock().unwrap() = Some((player_id.to_string(), v));
    Some(v)
}

fn sts_read(player_id: &str) -> Option<u64> {
    let t = std::fs::read_to_string(prepared_path(player_id)).ok()?;
    for key in ["signatureTimestamp", "sts"] {
        let mut from = 0;
        while let Some(i) = t[from..].find(key) {
            let rest = &t[from + i + key.len()..];
            let rest = rest.trim_start();
            if let Some(r) = rest.strip_prefix(':') {
                let digits: String = r.trim_start().chars().take_while(|c| c.is_ascii_digit()).collect();
                if digits.len() == 5 {
                    return digits.parse().ok();
                }
            }
            from += i + key.len();
        }
    }
    None
}

/// keep a prepared player sent by the pairing page
pub fn store_prepared(player_id: &str, code: &str) -> Result<(), String> {
    if code.len() < 100_000 || !(code.contains("signatureTimestamp") || code.contains("sts:")) {
        return Err("That does not look like YouTube's player.".into());
    }
    let dir = prepared_dir();
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let path = prepared_path(player_id);
    for e in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
        if e.path() != path {
            let _ = std::fs::remove_file(e.path());
        }
    }
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, code).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &path).map_err(|e| e.to_string())?;
    if sts_read(player_id).is_none() {
        let _ = std::fs::remove_file(&path);
        return Err("That player has no signature timestamp.".into());
    }
    Ok(())
}

/// what the Walkman can spare in KiB
pub fn spare_kib() -> Option<u64> {
    let m = std::fs::read_to_string("/proc/meminfo").ok()?;
    let get = |k: &str| m.lines().find(|l| l.starts_with(k)).and_then(|l| l.split_whitespace().nth(1)).and_then(|v| v.parse::<u64>().ok()).unwrap_or(0);
    Some((get("MemFree:") + get("Cached:") + get("Buffers:")).saturating_sub(get("Shmem:")) + get("SwapFree:") * 2 / 3)
}

/// said when QuickJS can't run or is stopped for memory
pub const SHORT_OF_MEMORY: &str = "The Walkman is short of memory right now; try this song again in a moment.";

/// compile peak ~42 MB, not started below this much spare
const COMPILE_SPARE_KIB: u64 = 56 * 1024;
/// what a solve needs above the killer's line
const SOLVE_PEAK_KIB: u64 = 12 * 1024;
const KERNEL_RESERVE_KIB: u64 = 4 * 1024;
const SONG_CHANGE_KIB: u64 = 10 * 1024;
/// extra spare a prefetch's solve needs (a prefetch can wait)
pub const PREFETCH_EXTRA_KIB: u64 = 16 * 1024;
/// QuickJS's own heap limits
const COMPILE_LIMIT_KIB: &str = "64000";
const SOLVE_LIMIT_KIB: &str = "24000";
/// low-memory killer levels they run at
const SOLVE_OOM_SCORE_ADJ: &str = "8";
const COMPILE_OOM_SCORE_ADJ: &str = "1000";

pub fn compiled_path(player_id: &str) -> PathBuf {
    prepared_path(player_id).with_extension("qbc")
}

fn js_str(p: &std::path::Path) -> String {
    json!(p.to_string_lossy()).to_string()
}

fn check_spare(need_kib: u64, what: &str) -> Result<(), String> {
    if cfg!(target_os = "linux") {
        if let Some(k) = spare_kib() {
            if k < need_kib {
                eprintln!("[netplayd] {what} not started: {} MB spare, {} MB needed", k / 1024, need_kib / 1024);
                return Err(SHORT_OF_MEMORY.into());
            }
        }
    }
    Ok(())
}

/// cached memory (KiB) under which the killer takes `oom_score_adj`
pub fn lmk_line_kib(oom_score_adj: i32) -> u64 {
    let read = |name: &str| std::fs::read_to_string(format!("/sys/module/lowmemorykiller/parameters/{name}")).unwrap_or_default();
    lmk_line_from(&read("minfree"), &read("adj"), oom_score_adj).unwrap_or(8192 * 4)
}

/// minfree (pages) and adj, None if they don't pair up
pub(crate) fn lmk_line_from(minfree: &str, adj: &str, oom_score_adj: i32) -> Option<u64> {
    let nums = |s: &str| s.trim().split(',').map(|x| x.trim().parse::<i64>().ok()).collect::<Option<Vec<i64>>>();
    let (pages, levels) = (nums(minfree)?, nums(adj)?);
    if pages.is_empty() || pages.len() != levels.len() {
        return None;
    }
    Some(pages.iter().zip(levels.iter()).filter(|(_, a)| **a <= oom_score_adj as i64).map(|(p, _)| (*p).max(0) as u64 * 4).max().unwrap_or(0))
}

/// spare memory (KiB) a solve needs to start
pub fn solve_need_kib() -> u64 {
    static NEED: std::sync::OnceLock<u64> = std::sync::OnceLock::new();
    *NEED.get_or_init(|| solve_need_from(lmk_line_kib(SOLVE_OOM_SCORE_ADJ.parse().unwrap_or(8))))
}

pub(crate) fn solve_need_from(lmk_line_kib: u64) -> u64 {
    lmk_line_kib + SOLVE_PEAK_KIB + KERNEL_RESERVE_KIB + SONG_CHANGE_KIB
}

/// whether a song's solve could start now (always on a computer)
pub fn solve_memory_ok() -> bool {
    !cfg!(target_os = "linux") || spare_kib().map_or(true, |k| k >= solve_need_kib())
}

/// whether a prefetch may solve now
pub fn prefetch_memory_ok() -> bool {
    !cfg!(target_os = "linux") || spare_kib().map_or(true, |k| k >= solve_need_kib() + PREFETCH_EXTRA_KIB)
}

/// one QuickJS at a time (they share the script file and the memory)
static QJS_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

/// run `script` in QuickJS under `limit_kib` and `timeout`
fn run_qjs(script: &str, limit_kib: &str, oom_score_adj: &'static str, timeout: Duration, what: &str) -> Result<String, String> {
    let _one = QJS_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = std::env::temp_dir().join(format!("netplay-jsc-{}.js", std::process::id()));
    std::fs::write(&path, script).map_err(|e| format!("{what}: {e}"))?;
    let mut cmd = Command::new(qjs_path());
    cmd.args(["--std", "--memory-limit", limit_kib, "--script"]).arg(&path).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped());
    unsafe {
        cmd.pre_exec(move || {
            let lim = libc::rlimit { rlim_cur: 192 * 1024 * 1024, rlim_max: 192 * 1024 * 1024 };
            libc::setrlimit(libc::RLIMIT_AS, &lim);
            // Never run at adj 1 (it hung the Walkman); stay above Sony's 0
            let _ = std::fs::write("/proc/self/oom_score_adj", oom_score_adj);
            Ok(())
        });
    }
    let t0 = Instant::now();
    let spare_before = spare_kib().unwrap_or(0) / 1024;
    let mut child = cmd.spawn().map_err(|e| format!("{what}: {e}"))?;
    let mut so = child.stdout.take().unwrap();
    let mut se = child.stderr.take().unwrap();
    let out_t = std::thread::spawn(move || { let mut s = String::new(); let _ = so.read_to_string(&mut s); s });
    let err_t = std::thread::spawn(move || { let mut s = String::new(); let _ = se.take(64 * 1024).read_to_string(&mut s); s });
    let status = loop {
        if let Ok(Some(st)) = child.try_wait() {
            break st;
        }
        if t0.elapsed() > timeout {
            let _ = child.kill();
            let _ = child.wait();
            let _ = std::fs::remove_file(&path);
            return Err(format!("{what}: took too long"));
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    let out = out_t.join().unwrap_or_default();
    let err = err_t.join().unwrap_or_default();
    let _ = std::fs::remove_file(&path);
    eprintln!("[netplayd] {what}: {:.2}s ({spare_before} MB spare before)", t0.elapsed().as_secs_f64());
    use std::os::unix::process::ExitStatusExt;
    if status.signal() == Some(libc::SIGKILL) || err.contains("out of memory") {
        eprintln!("[netplayd] {what} stopped for memory");
        return Err(SHORT_OF_MEMORY.into());
    }
    if !status.success() {
        return Err(format!("{what} failed: {}", err.trim().lines().next().unwrap_or("").chars().take(160).collect::<String>()));
    }
    Ok(out)
}

/// one compile at a time
static COMPILE_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

/// spare memory the background compile waits for
pub const BACKGROUND_COMPILE_SPARE_KIB: u64 = 64 * 1024;

/// compile the prepared player to stripped QuickJS bytecode
pub fn compile(player_id: &str) -> Result<(), String> {
    compile_over(player_id, false)
}

/// `again`: the bytecode there is replaced once the new one is done
fn compile_over(player_id: &str, again: bool) -> Result<(), String> {
    let _one = COMPILE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let src = prepared_path(player_id);
    if !src.exists() {
        return Err("player not prepared".into());
    }
    if !again && compiled_path(player_id).exists() {
        return Ok(());
    }
    check_spare(COMPILE_SPARE_KIB, "compile")?;
    let out = compiled_path(player_id);
    let tmp = out.with_extension("qbc.tmp");
    let script = format!(
        "var fn = std.evalScript(\"var _result = {{n: null, sig: null}};\\n(function (_result) {{\\n\" + std.loadFile({src}) + \"\\n}})(_result);\\n\", {{compile_only: true}});\n\
         var ab = bjson.write(fn, bjson.WRITE_OBJ_BYTECODE | bjson.WRITE_OBJ_STRIP_SOURCE | bjson.WRITE_OBJ_STRIP_DEBUG);\n\
         var f = std.open({tmp}, \"wb\"); f.write(ab, 0, ab.byteLength); f.close();\n\
         console.log(ab.byteLength);\n",
        src = js_str(&src), tmp = js_str(&tmp));
    let r = run_qjs(&script, COMPILE_LIMIT_KIB, COMPILE_OOM_SCORE_ADJ, Duration::from_secs(60), "compile");
    let size: u64 = r.as_deref().unwrap_or("").trim().parse().unwrap_or(0);
    if r.is_err() || size < 100_000 || std::fs::metadata(&tmp).map(|m| m.len()).unwrap_or(0) != size {
        let _ = std::fs::remove_file(&tmp);
        return Err(r.err().unwrap_or_else(|| "compile: no bytecode".into()));
    }
    // Onto the flash first, or a power cut leaves an empty file
    std::fs::OpenOptions::new().append(true).open(&tmp).and_then(|f| f.sync_all()).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &out).map_err(|e| e.to_string())?;
    Ok(())
}

/// players compiled again this run (once each)
static MENDED: std::sync::Mutex<Vec<String>> = std::sync::Mutex::new(Vec::new());

/// QuickJS ran and could not use the bytecode (not memory, time or one challenge)
fn may_be_damaged(e: &str) -> bool {
    e.starts_with("solver failed: ") || e == "solver: no answer"
}

/// solve, and if the bytecode seems damaged, compile it again once
pub fn solve(player_id: &str, n: &[String], sig: &[String]) -> Result<(HashMap<String, String>, HashMap<String, String>), String> {
    let r = solve_once(player_id, n, sig);
    match &r {
        Err(e) if may_be_damaged(e) => {
            let mut done = MENDED.lock().unwrap_or_else(|e| e.into_inner());
            if done.iter().any(|p| p == player_id) {
                return r;
            }
            done.push(player_id.to_string());
            drop(done);
            eprintln!("[netplayd] {e}; compiling the player again");
            if compile_over(player_id, true).is_err() {
                return r;
            }
            solve_once(player_id, n, sig)
        }
        _ => r,
    }
}

fn solve_once(player_id: &str, n: &[String], sig: &[String]) -> Result<(HashMap<String, String>, HashMap<String, String>), String> {
    if n.is_empty() && sig.is_empty() {
        return Ok((HashMap::new(), HashMap::new()));
    }
    if !has_prepared(player_id) {
        return Err("player not prepared".into());
    }
    let bc = compiled_path(player_id);
    if !bc.exists() {
        compile(player_id)?;
    }
    check_spare(solve_need_kib(), "solver")?;
    let script = format!(
        "var f = std.open({bc}, \"rb\"); f.seek(0, std.SEEK_END); var len = f.tell(); f.seek(0, std.SEEK_SET);\n\
         var ab = new ArrayBuffer(len); f.read(ab, 0, len); f.close();\n\
         var fn = bjson.read(ab, 0, len, bjson.READ_OBJ_BYTECODE); ab = null;\n\
         std.evalScript(fn, {{eval_function: true}}); fn = null;\n\
         var out = {{n: {{}}, sig: {{}}, error: null}};\n\
         [[\"n\", {n}], [\"sig\", {sig}]].forEach(function (r) {{\n\
           r[1].forEach(function (c) {{\n\
             try {{ if (typeof _result[r[0]] !== \"function\") throw \"no \" + r[0] + \" function\"; out[r[0]][c] = String(_result[r[0]](c)); }}\n\
             catch (e) {{ out.error = String(e).slice(0, 160); }}\n\
           }});\n\
         }});\n\
         console.log(JSON.stringify(out));\n",
        bc = js_str(&bc), n = json!(n), sig = json!(sig));
    let out = run_qjs(&script, SOLVE_LIMIT_KIB, SOLVE_OOM_SCORE_ADJ, Duration::from_secs(20), "solver")?;
    let v: Value = serde_json::from_str(out.trim()).map_err(|_| "solver: no answer".to_string())?;
    if let Some(e) = v["error"].as_str() {
        return Err(format!("solver: {e}"));
    }
    let take = |k: &str| -> HashMap<String, String> {
        v[k].as_object().map(|o| o.iter().map(|(a, b)| (a.clone(), b.as_str().unwrap_or("").to_string())).collect()).unwrap_or_default()
    };
    Ok((take("n"), take("sig")))
}

/// solve admission from the kernel's levels
#[cfg(test)]
mod admission_tests {
    use super::*;

    const MINFREE: &str = "1024,3072,4096,6144,7168,8192,9216,10240,12288\n";
    const ADJ: &str = "0,1,2,4,6,8,9,12,15\n";

    #[test]
    fn the_killers_line_for_a_level() {
        // Solve at 8 under 32 MB, compile at 1000 under 48 MB
        assert_eq!(lmk_line_from(MINFREE, ADJ, 8), Some(32 * 1024));
        assert_eq!(lmk_line_from(MINFREE, ADJ, 1000), Some(48 * 1024));
        assert_eq!(lmk_line_from(MINFREE, ADJ, 12), Some(40 * 1024));
        assert_eq!(lmk_line_from(MINFREE, ADJ, 0), Some(4 * 1024));
        assert_eq!(lmk_line_from(MINFREE, ADJ, -1), Some(0), "below every level: never");
        assert_eq!(lmk_line_from("1,2", ADJ, 8), None, "lists that do not pair up");
        assert_eq!(lmk_line_from("", "", 8), None);
        assert_eq!(lmk_line_from("x", "0", 8), None);
    }

    #[test]
    fn only_a_damaged_player_is_compiled_again() {
        assert!(may_be_damaged("solver failed: SyntaxError: invalid bytecode") && may_be_damaged("solver: no answer"));
        assert!(!may_be_damaged(SHORT_OF_MEMORY) && !may_be_damaged("solver: took too long") && !may_be_damaged("solver: Cannot allocate memory") && !may_be_damaged("solver: no n function"));
    }

    #[test]
    fn a_solve_needs_the_line_and_its_own_room() {
        let need = solve_need_from(lmk_line_from(MINFREE, ADJ, 8).unwrap());
        assert_eq!(need, 58 * 1024);
        // Walkman's numbers: 56 MB refused, 58 and up started
        for (spare_mb, starts) in [(56u64, false), (57, false), (58, true), (61, true), (64, true), (136, true), (24, false)] {
            assert_eq!(spare_mb * 1024 >= need, starts, "{spare_mb} MB");
        }
        // A prefetch waits for more
        assert!(need + PREFETCH_EXTRA_KIB > 70 * 1024);
        // On a computer every solve may start
        if !cfg!(target_os = "linux") {
            assert!(solve_memory_ok() && prefetch_memory_ok());
        }
    }
}
