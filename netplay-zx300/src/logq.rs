//! netplayd's log, kept small

use std::path::Path;
use std::sync::OnceLock;
use std::time::Duration;

/// the most the log may grow to
pub const CAP: u64 = 256 * 1024;
const CHECK_EVERY: Duration = Duration::from_secs(60);

/// debug mode marker file in `contents`
pub fn debug_in(contents: &Path) -> bool {
    ["Patchman-debug", "Nextman-debug"].iter().any(|f| contents.join(f).exists())
}

/// debug mode as found at start-up
pub fn debug() -> bool {
    static DEBUG: OnceLock<bool> = OnceLock::new();
    *DEBUG.get_or_init(|| debug_in(Path::new(&std::env::var("NETPLAY_CONTENTS").unwrap_or_else(|_| "/contents".into()))))
}

/// log a routine line (an incoming command) only in debug mode
pub fn routine(m: &str) -> bool {
    m.starts_with("command ") && !m.contains(" refused")
}

/// left out of the log (not debug mode, a routine line)
pub fn quiet(m: &str) -> bool {
    !debug() && routine(m)
}

/// empty the file behind `fd` if it is over `max` bytes
pub fn cap(fd: i32, max: u64) -> bool {
    let mut st: libc::stat = unsafe { std::mem::zeroed() };
    if unsafe { libc::fstat(fd, &mut st) } != 0 || (st.st_mode & libc::S_IFMT) != libc::S_IFREG || (st.st_size as u64) <= max {
        return false;
    }
    if unsafe { libc::ftruncate(fd, 0) } != 0 {
        return false;
    }
    // Without O_APPEND, so writes go from the start again
    unsafe { libc::lseek(fd, 0, libc::SEEK_SET) };
    true
}

/// decide debug mode and keep stderr under CAP from now on
pub fn start() {
    let d = debug();
    if cap(2, CAP) {
        eprintln!("[netplayd] log emptied ({} KiB at most)", CAP / 1024);
    }
    if d {
        eprintln!("[netplayd] debug mode: everything is logged");
    }
    let _ = std::thread::Builder::new().name("log-cap".into()).spawn(|| loop {
        std::thread::sleep(CHECK_EVERY);
        if cap(2, CAP) {
            eprintln!("[netplayd] log emptied ({} KiB at most)", CAP / 1024);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use std::os::unix::io::AsRawFd;

    #[test]
    fn the_routine_lines() {
        assert!(routine("command spectrum"));
        assert!(routine("command page"));
        assert!(routine("command display"));
        assert!(routine("command meter"));
        assert!(!routine("command toggle refused: Sony's USB DAC mode has the output"));
        assert!(!routine("start"));
        assert!(!routine("page search: timed out"));
        assert!(!routine("Sony's USB DAC mode is on"));
    }

    #[test]
    fn debug_mode_by_a_marker_file() {
        let dir = std::env::temp_dir().join(format!("netplay-logq-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        assert!(!debug_in(&dir));
        std::fs::write(dir.join("Nextman-debug"), "").unwrap();
        assert!(debug_in(&dir));
        std::fs::remove_file(dir.join("Nextman-debug")).unwrap();
        std::fs::write(dir.join("Patchman-debug"), "").unwrap();
        assert!(debug_in(&dir));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_cap() {
        let path = std::env::temp_dir().join(format!("netplay-logq-{}.log", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let mut f = std::fs::OpenOptions::new().create(true).append(true).open(&path).unwrap();
        f.write_all(&vec![b'x'; 200 * 1024]).unwrap();
        assert!(!cap(f.as_raw_fd(), CAP), "under the cap: kept");
        assert_eq!(std::fs::metadata(&path).unwrap().len(), 200 * 1024);
        f.write_all(&vec![b'y'; 100 * 1024]).unwrap();
        assert!(cap(f.as_raw_fd(), CAP), "over it: emptied");
        assert_eq!(std::fs::metadata(&path).unwrap().len(), 0);
        // Another writer of the same file goes on at the start
        let mut g = f.try_clone().unwrap();
        g.write_all(b"pmlevel: start: 0 (ours)\n").unwrap();
        f.write_all(b"[netplayd] output: Sony's sound service, 44100 Hz\n").unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        assert_eq!(text, "pmlevel: start: 0 (ours)\n[netplayd] output: Sony's sound service, 44100 Hz\n");
        // Not a regular file, so left alone
        let mut fds = [0i32; 2];
        assert_eq!(unsafe { libc::pipe(fds.as_mut_ptr()) }, 0);
        assert!(!cap(fds[1], 0));
        unsafe { libc::close(fds[0]); libc::close(fds[1]); }
        let _ = std::fs::remove_file(&path);
    }

    /// in a child: empty an over-full log, leave out routine lines
    #[test]
    fn quiet_and_capped_in_a_child() {
        if std::env::var_os("NETPLAY_LOGQ_CHILD").is_some() {
            start();
            crate::serve::log_for_test("command spectrum");
            crate::serve::log_for_test("start");
            return;
        }
        let dir = std::env::temp_dir().join(format!("netplay-logq-child-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let log = dir.join("netplayd.log");
        std::fs::write(&log, vec![b'z'; 300 * 1024]).unwrap();
        let run = |contents: &Path| {
            let f = std::fs::OpenOptions::new().append(true).open(&log).unwrap();
            let st = std::process::Command::new(std::env::current_exe().unwrap())
                .args(["--exact", "logq::tests::quiet_and_capped_in_a_child", "--nocapture", "--test-threads=1"])
                .env("NETPLAY_LOGQ_CHILD", "1")
                .env("NETPLAY_CONTENTS", contents)
                .stdout(std::process::Stdio::null())
                .stderr(f)
                .status()
                .unwrap();
            assert!(st.success());
            std::fs::read_to_string(&log).unwrap()
        };
        let text = run(&dir);
        assert!(text.len() < 1024, "emptied first: {} bytes", text.len());
        assert!(text.contains("] start\n"), "{text}");
        assert!(!text.contains("command spectrum"), "{text}");
        // In debug mode, the routine lines too
        std::fs::write(dir.join("Patchman-debug"), "").unwrap();
        let text = run(&dir);
        assert!(text.contains("debug mode") && text.contains("] command spectrum\n"), "{text}");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
