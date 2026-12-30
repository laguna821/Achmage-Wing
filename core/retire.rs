//! Retirement of isolated, idle Windows folder servers. One verified server at a time.
//! The resident session is the only writer. Never accept a PID or eligibility from disk or IPC.
use super::system::*;
#[path = "automation.rs"]
pub(crate) mod automation;
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    mem::size_of,
    ptr::{null, null_mut},
    time::Instant,
};
use windows_sys::Win32::{
    Foundation::*,
    Security::*,
    System::{RestartManager::*, SystemInformation::*, Threading::*},
    UI::WindowsAndMessaging::*,
};

const FOLDER: &str = "/factory,{75dff2b7-6936-4c06-a8bb-676a7b00b24b} -embedding";
const OLD_DESKTOP: &str = "/factory,{682159d9-c321-47ca-b3f1-30e36b2ec8b9} -embedding";
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum Role {
    Folder,
    PreviousDesktop,
}
fn role(line: &str, image: &str) -> Option<Role> {
    let text = line.to_ascii_lowercase();
    let exe = image.to_ascii_lowercase();
    let args = text
        .strip_prefix(&format!("\"{exe}\" "))
        .or_else(|| text.strip_prefix(&format!("{exe} ")))?;
    match args {
        FOLDER => Some(Role::Folder),
        OLD_DESKTOP => Some(Role::PreviousDesktop),
        _ => None,
    }
}
fn eligible_kind(kind: Role, born: u64, shell_born: u64, age: u64, refs: usize) -> bool {
    match kind {
        Role::Folder => age >= 1800 && refs >= 128,
        // Never recycle the current desktop's COM host. An obsolete host must
        // predate the current shell and show severe, self-only accumulation.
        Role::PreviousDesktop => born < shell_born && age >= 86400 && refs >= 20_000,
    }
}
struct Handle(HANDLE);
impl Drop for Handle {
    fn drop(&mut self) {
        unsafe {
            CloseHandle(self.0);
        }
    }
}
fn stamp(t: FILETIME) -> u64 {
    (t.dwHighDateTime as u64) << 32 | t.dwLowDateTime as u64
}
pub(crate) fn login(h: HANDLE) -> Option<(u32, i32)> {
    unsafe {
        let mut tok = null_mut();
        if OpenProcessToken(h, TOKEN_QUERY, &mut tok) == 0 {
            return None;
        }
        let tok = Handle(tok);
        let mut info = TOKEN_STATISTICS::default();
        let mut len = 0;
        if GetTokenInformation(
            tok.0,
            TokenStatistics,
            (&mut info as *mut TOKEN_STATISTICS).cast(),
            size_of::<TOKEN_STATISTICS>() as u32,
            &mut len,
        ) == 0
        {
            return None;
        }
        Some((
            info.AuthenticationId.LowPart,
            info.AuthenticationId.HighPart,
        ))
    }
}
#[link(name = "ntdll")]
extern "system" {
    fn NtQueryInformationProcess(
        h: HANDLE,
        kind: u32,
        out: *mut std::ffi::c_void,
        n: u32,
        used: *mut u32,
    ) -> i32;
}
fn classify(h: HANDLE) -> Option<Role> {
    unsafe {
        let mut path = [0u16; 512];
        let n = GetSystemWindowsDirectoryW(path.as_mut_ptr(), path.len() as u32) as usize;
        if n == 0 || n >= path.len() {
            return None;
        }
        let expected = format!("{}\\explorer.exe", String::from_utf16(&path[..n]).ok()?);
        let mut size = path.len() as u32;
        if QueryFullProcessImageNameW(h, 0, path.as_mut_ptr(), &mut size) == 0
            || !String::from_utf16(&path[..size as usize])
                .ok()?
                .eq_ignore_ascii_case(&expected)
        {
            return None;
        }
        // ProcessCommandLineInformation returns a UNICODE_STRING inside our own buffer.
        let mut buf = [0usize; 512];
        let mut used = 0;
        if NtQueryInformationProcess(
            h,
            60,
            buf.as_mut_ptr().cast(),
            size_of::<[usize; 512]>() as u32,
            &mut used,
        ) != 0
            || (used as usize) < size_of::<UNICODE_STRING>()
            || used as usize > size_of::<[usize; 512]>()
        {
            return None;
        }
        let s = &*buf.as_ptr().cast::<UNICODE_STRING>();
        let p = s.Buffer as usize;
        let base = buf.as_ptr() as usize;
        if p < base + size_of::<UNICODE_STRING>()
            || p % 2 != 0
            || s.Length % 2 != 0
            || p.checked_add(s.Length as usize)? > base + used as usize
        {
            return None;
        }
        role(
            &String::from_utf16(std::slice::from_raw_parts(s.Buffer, s.Length as usize / 2))
                .ok()?,
            &expected,
        )
    }
}
fn owner(w: HWND) -> u32 {
    let mut pid = 0;
    if !w.is_null() {
        unsafe {
            GetWindowThreadProcessId(w, &mut pid);
        }
    }
    pid
}
// Smooth publishes a second Shell_TrayWnd. The first one in z-order
// is not necessarily the desktop owner's hidden native tray.
unsafe extern "system" fn native_tray(w: HWND, data: LPARAM) -> i32 {
    let pair = &mut *(data as *mut (u32, bool));
    if owner(w) == pair.0 {
        let mut buf = [0u16; 64];
        let n = GetClassNameW(w, buf.as_mut_ptr(), 64);
        if n > 0
            && buf[..n as usize]
                .iter()
                .copied()
                .eq("Shell_TrayWnd".encode_utf16())
        {
            pair.1 = true;
        }
    }
    1
}
fn shell() -> Option<u32> {
    unsafe {
        let id = owner(GetShellWindow());
        let mut pair = (id, false);
        if id == 0
            || EnumWindows(Some(native_tray), (&mut pair as *mut (u32, bool)) as LPARAM) == 0
            || !pair.1
        {
            return None;
        }
        (owner(GetShellWindow()) == id).then_some(id)
    }
}
fn inert_window(name: &str, visible: bool) -> bool {
    !visible
        && matches!(
            name,
            "WorkerW"
                | "GDI+ Hook Window Class"
                | "Windows.UI.Core.CoreWindow"
                | "MSCTFIME UI"
                | "IME"
        )
}
unsafe extern "system" fn check_window(w: HWND, target: LPARAM) -> i32 {
    if owner(w) != target as u32 {
        return 1;
    }
    let mut name = [0u16; 128];
    let n = GetClassNameW(w, name.as_mut_ptr(), name.len() as i32);
    if n <= 0 || n as usize >= name.len() - 1 {
        return 0;
    }
    i32::from(inert_window(
        &String::from_utf16_lossy(&name[..n as usize]),
        IsWindowVisible(w) != 0,
    ))
}
fn no_ui(pid: u32) -> bool {
    unsafe {
        owner(GetForegroundWindow()) != pid && EnumWindows(Some(check_window), pid as LPARAM) != 0
    }
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct Sample {
    pid: u32,
    born: u64,
    shell: u32,
    shell_born: u64,
    role: Role,
    coordinator: [u64; 5],
    cpu: u64,
    read: u64,
    write: u64,
    reads: u64,
    writes: u64,
}
fn inspect(p: &Proc, ps: &[Proc], sh: &Proc, h: HANDLE) -> Option<Sample> {
    if p.session != sh.session
        || p.pid == sh.pid
        || sh.name != "explorer.exe"
        || p.name != "explorer.exe"
        || p.born == 0
        || sh.born == 0
        || ps.iter().any(|x| x.parent == p.pid && x.born >= p.born)
        || !no_ui(p.pid)
    {
        return None;
    }
    unsafe {
        if WaitForSingleObject(h, 0) != WAIT_TIMEOUT || login(h)? != login(GetCurrentProcess())? {
            return None;
        }
        let mut io = IO_COUNTERS::default();
        let (mut born, mut exit, mut k, mut u) = Default::default();
        if GetProcessTimes(h, &mut born, &mut exit, &mut k, &mut u) == 0
            || stamp(born) != p.born
            || GetProcessIoCounters(h, &mut io) == 0
        {
            return None;
        }
        Some(Sample {
            pid: p.pid,
            born: p.born,
            shell: sh.pid,
            shell_born: sh.born,
            role: classify(h)?,
            coordinator: update_mark(ps),
            cpu: stamp(k) + stamp(u),
            read: io.ReadTransferCount,
            write: io.WriteTransferCount,
            reads: io.ReadOperationCount,
            writes: io.WriteOperationCount,
        })
    }
}
fn open(pid: u32, access: u32) -> Option<Handle> {
    let h = unsafe {
        OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE | access,
            0,
            pid,
        )
    };
    if h.is_null() {
        None
    } else {
        Some(Handle(h))
    }
}
fn system_time() -> u64 {
    unsafe {
        let mut now = FILETIME::default();
        GetSystemTimeAsFileTime(&mut now);
        stamp(now)
    }
}
fn targets() -> Option<(Vec<Proc>, Proc)> {
    let list = processes().ok()?;
    let sid = list.iter().find(|p| p.pid == std::process::id())?.session;
    let id = shell()?;
    let sh = list
        .iter()
        .find(|p| p.pid == id && p.session == sid && sid != 0 && p.name == "explorer.exe")?
        .clone();
    if setup_active(&list) {
        return None;
    }
    Some((list, sh))
}
fn verify(sample: Sample, h: HANDLE) -> Option<usize> {
    let (ps, sh) = targets()?;
    let p = ps
        .iter()
        .find(|p| p.pid == sample.pid && p.born == sample.born)?;
    let r = retention(&[p.pid]).ok()?.remove(&p.pid)?;
    let age = system_time().saturating_sub(p.born) / 10_000_000;
    if !r.self_only
        || !eligible_kind(sample.role, p.born, sh.born, age, r.handles)
        || inspect(p, &ps, &sh, h)? != sample
        || shell() != Some(sh.pid)
    {
        return None;
    }
    Some(r.handles)
}
struct Session(u32);
impl Drop for Session {
    fn drop(&mut self) {
        unsafe {
            RmEndSession(self.0);
        }
    }
}
fn request_exit(s: Sample, h: HANDLE, enabled: &impl Fn() -> bool) -> Option<u32> {
    unsafe {
        let mut key = [0u16; 33];
        let mut id = 0;
        if RmStartSession(&mut id, 0, key.as_mut_ptr()) != 0 {
            return None;
        }
        let session = Session(id);
        let one = RM_UNIQUE_PROCESS {
            dwProcessId: s.pid,
            ProcessStartTime: FILETIME {
                dwLowDateTime: s.born as u32,
                dwHighDateTime: (s.born >> 32) as u32,
            },
        };
        if RmRegisterResources(session.0, 0, null(), 1, &one, 0, null()) != 0 {
            return None;
        }
        let (mut need, mut n, mut reasons) = (0, 1, 0);
        let mut item = RM_PROCESS_INFO::default();
        if RmGetList(session.0, &mut need, &mut n, &mut item, &mut reasons) != 0
            || n != 1
            || reasons != 0
            || item.ApplicationType != RmExplorer
            || item.AppStatus != RmStatusRunning as u32
            || item.bRestartable != 0
            || item.Process.dwProcessId != s.pid
            || stamp(item.Process.ProcessStartTime) != s.born
            || item.TSSessionId
                != processes()
                    .ok()?
                    .iter()
                    .find(|p| p.pid == std::process::id())?
                    .session
        {
            return None;
        }
        verify(s, h)?;
        if !enabled() {
            return None;
        }
        Some(RmShutdown(session.0, 0, None))
    }
}
#[derive(Clone)]
struct Watch {
    sample: Sample,
    since: Instant,
    count: usize,
}
impl Watch {
    fn stable(&self, elapsed: u64) -> bool {
        self.count >= 3
            && elapsed
                >= match self.sample.role {
                    Role::Folder => 120,
                    Role::PreviousDesktop => 300,
                }
    }
}
#[derive(Default)]
pub struct Guard {
    samples: HashMap<u32, Watch>,
    attempted: HashMap<u32, u64>,
    blocked: bool,
    pub closed: usize,
    pub verified: usize,
    pub last: String,
}
impl Guard {
    pub fn preview() -> Value {
        let mut guard = Self::default();
        let _ = guard.tick(|| false);
        json!({"isolated":guard.samples.len(),"shell_confirmed":shell().is_some(),
        "installer":processes().ok().map(|ps|setup_active(&ps))})
    }
    pub fn summary(&self) -> Value {
        json!({"tracking":self.samples.len(),"qualified":self.verified,"retired":self.closed,"last":self.last,"suspended":self.blocked})
    }
    pub fn clear(&mut self) {
        self.samples.clear();
        self.verified = 0;
    }
    pub fn tick(&mut self, enabled: impl Fn() -> bool) -> Option<String> {
        if self.blocked {
            return None;
        }
        let Some((list, sh)) = targets() else {
            self.clear();
            return None;
        };
        self.attempted
            .retain(|pid, born| list.iter().any(|p| p.pid == *pid && p.born == *born));
        let mut next = HashMap::new();
        let mut pending = Vec::new();
        let at = Instant::now();
        let clock = system_time();
        for p in list
            .iter()
            .filter(|p| p.pid != sh.pid && p.name == "explorer.exe" && p.session == sh.session)
        {
            if self.attempted.get(&p.pid) == Some(&p.born)
                || clock.saturating_sub(p.born) < 18_000_000_000
            {
                continue;
            }
            let Some(h) = open(p.pid, 0) else {
                continue;
            };
            let Some(s) = inspect(p, &list, &sh, h.0) else {
                continue;
            };
            let mut w = self
                .samples
                .remove(&p.pid)
                .filter(|w| w.sample == s)
                .unwrap_or(Watch {
                    sample: s,
                    since: at,
                    count: 0,
                });
            w.count += 1;
            if w.stable(at.duration_since(w.since).as_secs())
                && eligible_kind(
                    s.role,
                    s.born,
                    s.shell_born,
                    clock.saturating_sub(s.born) / 10_000_000,
                    usize::MAX,
                )
            {
                pending.push(s);
            }
            next.insert(p.pid, w);
        }
        self.samples = next;
        self.verified = 0;
        if pending.is_empty() || !enabled() {
            return None;
        }
        let refs = retention(&pending.iter().map(|s| s.pid).collect::<Vec<_>>()).ok()?;
        pending.retain(|s| {
            refs.get(&s.pid).is_some_and(|r| {
                r.self_only
                    && eligible_kind(
                        s.role,
                        s.born,
                        s.shell_born,
                        clock.saturating_sub(s.born) / 10_000_000,
                        r.handles,
                    )
            })
        });
        self.verified = pending.len();
        pending.sort_by_key(|s| (s.role == Role::PreviousDesktop, s.born));
        let s = *pending.first()?;
        let h = open(s.pid, 0)?;
        let handles = verify(s, h.0)?;
        self.attempted.insert(s.pid, s.born);
        self.samples.remove(&s.pid);
        let result = request_exit(s, h.0, &enabled);
        let mut method = "normal";
        let mut closed = unsafe { WaitForSingleObject(h.0, 1000) == WAIT_OBJECT_0 };
        // Only a failed graceful shutdown of this exact non-restartable server
        // qualifies. No general-purpose stop interface, no force flag to Restart Manager.
        if !closed && result == Some(ERROR_FAIL_SHUTDOWN) && enabled() {
            if let Some(exact) = open(s.pid, PROCESS_TERMINATE) {
                if verify(s, exact.0).is_some()
                    && enabled()
                    && no_ui(s.pid)
                    && shell() == Some(sh.pid)
                {
                    method = "stale-host";
                    closed = unsafe {
                        TerminateProcess(exact.0, 0) != 0
                            && WaitForSingleObject(exact.0, 5000) == WAIT_OBJECT_0
                    };
                }
            }
        }
        if closed {
            self.closed += 1;
        }
        if shell() != Some(s.shell) {
            self.blocked = true;
        }
        self.last = format!(
            "Explorer #{} {:?} self={} rm={:?} {} closed={} shell_ok={}",
            s.pid, s.role, handles, result, method, closed, !self.blocked
        );
        Some(self.last.clone())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_exact_factory_roles() {
        let path = r"C:\Windows\explorer.exe";
        assert_eq!(role(&format!("{path} {FOLDER}"), path), Some(Role::Folder));
        assert_eq!(
            role(&format!("\"{path}\" {OLD_DESKTOP}"), path),
            Some(Role::PreviousDesktop)
        );
        for cmd in [
            path.to_string(),
            format!("{path} {FOLDER} /root"),
            format!("D:\\explorer.exe {FOLDER}"),
            format!("{path} /select,file"),
        ] {
            assert_eq!(role(&cmd, path), None);
        }
    }
    #[test]
    fn visible_or_unrecognized_stays() {
        assert!(inert_window("WorkerW", false));
        assert!(!inert_window("WorkerW", true));
        for name in [
            "CabinetWClass",
            "Progman",
            "Shell_TrayWnd",
            "#32770",
            "OperationStatusWindow",
            "Unknown",
        ] {
            assert!(!inert_window(name, false));
        }
    }
    #[test]
    fn desktop_lifetime_and_leak_gates() {
        assert!(!eligible_kind(Role::PreviousDesktop, 40, 30, 90000, 50000));
        assert!(!eligible_kind(Role::PreviousDesktop, 20, 30, 90000, 19999));
        assert!(eligible_kind(Role::PreviousDesktop, 20, 30, 90000, 50000));
        assert!(!eligible_kind(Role::Folder, 10, 20, 1799, 300));
        assert!(!eligible_kind(Role::Folder, 10, 20, 1800, 127));
        assert!(eligible_kind(Role::Folder, 10, 20, 1800, 128));
    }
    #[test]
    fn changing_activity_or_identity_breaks_chain() {
        let sample = Sample {
            pid: 1,
            born: 1,
            shell: 2,
            shell_born: 2,
            role: Role::Folder,
            coordinator: [0; 5],
            cpu: 0,
            reads: 0,
            writes: 0,
            read: 0,
            write: 0,
        };
        let mut w = Watch {
            sample,
            since: Instant::now(),
            count: 2,
        };
        assert!(!w.stable(500));
        w.count += 1;
        assert!(!w.stable(119));
        assert!(w.stable(120));
        for other in [
            Sample { born: 2, ..sample },
            Sample {
                coordinator: [1; 5],
                ..sample
            },
            Sample { write: 1, ..sample },
            Sample { cpu: 1, ..sample },
            Sample {
                shell_born: 7,
                ..sample
            },
            Sample { reads: 1, ..sample },
        ] {
            assert_ne!(sample, other);
        }
    }
    #[test]
    fn disabled_guard_never_takes_action() {
        let mut guard = Guard::default();
        assert!(guard.tick(|| false).is_none());
        assert_eq!(guard.closed, 0);
        assert!(guard.attempted.is_empty());
    }
}
