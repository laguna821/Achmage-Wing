//! Per-user safeguards. Only two fixed, signed clients can receive a normal
//! Restart Manager shutdown. Never take process targets from reports or flags.
use super::*;
use std::{os::windows::process::CommandExt, ptr::null};
use windows_sys::Win32::System::RestartManager::*;
const MIB: u64 = 1 << 20;
const DB: &str = "dropbox.exe";
const AL: &str = "alnotify.exe";
const AUTO: &str = "care-dropbox.enabled";
const QUIET: &str = "care-quiet.enabled";
const RESULT: &str = "care-action.json";
const DELAY: u64 = 8 * 3600;
const HISTORY_SEC: u64 = 6 * 3600;
const MIN_READY: u64 = 3 * 3600;
fn me(ps: &[Proc]) -> Option<u32> {
    ps.iter()
        .find(|p| p.pid == std::process::id() && p.session != 0)
        .map(|p| p.session)
}
fn permitted(home: &Path) -> bool {
    !home.join("maintenance.paused").exists() && !home.join("handoff.pending").exists()
}
fn config(home: &Path, k: &str) -> bool {
    home.join(k).is_file()
}
fn switch(home: &Path, k: &str, on: bool) -> Res<()> {
    let path = home.join(k);
    if on {
        save(&path, &json!({"enabled_at":now()}))
    } else {
        match fs::remove_file(path) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(e) => Err(e.to_string()),
        }
    }
}
fn path_for(name: &str) -> Option<PathBuf> {
    let rel = match name {
        DB => r"Dropbox\Client\Dropbox.exe",
        AL => r"ESTsoft\ALToolsManager\alnotify.exe",
        _ => return None,
    };
    Some(PathBuf::from(env::var_os("ProgramFiles(x86)")?).join(rel))
}
fn signed(name: &str, path: &Path) -> bool {
    let token = match name {
        DB => "Dropbox",
        AL => "ESTsoft",
        _ => return false,
    };
    let Some(sys) = env::var_os("SystemRoot") else {
        return false;
    };
    let exe = PathBuf::from(sys).join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
    let mut c = Command::new(exe);
    c.creation_flags(CREATE_NO_WINDOW).args(["-NoLogo","-NoProfile","-NonInteractive","-WindowStyle","Hidden","-Command",
 r#"$ErrorActionPreference='Stop';$env:PSModulePath=[IO.Path]::Combine($PSHOME,'Modules');$s=Get-AuthenticodeSignature -LiteralPath $env:WING_CHECK_PATH;if($s.Status -ne 'Valid'){exit 2};$n=$s.SignerCertificate.GetNameInfo('SimpleName',$false);if(($env:WING_CHECK_VENDOR -eq 'Dropbox' -and $n -match '^Dropbox,? Inc\.?$') -or ($env:WING_CHECK_VENDOR -eq 'ESTsoft' -and $n -eq 'ESTsoft Corp.')){exit 0};exit 3"#])
 .env("WING_CHECK_PATH",path).env("WING_CHECK_VENDOR",token)
 .stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
    let Ok(mut child) = c.spawn() else {
        return false;
    };
    let until = Instant::now() + Duration::from_secs(18);
    loop {
        match child.try_wait() {
            Ok(Some(rc)) => return rc.success(),
            Ok(None) if Instant::now() < until => thread::sleep(Duration::from_millis(80)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return false;
            }
        }
    }
}
#[repr(C)]
struct Provider {
    status: u32,
    name: [u16; 256],
    version: [u16; 256],
}
#[link(name = "CldApi")]
extern "system" {
    fn CfGetSyncRootInfoByPath(
        path: *const u16,
        kind: i32,
        result: *mut Provider,
        length: u32,
        used: *mut u32,
    ) -> i32;
}
fn cloud_state() -> Option<u32> {
    // Never touch a remote share, open user files, or assume a second root is idle.
    let meta = load(&PathBuf::from(env::var_os("LOCALAPPDATA")?).join(r"Dropbox\info.json"));
    let roots = meta.as_object()?;
    if roots.len() != 1 {
        return None;
    }
    let root = roots.values().next()?.get("path")?.as_str()?;
    let profile = PathBuf::from(env::var_os("USERPROFILE")?).join("Dropbox");
    if !profile.to_str()?.eq_ignore_ascii_case(root) {
        return None;
    }
    let mut p = Provider {
        status: 0,
        name: [0; 256],
        version: [0; 256],
    };
    let mut n = 0;
    let rc = unsafe {
        CfGetSyncRootInfoByPath(
            wide(root).as_ptr(),
            2,
            &mut p,
            size_of::<Provider>() as u32,
            &mut n,
        )
    };
    if rc != 0
        || n as usize != size_of::<Provider>()
        || String::from_utf16_lossy(&p.name[..p.name.iter().position(|v| *v == 0)?]) != "Dropbox"
    {
        return None;
    }
    Some(p.status)
}
fn visible(pid: u32) -> bool {
    unsafe extern "system" fn visit(w: HWND, ptr: LPARAM) -> i32 {
        let pair = &mut *(ptr as *mut (u32, bool));
        let mut p = 0;
        GetWindowThreadProcessId(w, &mut p);
        if p == pair.0 && IsWindowVisible(w) != 0 {
            pair.1 = true;
            return 0;
        }
        1
    }
    let mut pair = (pid, false);
    let ok = unsafe { EnumWindows(Some(visit), (&mut pair as *mut (u32, bool)) as isize) };
    ok == 0 || pair.1
}
fn matches(p: &Proc, ps: &[Proc]) -> bool {
    me(ps) == Some(p.session)
        && ps.iter().any(|q| {
            q.pid == p.pid && q.born == p.born && q.name == p.name && q.session == p.session
        })
}
fn pick<'a>(ps: &'a [Proc], name: &str) -> Option<&'a Proc> {
    let sid = me(ps)?;
    let mut unique = ps.iter().filter(|p| {
        p.name == name
            && p.session == sid
            && p.born != 0
            && !ps.iter().any(|q| {
                q.pid == p.parent && q.session == sid && q.born <= p.born && q.name == name
            })
    });
    let p = unique.next()?;
    if unique.next().is_some() {
        return None;
    }
    Some(p)
}
fn same_file(p: &Proc, path: &Path) -> bool {
    image(p.pid).is_some_and(|x| {
        x.as_os_str()
            .to_string_lossy()
            .eq_ignore_ascii_case(&path.to_string_lossy())
    })
}
fn group_io(ps: &[Proc], p: &Proc) -> u64 {
    ps.iter()
        .filter(|q| q.name == p.name && q.session == p.session)
        .fold(0u64, |v, q| {
            v.saturating_add(q.io_bytes[0])
                .saturating_add(q.io_bytes[1])
        })
}
fn ready(ps: &[Proc], p: &Proc, path: &Path) -> bool {
    if !matches(p, ps)
        || !same_file(p, path)
        || !pick(ps, &p.name).is_some_and(|x| x.pid == p.pid && x.born == p.born)
    {
        return false;
    }
    if p.name == AL {
        return true;
    }
    p.name == DB
        && cloud_state() == Some(1)
        && !setup_active(ps)
        && !ps
            .iter()
            .filter(|q| q.name == DB && q.session == p.session)
            .any(|q| visible(q.pid) || !same_file(q, path))
}
struct Rm(u32);
impl Drop for Rm {
    fn drop(&mut self) {
        unsafe {
            RmEndSession(self.0);
        }
    }
}
fn graceful(p: &Proc, check: impl Fn() -> bool) -> Res<u32> {
    unsafe {
        let mut key = [0u16; 33];
        let mut id = 0;
        if RmStartSession(&mut id, 0, key.as_mut_ptr()) != 0 {
            return Err("restart-manager unavailable".into());
        }
        let rm = Rm(id);
        let one = RM_UNIQUE_PROCESS {
            dwProcessId: p.pid,
            ProcessStartTime: FILETIME {
                dwLowDateTime: p.born as u32,
                dwHighDateTime: (p.born >> 32) as u32,
            },
        };
        if RmRegisterResources(rm.0, 0, null(), 1, &one, 0, null()) != 0 {
            return Err("registration failed".into());
        }
        let (mut need, mut n, mut why) = (0, 1, 0);
        let mut item = RM_PROCESS_INFO::default();
        if RmGetList(rm.0, &mut need, &mut n, &mut item, &mut why) != 0
            || n != 1
            || why != 0
            || (item.ApplicationType != RmMainWindow && item.ApplicationType != RmOtherWindow)
            || item.AppStatus != RmStatusRunning as u32
            || item.bRestartable != 0
            || item.TSSessionId != p.session
            || item.Process.dwProcessId != p.pid
            || filetime(item.Process.ProcessStartTime) != p.born
            || !check()
        {
            return Err("target changed or busy".into());
        }
        Ok(RmShutdown(rm.0, 0, None))
    }
}
fn restart(path: &Path) -> Res<()> {
    // A sync client outlives the command which initiated recovery. In particular
    // never keep a terminal's stdout pipe or any other inherited handles alive.
    let path = path.to_str().ok_or("invalid client path")?;
    let mut line = wide(&format!("\"{path}\" /home"));
    let mut startup = STARTUPINFOW {
        cb: size_of::<STARTUPINFOW>() as u32,
        ..Default::default()
    };
    let mut pi = PROCESS_INFORMATION::default();
    let dir = Path::new(path)
        .parent()
        .and_then(Path::to_str)
        .ok_or("invalid directory")?;
    unsafe {
        if CreateProcessW(
            wide(path).as_ptr(),
            line.as_mut_ptr(),
            null(),
            null(),
            0,
            CREATE_NO_WINDOW,
            null(),
            wide(dir).as_ptr(),
            &mut startup,
            &mut pi,
        ) == 0
        {
            return Err(last());
        }
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
    Ok(())
}
fn cooling(last: u64, t: u64) -> bool {
    last != 0 && t.saturating_sub(last) < DELAY
}
fn action(home: &Path, name: &str, auto: bool, expected: Option<Identity>) -> Res<Value> {
    use std::os::windows::fs::OpenOptionsExt;
    let _lock = fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .share_mode(0)
        .open(home.join("care.lock"))
        .map_err(ioerr)?;
    let allowed = || {
        permitted(home)
            && (!auto
                || config(home, if name == DB { AUTO } else { QUIET })
                    && (name != DB || idle_for(600_000)))
    };
    if !allowed() {
        return Err("paused or active user".into());
    }
    let ps = processes()?;
    let p = pick(&ps, name).ok_or("no single client owner")?;
    if expected.is_some_and(|id| id != (p.pid, p.born)) {
        return Err("client changed".into());
    }
    let path = path_for(name).ok_or("unsupported app")?;
    if !ready(&ps, p, &path) {
        return Err(
            "client busy, foreground, unknown sync state or unverified installation".into(),
        );
    }
    let last = home.join("care-dropbox-last.json");
    if name == DB && auto && cooling(load(&last)["time"].as_u64().unwrap_or(0), now()) {
        return Err("cooldown".into());
    }
    if !signed(name, &path) {
        return Err("publisher not verified".into());
    }
    if name == AL && auto && finish_notice(home, (p.pid, p.born)) {
        return Ok(json!({"result":"retired-expired-notice","previous_pid":p.pid}));
    }
    let bytes = group_io(&ps, p);
    if name == DB {
        for _ in 0..5 {
            thread::sleep(Duration::from_secs(1));
            let cur = processes()?;
            if !allowed() || !ready(&cur, p, &path) || !quiet_io(bytes, group_io(&cur, p)) {
                return Err("sync active or new I/O".into());
            }
        }
        save(&last, &json!({"time":now(),"pid":p.pid,"born":p.born}))?;
    }
    let rm_code = graceful(p, || {
        allowed()
            && processes().is_ok_and(|cur| {
                ready(&cur, p, &path) && (name != DB || quiet_io(bytes, group_io(&cur, p)))
            })
    })?;
    let until = Instant::now() + Duration::from_secs(if name == DB { 60 } else { 15 });
    let mut started = false;
    let mut successor_seen = false;
    loop {
        let cur = processes()?;
        let clients = cur
            .iter()
            .filter(|q| q.name == name && q.session == p.session)
            .count();
        if name == AL && clients == 0 {
            break;
        }
        if name == DB && !matches(p, &cur) {
            if !started && !successor_seen && clients == 0 {
                if !signed(name, &path) {
                    return Err("client changed while closing".into());
                }
                if !processes()?
                    .iter()
                    .any(|q| q.name == DB && q.session == p.session)
                {
                    restart(&path)?;
                }
                started = true;
            }
            if let Some(q) = pick(&cur, name) {
                if q.born > p.born && same_file(q, &path) {
                    successor_seen = true;
                    let state = cloud_state();
                    if state == Some(1) || Instant::now() >= until {
                        let result = if state == Some(1) {
                            "reconnected"
                        } else {
                            "started-sync-unconfirmed"
                        };
                        return Ok(
                            json!({"result":result,"previous_pid":p.pid,"pid":q.pid,"rm":rm_code,"provider":state}),
                        );
                    }
                }
            }
        }
        if Instant::now() >= until {
            if name == AL && auto && finish_notice(home, (p.pid, p.born)) {
                return Ok(
                    json!({"result":"retired-expired-notice","previous_pid":p.pid,"rm":rm_code}),
                );
            }
            return Err(format!("normal close not confirmed (Windows {rm_code})"));
        }
        thread::sleep(Duration::from_millis(250))
    }
    Ok(json!({"result":"quiet","previous_pid":p.pid,"rm":rm_code}))
}
// The standalone notification helper can record APP END and lose its last
// window but retain its WebView. The optional recovery below cannot take a
// caller-provided process, path, or PID. A log entry alone is never authority.
fn is_end_record(line: &str, pid: u32) -> bool {
    let Some((when, payload)) = line.trim_end().split_once("][") else {
        return false;
    };
    when.starts_with('[')
        && when.len() == 24
        && payload == format!("{pid}] [Info] App::exit APP END")
}
fn exited_notice(log: &str, pid: u32) -> bool {
    // A blocked watcher can still report a download after its UI thread has
    // exited. Accept only complete detect/failure pairs for that same instance.
    let mut lines = log.lines().rev();
    for _ in 0..=16 {
        let Some(last) = lines.next() else {
            return false;
        };
        if is_end_record(last, pid) {
            return true;
        }
        if !last.ends_with(&format!(
            "][{pid}] [Error] Watcher::popup window create failed: Runtime(FailedToSendMessage)"
        )) {
            return false;
        }
        let Some(detect) = lines.next() else {
            return false;
        };
        let prefix = format!("][{pid}] [Info] Watcher::detect download detected - ");
        if !detect
            .split_once(&prefix)
            .is_some_and(|(_, ext)| matches!(ext, "pdf 1" | "png 1" | "jpg 1" | "jpeg 1"))
        {
            return false;
        }
    }
    false
}
fn end_record(p: &Proc) -> bool {
    use std::io::{Read, Seek, SeekFrom};
    use std::os::windows::fs::MetadataExt;
    let Some(dir) = env::var_os("APPDATA") else {
        return false;
    };
    let Ok(mut f) = fs::File::open(PathBuf::from(dir).join(r"ESTsoft\ALNotify\ALNotify.log"))
    else {
        return false;
    };
    let Ok(meta) = f.metadata() else { return false };
    if !meta.is_file()
        || meta.last_write_time() <= p.born
        || meta
            .modified()
            .ok()
            .and_then(|t| t.elapsed().ok())
            .is_none_or(|d| d.as_secs() < 10)
        || f.seek(SeekFrom::Start(meta.len().saturating_sub(8192)))
            .is_err()
    {
        return false;
    }
    let mut buf = Vec::new();
    if f.take(8193).read_to_end(&mut buf).is_err() || buf.len() > 8192 {
        return false;
    }
    exited_notice(&String::from_utf8_lossy(&buf), p.pid)
}
fn no_notice_windows(pid: u32) -> bool {
    unsafe extern "system" fn visit(w: HWND, target: LPARAM) -> i32 {
        let mut owner = 0;
        if GetWindowThreadProcessId(w, &mut owner) == 0 {
            return 0;
        }
        i32::from(owner != target as u32)
    }
    unsafe { EnumWindows(Some(visit), pid as LPARAM) != 0 }
}
fn finish_notice(home: &Path, id: Identity) -> bool {
    let Some(path) = path_for(AL) else {
        return false;
    };
    let quiet = || -> Option<(u64, [u64; 2], u32)> {
        if !permitted(home) || !config(home, QUIET) {
            return None;
        }
        let ps = processes().ok()?;
        let p = pick(&ps, AL)?;
        if (p.pid, p.born) != id
            || !same_file(p, &path)
            || setup_active(&ps)
            || !end_record(p)
            || !no_notice_windows(p.pid)
        {
            return None;
        }
        Some((p.cpu, p.io_bytes, p.handles))
    };
    let Some(sample) = quiet() else { return false };
    thread::sleep(Duration::from_secs(4));
    if quiet() != Some(sample) || !signed(AL, &path) {
        return false;
    }
    unsafe {
        let h = OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE | PROCESS_TERMINATE,
            0,
            id.0,
        );
        if h.is_null() {
            return false;
        }
        let (mut born, mut exit, mut k, mut u) = Default::default();
        let valid = WaitForSingleObject(h, 0) == WAIT_TIMEOUT
            && GetProcessTimes(h, &mut born, &mut exit, &mut k, &mut u) != 0
            && filetime(born) == id.1
            && crate::retire::login(h)
                .is_some_and(|a| Some(a) == crate::retire::login(GetCurrentProcess()))
            && quiet() == Some(sample);
        let done =
            valid && TerminateProcess(h, 0) != 0 && WaitForSingleObject(h, 3000) == WAIT_OBJECT_0;
        CloseHandle(h);
        done
    }
}

fn quiet_io(from: u64, to: u64) -> bool {
    to.checked_sub(from).is_some_and(|v| v <= 256 * 1024)
}
fn perform(home: &Path, name: &str, auto: bool, expected: Option<Identity>) -> Res<Value> {
    let result = action(home, name, auto, expected);
    let row = json!({"app":name,"time":now(),"automatic":auto,"result":result.as_ref().ok(),"error":result.as_ref().err()});
    save(&home.join(RESULT), &row)?;
    note(home, &row.to_string());
    result.map(|_| row)
}
#[derive(Clone, Default)]
struct Mark {
    time: u64,
    commit: u64,
    ram: u64,
    handles: u32,
}
impl Mark {
    fn new(p: &Proc, t: u64) -> Self {
        Self {
            time: t,
            commit: p.commit,
            ram: p.private_ws,
            handles: p.handles,
        }
    }
}
#[derive(Default)]
struct Curve {
    points: VecDeque<Mark>,
    last_seen: u64,
}
impl Curve {
    fn add(&mut self, p: &Proc, t: u64) {
        if t < self.last_seen || t.saturating_sub(self.last_seen) > 180 {
            self.points.clear()
        }
        self.last_seen = t;
        self.points
            .retain(|x| t.saturating_sub(x.time) <= HISTORY_SEC);
        if self.points.back().is_none_or(|v| t >= v.time + 300) {
            self.points.push_back(Mark::new(p, t))
        }
    }
    fn rising(&self) -> bool {
        if self.points.len() < 34 {
            return false;
        }
        let points: Vec<_> = self.points.iter().step_by(3).collect();
        let n = points
            .windows(2)
            .filter(|w| w[1].commit > w[0].commit)
            .count();
        n * 4 >= (points.len() - 1) * 3
    }
}
fn private_growth(age: u64, ram: u64, baseline: u64, recent_low: u64) -> bool {
    age >= MIN_READY
        && ram >= 800 * MIB
        && recent_low >= baseline.saturating_add(256 * MIB)
        && ram >= baseline.saturating_add(256 * MIB)
}
impl Curve {
    fn private_growth(&self, p: &Proc, age: u64) -> bool {
        if self.points.len() < 36 {
            return false;
        }
        let mut first: Vec<_> = self.points.iter().skip(2).take(3).map(|m| m.ram).collect();
        first.sort_unstable();
        let low = self
            .points
            .iter()
            .rev()
            .take(3)
            .map(|m| m.ram)
            .min()
            .unwrap_or_default();
        private_growth(age, p.private_ws, first[1], low)
    }
}
fn eligible(age: u64, delta: u64, commit: u64, available: u64, consistent: bool) -> bool {
    age >= MIN_READY
        && consistent
        && delta >= 512 * MIB
        && commit >= 2 * 1024 * MIB
        && (available < 2 * 1024 * MIB || commit >= 3 * 1024 * MIB)
}
#[derive(Default)]
pub(super) struct Watch {
    curves: HashMap<Identity, Curve>,
    attempted: Option<(Identity, u64)>,
    next: u64,
    last: Option<(Identity, u64, u64)>,
    worker: Option<thread::JoinHandle<()>>,
}
fn burst(ps: &[Proc], s: u32) -> Option<Value> {
    let mut counts = HashMap::new();
    for p in ps.iter().filter(|p| p.session == s) {
        *counts.entry(p.name.as_str()).or_insert(0usize) += 1
    }
    let git = counts.get("git.exe").copied().unwrap_or(0)
        + counts.get("git-upload-pack.exe").copied().unwrap_or(0)
        + counts.get("sh.exe").copied().unwrap_or(0);
    let max = counts.iter().max_by_key(|x| *x.1)?;
    (git>=48||*max.1>=96||ps.len()>=850).then(||json!({"process_count":ps.len(),"git_family":git,"largest":max.0,"count":max.1,"action":"observe"}))
}
impl Watch {
    pub(super) fn update(
        &mut self,
        ps: &[Proc],
        home: &Path,
        at: u64,
        available: u64,
        paused: bool,
    ) -> Value {
        let Some(sid) = me(ps) else {
            return Value::Null;
        };
        let saving = crate::power::mode(home) != "normal";
        let mut high = vec![];
        let mut candidate = None;
        let mut next = HashMap::with_capacity(ps.len());
        for p in ps.iter().filter(|q| q.pid != 0 && q.born != 0) {
            let id = (p.pid, p.born);
            let mut c = self.curves.remove(&id).unwrap_or_default();
            c.add(p, at);
            if let Some(first) = c.points.front() {
                let age = at.saturating_sub(first.time);
                let change = p.commit.saturating_sub(first.commit);
                let hd = p.handles.saturating_sub(first.handles);
                let resident = saving && p.name == DB && c.private_growth(p, age);
                if age >= 600 && (resident || change >= 128 * MIB || hd >= 512) {
                    let rising = c.rising();
                    high.push(json!({"name":p.name,"pid":p.pid,"start":p.born,"seconds":age,"commit_delta_mib":change/MIB,
       "ram_delta_mib":(p.private_ws as i64-first.ram as i64)/(MIB as i64),"handle_increase":hd,"sustained":rising}));
                    if p.session == sid
                        && p.name == DB
                        && (resident || eligible(age, change, p.commit, available, rising))
                    {
                        candidate = Some(id)
                    }
                }
            }
            next.insert(id, c);
        }
        self.curves = next;
        high.sort_by_key(|v| std::cmp::Reverse(v["commit_delta_mib"].as_u64().unwrap_or(0)));
        high.truncate(12);
        let auto = config(home, AUTO);
        let quiet = config(home, QUIET);
        let db = pick(ps, DB);
        let sync = if db.is_some() { cloud_state() } else { None };
        let mut reason = "no-single-owner";
        let mut db_ready = false;
        if let Some(p) = db {
            let id = (p.pid, p.born);
            let bytes = group_io(ps, p);
            let prev = self
                .last
                .filter(|(last, _, before)| *last == id && quiet_io(*before, bytes));
            let since = prev.map(|(_, t, _)| t).unwrap_or(at);
            self.last = if sync == Some(1) && !paused {
                Some((id, since, bytes))
            } else {
                None
            };
            reason = if paused {
                "paused"
            } else if !auto {
                "disabled"
            } else if sync != Some(1) {
                "sync-busy-or-unknown"
            } else if candidate != Some(id) {
                "growth-below-limit-or-warming-up"
            } else if self.last.is_none() || at.saturating_sub(since) < 120 {
                "recent-io"
            } else if !idle_for(600_000) {
                "recent-input"
            } else if cooling(
                load(&home.join("care-dropbox-last.json"))["time"]
                    .as_u64()
                    .unwrap_or(0),
                at,
            ) {
                "cooldown"
            } else if at < self.next {
                "retry-delay"
            } else if setup_active(ps)
                || ps
                    .iter()
                    .any(|q| q.session == sid && q.name == DB && visible(q.pid))
            {
                "setup-or-window"
            } else {
                "ready"
            };
            db_ready = reason == "ready";
        } else {
            self.last = None
        }
        if self.worker.as_ref().is_some_and(|x| x.is_finished()) {
            let _ = self.worker.take().unwrap().join();
        }
        // A manual request only asks the live observer to prioritize the next
        // eligible sweep. Neither state files nor the CLI authorize a restart.
        let request = home.join("memory-request.json");
        let asked = load(&request)["time"]
            .as_u64()
            .and_then(|t| at.checked_sub(t))
            .is_some_and(|s| s <= 36);
        if asked {
            let _ = fs::remove_file(&request);
            let _ = save(
                &home.join("memory-decision.json"),
                &json!({"time":at,"dropbox":reason,"busy":self.worker.is_some()}),
            );
        }
        if !paused && self.worker.is_none() {
            let al = pick(ps, AL).map(|p| (p.pid, p.born));
            let work = if quiet
                && !(asked && db_ready)
                && !setup_active(ps)
                && al.is_some_and(|id| {
                    self.attempted
                        .is_none_or(|(prev, t)| id != prev || at.saturating_sub(t) >= 900)
                }) {
                self.attempted = al.map(|id| (id, at));
                Some((AL, al))
            } else if db_ready && at >= self.next {
                self.next = at + 900;
                Some((DB, candidate))
            } else {
                None
            };
            if let Some((name, id)) = work {
                let dir = home.to_path_buf();
                self.worker = thread::Builder::new()
                    .name("wing-app-care".into())
                    .spawn(move || {
                        let _ = perform(&dir, name, true, id);
                    })
                    .ok();
            }
        }
        let usage = |name: &str| {
            let mut a = [0u64; 4];
            for q in ps.iter().filter(|q| q.name == name && q.session == sid) {
                a[0] += 1;
                a[1] += q.private_ws;
                a[2] += q.commit;
                a[3] += q.handles as u64
            }
            json!({"count":a[0],"ram_mib":a[1]/MIB,"commit_mib":a[2]/MIB,"handles":a[3]})
        };
        json!({"growing":high,"burst":burst(ps,sid),"dropbox":usage(DB),"provider_status":sync,"dropbox_auto":auto,
    "dropbox_decision":reason,"quiet_downloads":quiet,"alnotify":usage(AL),"last":load(&home.join(RESULT)),"sampling_seconds":300,
    "window_seconds":HISTORY_SEC,"running":self.worker.is_some()})
    }
}
pub(in crate::health) fn recover(home: &Path) -> Res<()> {
    let live = newest(home, SNAP, "live.json");
    let at = now();
    if !permitted(home)
        || live["paused"] != false
        || live["time"]
            .as_u64()
            .and_then(|t| at.checked_sub(t))
            .is_none_or(|s| s > 3 * PERIOD)
    {
        return Err("Monitoring paused or stale. No recovery requested.".into());
    }
    save(&home.join("memory-request.json"), &json!({"time":at}))?;
    println!(
        "{}",
        json!({"result":"guarded-sweep-requested","dropbox":live["care"]["dropbox_decision"],
        "force":false,"next_seconds":PERIOD})
    );
    Ok(())
}
pub(in crate::health) fn command(home: &Path, args: &[String]) -> Res<()> {
    match args {
        [] => {}
        [a] if a == "auto-on" => switch(home, AUTO, true)?,
        [a] if a == "auto-off" => switch(home, AUTO, false)?,
        [a] if a == "quiet-on" => switch(home, QUIET, true)?,
        [a] if a == "quiet-off" => switch(home, QUIET, false)?,
        [a] if a == "restart-dropbox" => {
            let row = perform(home, DB, false, None)?;
            println!("{row}");
            return Ok(());
        }
        _ => return Err("aw care [auto-on|auto-off|quiet-on|quiet-off|restart-dropbox]".into()),
    }
    let saved = newest(home, SNAP, "live.json");
    let t = saved["time"].as_u64().unwrap_or(0);
    let fresh = (t..=t.saturating_add(3 * PERIOD)).contains(&now());
    println!(
        "{}",
        json!({"fresh":fresh,"time":t,"auto":config(home,AUTO),"quiet":config(home,QUIET),"last_action":load(&home.join(RESULT)),
 "monitor":if fresh{&saved["care"]}else{&Value::Null}})
    );
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn private_growth_requires_age_floor_and_sustained_delta() {
        let ok = |age, ram, low| private_growth(age, ram * MIB, 500 * MIB, low * MIB);
        assert!(ok(10800, 800, 756));
        assert!(!ok(10799, 800, 756));
        assert!(!ok(10800, 799, 756));
        assert!(!ok(10800, 950, 755));
    }
    #[test]
    fn only_exact_helper_exit_is_evidence() {
        let line = "[2026-12-30 15:29:34.988][12480] [Info] App::exit APP END";
        assert!(is_end_record(line, 12480));
        assert!(!is_end_record(line, 2480));
        assert!(!is_end_record(&line.replace("END", "START"), 12480));
        assert!(!is_end_record(
            &line.replace("App::exit", "Window::close"),
            12480
        ));
        assert!(!is_end_record(&format!("{line} pending"), 12480));
    }
    #[test]
    fn only_failed_popup_may_follow_exit() {
        let line = "[2026-12-30 15:29:34.988][12480] [Info] App::exit APP END";
        let detect =
            "[2026-12-30 15:42:47.165][12480] [Info] Watcher::detect download detected - pdf 1";
        let gone="[2026-12-30 15:42:47.172][12480] [Error] Watcher::popup window create failed: Runtime(FailedToSendMessage)";
        let text = format!("{line}\n{detect}\n{gone}\n");
        assert!(exited_notice(&text, 12480));
        assert!(!exited_notice(&text, 1));
        assert!(!exited_notice(
            &format!("{text}App::setup APP START"),
            12480
        ));
        assert!(!exited_notice(&format!("{line}\n{detect}"), 12480));
        assert!(!exited_notice(&format!("{detect}\n{gone}"), 12480));
        assert!(!exited_notice(
            &format!("{line}\n{detect}\n{}", gone.replace("12480", "1")),
            12480
        ));
        assert!(!exited_notice(
            &format!("{line}\n{detect}\nPopup::show notify popup shown - ext pdf"),
            12480
        ));
    }
    #[test]
    fn busy_and_resets_block_restart() {
        assert!(quiet_io(40, 41));
        assert!(!quiet_io(1, 300000));
        assert!(!quiet_io(12, 3));
        assert!(cooling(500, 499));
        assert!(cooling(100, 100 + DELAY - 1));
        assert!(!cooling(100, 100 + DELAY));
    }
    #[test]
    fn requires_real_pressure_and_trend() {
        let good = |t, d: u64, c: u64, a: u64, ok| eligible(t, d * MIB, c * MIB, a * MIB, ok);
        assert!(good(15000, 700, 2500, 1400, true));
        assert!(!good(15000, 700, 2500, 3000, true));
        assert!(!good(500, 700, 3500, 1400, true));
        assert!(!good(15000, 30, 3500, 1400, true));
        assert!(!good(15000, 700, 3500, 1400, false))
    }
    #[test]
    fn track_growth_then_reset_on_gap() {
        let mut c = Curve::default();
        for i in 1..=1110 {
            let p = Proc {
                commit: i * MIB,
                ..Default::default()
            };
            c.add(&p, i * 12);
        }
        assert!(c.rising());
        c.add(&Proc::default(), 30000);
        assert!(!c.rising());
        assert_eq!(c.points.len(), 1);
    }
    #[test]
    fn detect_burst_without_a_kill_path() {
        let p = Proc {
            name: "git.exe".into(),
            session: 5,
            ..Default::default()
        };
        assert!(burst(&vec![p.clone(); 47], 5).is_none());
        assert_eq!(burst(&vec![p.clone(); 50], 5).unwrap()["action"], "observe");
        assert!(burst(&vec![p; 80], 4).is_none());
        assert!(path_for("unknown.exe").is_none());
    }
}
