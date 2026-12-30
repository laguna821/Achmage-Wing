//! A runaway helper is eligible only if Wing saw its Playwright parent
//! alive in the same build and login. Never infer ownership from orphan PIDs.
use super::*;
use std::{
    path::{Path, PathBuf},
    time::Duration,
};
use windows_sys::Win32::System::JobObjects::IsProcessInJob;
type Id = (u32, u64);
const FLOOR: u32 = 100_000;
const QUIET: Duration = Duration::from_secs(120);

fn helper(name: &str) -> bool {
    matches!(name, "webkitgpuprocess.exe" | "webkitnetworkprocess.exe")
}
fn build(root: &Path, image: &Path, name: &str) -> Option<PathBuf> {
    let dir = image.parent()?;
    let version = dir.file_name()?.to_str()?.strip_prefix("webkit-")?;
    if version.is_empty()
        || !version.bytes().all(|c| c.is_ascii_digit())
        || !dir.parent()?.to_str()?.eq_ignore_ascii_case(root.to_str()?)
        || !image.file_name()?.to_str()?.eq_ignore_ascii_case(name)
    {
        return None;
    }
    Some(dir.to_owned())
}
fn confirm(p: &Proc, h: HANDLE) -> Option<(PathBuf, u64)> {
    let root = PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("ms-playwright");
    let mut buf = [0u16; 1024];
    let mut n = buf.len() as u32;
    let mut in_job = 0;
    let (mut born, mut exit, mut k, mut u) = Default::default();
    unsafe {
        if WaitForSingleObject(h, 0) != WAIT_TIMEOUT
            || login(h)? != login(GetCurrentProcess())?
            || IsProcessInJob(h, null_mut(), &mut in_job) == 0
            || in_job != 0
            || GetProcessTimes(h, &mut born, &mut exit, &mut k, &mut u) == 0
            || stamp(born) != p.born
            || QueryFullProcessImageNameW(h, 0, buf.as_mut_ptr(), &mut n) == 0
        {
            return None;
        }
    }
    let path = PathBuf::from(String::from_utf16(&buf[..n as usize]).ok()?);
    Some((build(&root, &path, &p.name)?, stamp(k) + stamp(u)))
}
#[derive(PartialEq, Clone, Copy, Default)]
struct Activity {
    cpu: u64,
    io: [u64; 6],
    handles: u32,
    setup: [u64; 5],
}
#[derive(Default)]
struct Quiet(Option<(Instant, Instant, Activity)>);
impl Quiet {
    fn ready(&mut self, now: Instant, a: Activity) -> bool {
        if let Some((first, last, old)) = self.0 {
            if now.saturating_duration_since(last) <= Duration::from_secs(30) && old == a {
                self.0 = Some((first, now, a));
                return now.saturating_duration_since(first) >= QUIET;
            }
        }
        self.0 = Some((now, now, a));
        false
    }
}
struct Proof {
    parent: Id,
    dir: PathBuf,
    quiet: Quiet,
    attempted: bool,
}
impl Proof {
    fn witness(p: &Proc, pp: &Proc) -> Option<Self> {
        if pp.name != "playwright.exe"
            || pp.session != p.session
            || pp.born == 0
            || pp.born >= p.born
        {
            return None;
        }
        let parent = open(pp.pid, 0)?;
        let child = open(p.pid, 0)?;
        let (dir, _) = confirm(pp, parent.0)?;
        if confirm(p, child.0)?.0 != dir
            || unsafe { WaitForSingleObject(parent.0, 0) } != WAIT_TIMEOUT
        {
            return None;
        }
        Some(Self {
            parent: (pp.pid, pp.born),
            dir,
            quiet: Quiet::default(),
            attempted: false,
        })
    }
    fn eligible(&self, p: &Proc, ps: &[Proc]) -> bool {
        helper(&p.name)
            && p.handles >= FLOOR
            && p.parent == self.parent.0
            && !setup_active(ps)
            && ps
                .iter()
                .any(|q| q.pid == std::process::id() && q.session != 0 && q.session == p.session)
            && !ps.iter().any(|q| {
                q.pid == p.parent
                    || q.parent == p.pid
                    || (q.session == p.session && q.name == "playwright.exe")
            })
    }
    fn activity(&self, p: &Proc, ps: &[Proc], h: HANDLE) -> Option<Activity> {
        if !self.eligible(p, ps) || !no_ui(p.pid) {
            return None;
        }
        let (dir, cpu) = confirm(p, h)?;
        let mut io = IO_COUNTERS::default();
        let mut n = 0;
        if self.dir != dir
            || unsafe { GetProcessIoCounters(h, &mut io) } == 0
            || unsafe { GetProcessHandleCount(h, &mut n) } == 0
            || n != p.handles
        {
            return None;
        }
        Some(Activity {
            cpu,
            handles: n,
            setup: update_mark(ps),
            io: [
                io.ReadOperationCount,
                io.WriteOperationCount,
                io.OtherOperationCount,
                io.ReadTransferCount,
                io.WriteTransferCount,
                io.OtherTransferCount,
            ],
        })
    }
    fn finish(
        &self,
        p: &Proc,
        baseline: Activity,
        enabled: &impl Fn() -> bool,
    ) -> Option<&'static str> {
        let h = open(p.pid, PROCESS_TERMINATE)?;
        let current = processes().ok()?;
        let live = current
            .iter()
            .find(|q| q.pid == p.pid && q.born == p.born && q.name == p.name)?;
        if self.activity(live, &current, h.0)? != baseline || !enabled() {
            return None;
        }
        unsafe {
            if TerminateProcess(h.0, 0) == 0 {
                return None;
            }
            (WaitForSingleObject(h.0, 2000) == WAIT_OBJECT_0).then_some("reclaimed")
        }
    }
}
#[derive(Default)]
pub(crate) struct Orphans {
    known: HashMap<Id, Proof>,
    last: Option<Instant>,
}
impl Orphans {
    pub(crate) fn tracking(&self, p: &Proc) -> bool {
        self.known
            .get(&(p.pid, p.born))
            .is_some_and(|v| v.quiet.0.is_some() && !v.attempted)
    }
    pub(crate) fn tick(
        &mut self,
        ps: &[Proc],
        paused: bool,
        enabled: impl Fn() -> bool,
    ) -> Option<Value> {
        if paused {
            self.known.clear();
            return None;
        }
        let sid = ps
            .iter()
            .find(|q| q.pid == std::process::id() && q.session != 0)?
            .session;
        self.known
            .retain(|&(pid, born), _| ps.iter().any(|p| p.pid == pid && p.born == born));
        for p in ps
            .iter()
            .filter(|p| helper(&p.name) && p.session == sid && p.born > 0 && p.parent > 0)
        {
            let id = (p.pid, p.born);
            if let Some(pp) = ps.iter().find(|q| q.pid == p.parent) {
                if let Some(proof) = self.known.get_mut(&id) {
                    proof.quiet = Quiet::default();
                    if proof.parent.1 != pp.born {
                        self.known.remove(&id);
                    }
                } else if let Some(proof) = Proof::witness(p, pp) {
                    self.known.insert(id, proof);
                }
                continue;
            }
            let Some(proof) = self.known.get_mut(&id) else {
                continue;
            };
            if proof.attempted {
                continue;
            }
            let sample = if p.handles >= FLOOR && enabled() {
                open(p.pid, 0).and_then(|h| proof.activity(p, ps, h.0))
            } else {
                None
            };
            let Some(activity) = sample else {
                proof.quiet = Quiet::default();
                continue;
            };
            if !proof.quiet.ready(Instant::now(), activity)
                || self.last.is_some_and(|t| t.elapsed() < QUIET)
            {
                continue;
            }
            proof.attempted = true;
            self.last = Some(Instant::now());
            let action = proof.finish(p, activity, &enabled).unwrap_or("blocked");
            return Some(
                json!({"time":now(),"pid":p.pid,"name":p.name,"start":p.born,
                "parent":{"name":"playwright.exe","pid":proof.parent.0},"handles":p.handles,
                "action":action,"reason":"orphan"}),
            );
        }
        None
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exact_helper_and_build_only() {
        assert!(helper("webkitgpuprocess.exe"));
        for name in [
            "chrome.exe",
            "playwright.exe",
            "webkitwebprocess.exe",
            "codex.exe",
            "explorer.exe",
        ] {
            assert!(!helper(name))
        }
        let root = Path::new("test");
        for (file, expected) in [
            ("test/webkit-23/x.exe", true),
            ("test/webkit-/x.exe", false),
            ("other/webkit-23/x.exe", false),
            ("test/webkit-1/more/x.exe", false),
        ] {
            assert_eq!(build(root, Path::new(file), "x.exe").is_some(), expected)
        }
    }
    #[test]
    fn requires_continuous_inactivity() {
        let mut q = Quiet::default();
        let mut a = Activity::default();
        let t = Instant::now();
        for i in 0..=10 {
            assert_eq!(q.ready(t + Duration::from_secs(i * 12), a), i == 10);
        }
        a.io[2] += 1;
        assert!(!q.ready(t + Duration::from_secs(132), a));
        assert!(!q.ready(t + Duration::from_secs(352), a));
    }
    #[test]
    fn only_verified_child_in_own_unoccupied_session_can_pass() {
        let proof = Proof {
            parent: (41901, 21),
            dir: PathBuf::from("unused"),
            quiet: Quiet::default(),
            attempted: false,
        };
        let me = Proc {
            pid: std::process::id(),
            session: 7,
            ..Default::default()
        };
        let p = Proc {
            pid: 41903,
            parent: 41901,
            session: 7,
            born: 42,
            name: "webkitnetworkprocess.exe".into(),
            handles: FLOOR,
            ..Default::default()
        };
        assert!(proof.eligible(&p, std::slice::from_ref(&me)));
        for other in [
            Proc {
                pid: p.parent,
                born: 99,
                ..Default::default()
            },
            Proc {
                parent: p.pid,
                ..Default::default()
            },
            Proc {
                session: 7,
                name: "playwright.exe".into(),
                ..Default::default()
            },
            Proc {
                name: "msiexec.exe".into(),
                ..Default::default()
            },
        ] {
            assert!(!proof.eligible(&p, &[me.clone(), other]));
        }
        for other in [
            Proc {
                handles: FLOOR - 1,
                ..p.clone()
            },
            Proc {
                session: 8,
                ..p.clone()
            },
            Proc {
                name: "chrome.exe".into(),
                ..p.clone()
            },
        ] {
            assert!(!proof.eligible(&other, std::slice::from_ref(&me)));
        }
    }
    #[test]
    fn orphan_without_parent_proof_never_armed() {
        let me = Proc {
            pid: std::process::id(),
            session: 1,
            ..Default::default()
        };
        let child = Proc {
            pid: 20,
            parent: 450,
            name: "webkitgpuprocess.exe".into(),
            born: 1,
            handles: 900_000,
            session: 1,
            ..Default::default()
        };
        let mut g = Orphans::default();
        assert!(g.tick(&[me, child.clone()], false, || true).is_none());
        assert!(!g.tracking(&child));
    }
}
