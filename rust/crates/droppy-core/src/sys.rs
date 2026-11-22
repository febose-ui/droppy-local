//! Process liveness, ported from AgentMonitor.swift's `isAlive`/`procStarted`
//! (the pass-14 recycled-pid guard) and SQLiteJSON.stamp's mtime read.

use std::path::Path;
use std::time::SystemTime;

/// The same convention the Claude reader uses: a pid counts while
/// `kill(pid, 0)` succeeds or reports EPERM (alive, owned by someone else).
pub fn is_alive(pid: i32) -> bool {
    if pid <= 0 {
        return false;
    }
    unsafe {
        if libc::kill(pid, 0) == 0 {
            return true;
        }
        let err = *libc::__error();
        err == libc::EPERM
    }
}

/// Process start time as epoch seconds, via proc_pidinfo — used to tell a
/// recycled pid (started after its lock was written) from the real owner.
/// `None` means the start time couldn't be read: liveness alone still decides.
pub fn proc_started(pid: i32) -> Option<f64> {
    let mut info: libc::proc_bsdinfo = unsafe { std::mem::zeroed() };
    let want = std::mem::size_of::<libc::proc_bsdinfo>() as i32;
    let got = unsafe {
        libc::proc_pidinfo(
            pid,
            libc::PROC_PIDTBSDINFO,
            0,
            &mut info as *mut _ as *mut _,
            want,
        )
    };
    if got != want {
        return None;
    }
    Some(info.pbi_start_tvsec as f64 + info.pbi_start_tvusec as f64 / 1_000_000.0)
}

/// File modification time as epoch seconds.
pub fn modified(path: &Path) -> Option<f64> {
    let t = std::fs::metadata(path).ok()?.modified().ok()?;
    Some(t.duration_since(SystemTime::UNIX_EPOCH).ok()?.as_secs_f64())
}

/// The newest of a database's own modification time and its WAL's, so a cache
/// notices committed writes that haven't been checkpointed yet.
pub fn stamp(database: &Path) -> Option<f64> {
    let main = modified(database)?;
    let wal = modified(
        &database.with_file_name(format!("{}-wal", database.file_name()?.to_string_lossy())),
    );
    Some(main.max(wal.unwrap_or(main)))
}
