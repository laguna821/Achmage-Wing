//! Optional AMD experience collector. Stop one signed, idle, task-owned
//! instance via Task Scheduler. Never change task settings, drivers or consent.
use super::*;
use std::os::windows::process::CommandExt;
const KEY_FLOOR: u32 = 32768;
const DAY: u64 = 86400 * 10_000_000;
type Id = (u32, u64);
#[derive(Default)]
pub(super) struct Collector {
    evidence: Option<(Id, u64, u64)>,
    last: Option<(Id, u64, [u64; 2], u32, u64, u64)>,
    attempted: Option<(Id, &'static str)>,
}
fn candidate(p: &Proc, keys: u32, session: u32, clock: u64) -> bool {
    session > 0
        && p.session == session
        && p.name == "auepmaster.exe"
        && p.born > 0
        && clock.saturating_sub(p.born) >= DAY
        && keys >= KEY_FLOOR
        && keys <= p.handles
        && u64::from(keys) * 10 >= u64::from(p.handles) * 9
}
fn file_clock() -> u64 {
    let mut t = FILETIME::default();
    unsafe { GetSystemTimeAsFileTime(&mut t) };
    filetime(t)
}
fn request_stop(p: &Proc) -> &'static str {
    let mut path = [0u16; 1024];
    let n = unsafe { GetSystemDirectoryW(path.as_mut_ptr(), path.len() as u32) } as usize;
    if n == 0 || n >= path.len() {
        return "blocked";
    }
    let exe = PathBuf::from(String::from_utf16_lossy(&path[..n]))
        .join(r"WindowsPowerShell\v1.0\powershell.exe");
    let proc = std::process::Command::new(exe)
        .args([
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-Command",
            include_str!("stop-collector.ps1"),
        ])
        .creation_flags(CREATE_NO_WINDOW)
        .env("WING_COLLECTOR_PID", p.pid.to_string())
        .env("WING_COLLECTOR_BORN", p.born.to_string())
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn();
    let Ok(mut child) = proc else {
        return "blocked";
    };
    let due = Instant::now() + Duration::from_secs(15);
    loop {
        match child.try_wait() {
            Ok(Some(code)) => {
                return match code.code() {
                    Some(0)
                        if processes().is_ok_and(|ps| {
                            !ps.iter().any(|q| q.pid == p.pid && q.born == p.born)
                        }) =>
                    {
                        "reclaimed"
                    }
                    Some(5) => "permission",
                    _ => "blocked",
                }
            }
            Ok(None) if Instant::now() < due => thread::sleep(Duration::from_millis(100)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return "blocked";
            }
        }
    }
}
impl Collector {
    pub(super) fn action(&self, p: &Proc) -> Option<&'static str> {
        let id = (p.pid, p.born);
        if let Some((_, a)) = self.attempted.filter(|(k, _)| *k == id) {
            return Some(a);
        }
        self.evidence
            .filter(|(k, _, _)| *k == id)
            .map(|_| "idle-check")
    }
    fn observe(&mut self, p: &Proc, scan: u64, at: u64) -> bool {
        let id = (p.pid, p.born);
        let first = match self.evidence {
            Some((k, start, last)) if k == id && scan >= last && scan - last <= 150 => start,
            _ => scan,
        };
        self.evidence = Some((id, first, scan));
        let quiet = match self.last {
            Some((k, cpu, io, n, begin, last))
                if k == id
                    && cpu == p.cpu
                    && io == p.io_bytes
                    && n == p.handles
                    && at >= last
                    && at - last <= 30 =>
            {
                begin
            }
            _ => at,
        };
        self.last = Some((id, p.cpu, p.io_bytes, p.handles, quiet, at));
        scan.saturating_sub(first) >= 120
            && at.saturating_sub(quiet) >= 60
            && at.saturating_sub(scan) <= 24
    }
    pub(super) fn tick(
        &mut self,
        ps: &[Proc],
        classes: &HashMap<Id, HashMap<String, u32>>,
        scan: u64,
        at: u64,
        enabled: impl Fn() -> bool,
    ) -> Option<Value> {
        let sid = ps.iter().find(|q| q.pid == std::process::id())?.session;
        let mut candidates = ps
            .iter()
            .filter(|p| p.session == sid && p.name == "auepmaster.exe");
        let p = candidates.next();
        if p.is_none() || candidates.next().is_some() || setup_active(ps) || !enabled() {
            self.last = None;
            self.evidence = None;
            return None;
        }
        let p = p?;
        let id = (p.pid, p.born);
        if self.attempted.is_some_and(|(k, _)| k == id) {
            return None;
        }
        let keys = classes
            .get(&id)
            .and_then(|m| m.get("Key"))
            .copied()
            .unwrap_or(0);
        if !candidate(p, keys, sid, file_clock()) || ps.iter().any(|c| c.parent == p.pid) {
            self.last = None;
            self.evidence = None;
            return None;
        }
        if !self.observe(p, scan, at) || !enabled() {
            return None;
        }
        let live = processes().ok()?;
        if setup_active(&live)
            || live.iter().any(|q| q.parent == p.pid)
            || !live.iter().any(|q| {
                q.pid == p.pid
                    && q.born == p.born
                    && q.handles == p.handles
                    && q.cpu == p.cpu
                    && q.io_bytes == p.io_bytes
            })
        {
            return None;
        }
        let action = request_stop(p);
        self.attempted = Some((id, action));
        Some(
            json!({"name":p.name,"pid":p.pid,"start":p.born,"time":now(),"handles":p.handles,
            "dominant":{"type":"Key","count":keys},"action":action,"reason":"collector"}),
        )
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn task_scope_and_idle_windows() {
        let mut a = Collector::default();
        let mut p = Proc {
            pid: 77,
            born: 9,
            session: 1,
            name: "auepmaster.exe".into(),
            handles: 35000,
            ..Default::default()
        };
        assert!(candidate(&p, 34000, 1, DAY + 9));
        assert!(!candidate(&p, 34000, 1, DAY));
        assert!(!candidate(&p, 34000, 2, DAY + 9));
        assert!(!candidate(&p, 32000, 1, DAY + 9));
        for t in (0..120).step_by(12) {
            assert!(!a.observe(&p, 0, t));
        }
        p.cpu += 1;
        assert!(!a.observe(&p, 120, 120));
        for t in (132..240).step_by(12) {
            assert!(!a.observe(&p, 120, t));
        }
        assert!(a.observe(&p, 240, 240));
        p.born += 1;
        assert!(!a.observe(&p, 240, 252));
        p.name = "auepdu.exe".into();
        assert!(!candidate(&p, 34000, 1, DAY + 10));
    }
}
