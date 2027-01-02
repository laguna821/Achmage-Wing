//! Session-only shortcuts. Never collect input text.
//! The hook thread only decides and queues. Windows skips, and may drop, a keyboard hook that
//! answers late, so starting programs and watching windows happen on other threads.
use super::*;
use crate::chords::{Chords, Event, Verdict, OWN_KEY};
use std::{
    io::Write,
    process::Stdio,
    ptr::{null, null_mut},
    sync::{
        atomic::{AtomicBool, AtomicU32, Ordering},
        mpsc::{sync_channel, SyncSender},
        Mutex, MutexGuard,
    },
    time::{Duration, Instant},
};
use windows_sys::Win32::{
    Foundation::{CloseHandle, GetLastError, HANDLE, LPARAM, LRESULT, SYSTEMTIME, WPARAM},
    System::{
        LibraryLoader::GetModuleHandleW,
        SystemInformation::GetLocalTime,
        Threading::{
            CreateEventW, GetCurrentThread, GetCurrentThreadId, OpenEventW, OpenProcess, SetEvent,
            SetThreadPriority, WaitForSingleObject, PROCESS_SYNCHRONIZE,
            THREAD_PRIORITY_TIME_CRITICAL,
        },
    },
    UI::{
        Input::KeyboardAndMouse::{
            GetAsyncKeyState, SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT,
            KEYEVENTF_KEYUP,
        },
        WindowsAndMessaging::{
            AllowSetForegroundWindow, CallNextHookEx, GetMessageW, KillTimer, PostThreadMessageW,
            SetTimer, SetWindowsHookExW, UnhookWindowsHookEx, ASFW_ANY, KBDLLHOOKSTRUCT, MSG,
            WH_KEYBOARD_LL, WM_QUIT, WM_TIMER,
        },
    },
};
const SHORTCUTS: [(&str, &str, &[&str]); 5] = [
    ("files", "key_files", &["files"]),
    ("shot", "key_shot", &["shot"]),
    ("record", "key_record", &["__recordkey"]),
    ("argus", "key_monitor", &["monitor"]),
    ("wm", "key_rescue", &["rescue"]),
];
/// Existence means a session owns the shortcuts. Signalling it ends that session.
const STOP: &str = r"Local\AchmageWing.Keys.Stop.v1";
/// Exists only after Windows accepted the hook. session.ps1 and Wing Check look for it.
fn ready_name(pid: u32) -> String {
    format!(r"Local\AchmageWing.Keys.Ready.{pid}")
}
/// Windows may drop a hook that takes longer than 300 ms, and tells nobody. One that was late is
/// installed again. Only then: the newest hook is the first to get a key, and a remote desktop or a
/// program that remaps keys has to come before Wing.
const LATE: Duration = Duration::from_millis(200);
const RENEW_MS: u32 = 1000;
static RENEW: AtomicBool = AtomicBool::new(false);

static ENABLED: AtomicU32 = AtomicU32::new(0);
static STATE: Mutex<Chords> = Mutex::new(Chords::new());
static QUEUE: Mutex<Option<SyncSender<u32>>> = Mutex::new(None);

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}
fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}
fn schedule_renewal(pending: &AtomicBool, start_timer: impl FnOnce() -> usize) {
    // A zero timer ID means there will be no WM_TIMER to clear the flag.
    if !pending.swap(true, Ordering::Relaxed) && start_timer() == 0 {
        pending.store(false, Ordering::Relaxed);
    }
}
unsafe extern "system" fn hook(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    let start = Instant::now();
    let answer = if code == 0 && take(&*(l as *const KBDLLHOOKSTRUCT)) {
        1
    } else {
        CallNextHookEx(null_mut(), code, w, l)
    };
    if start.elapsed() >= LATE {
        schedule_renewal(&RENEW, || SetTimer(null_mut(), 0, RENEW_MS, None));
    }
    answer
}
/// True when the key belongs to a Wing shortcut and must not reach another program.
fn take(k: &KBDLLHOOKSTRUCT) -> bool {
    let event = Event {
        vk: k.vkCode,
        flags: k.flags,
        time: k.time,
        extra: k.dwExtraInfo,
    };
    let held = |key: u32| unsafe { GetAsyncKeyState(key as i32) } < 0;
    // Release the lock first: announce() re-enters this hook on the same thread.
    let verdict = lock(&STATE).feed(event, ENABLED.load(Ordering::Relaxed), held);
    match verdict {
        Verdict::Pass => false,
        Verdict::Swallow => true,
        Verdict::Run(i) => {
            let queued = lock(&QUEUE).as_ref().is_some_and(|q| q.try_send(i).is_ok());
            if queued {
                announce();
            } else {
                lock(&STATE).give_back(k.vkCode);
            }
            queued
        }
    }
}
/// Without a key between them, Windows and the taskbar read a kept Win+E as a tap on Win and open
/// Start over the new window. 0xE8 is unassigned, so no program reacts to it. Sending it also gives
/// this process the right to bring a window to the front, which is passed on to the app.
fn announce() {
    let key = |flags| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: 0xe8,
                wScan: 0,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: OWN_KEY,
            },
        },
    };
    let keys = [key(0), key(KEYEVENTF_KEYUP)];
    unsafe {
        SendInput(2, keys.as_ptr(), std::mem::size_of::<INPUT>() as i32);
        AllowSetForegroundWindow(ASFW_ANY);
    }
}
fn launch(exe: &Path, home: &Path, i: u32) {
    let Some((name, _, args)) = SHORTCUTS.get(i as usize) else {
        return;
    };
    let started = Command::new(exe)
        .args(*args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags(0x08000000)
        .spawn();
    let home = home.to_owned();
    match started {
        Ok(mut child) => {
            std::thread::spawn(move || {
                if let Ok(result) = child.wait() {
                    if !result.success() {
                        note(&home, &format!("{name}: {result}. Run aw {}", args.join(" ")));
                    }
                }
            });
        }
        Err(e) => note(&home, &format!("{name}: {e}")),
    }
}
/// Failures only. Never what was typed.
fn note(home: &Path, text: &str) {
    let file = home.join("keys.log");
    if fs::metadata(&file).is_ok_and(|m| m.len() > 64 * 1024) {
        let _ = fs::remove_file(&file);
    }
    let mut t: SYSTEMTIME = unsafe { std::mem::zeroed() };
    unsafe { GetLocalTime(&mut t) };
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(file) {
        let _ = writeln!(
            f,
            "{:04}-{:02}-{:02} {:02}:{:02}:{:02} {text}",
            t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond
        );
    }
}
pub fn stop() -> Result<(), String> {
    unsafe {
        let h = OpenEventW(2, 0, wide(STOP).as_ptr());
        if h.is_null() {
            if GetLastError() == 2 {
                return Ok(());
            }
            return Err("Cannot open the Wing shortcut session".into());
        }
        let ok = SetEvent(h);
        CloseHandle(h);
        if ok == 0 {
            return Err("Cannot stop shortcuts".into());
        }
        for _ in 0..40 {
            let check = OpenEventW(2, 0, wide(STOP).as_ptr());
            if check.is_null() {
                return Ok(());
            }
            CloseHandle(check);
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
        Err("Shortcut session has not stopped yet".into())
    }
}
unsafe fn install() -> *mut std::ffi::c_void {
    SetWindowsHookExW(WH_KEYBOARD_LL, Some(hook), GetModuleHandleW(null()), 0)
}
/// Pump messages until the thread is told to quit. The hook runs inside GetMessageW.
unsafe fn serve(mut handle: *mut std::ffi::c_void) {
    let mut m: MSG = std::mem::zeroed();
    while GetMessageW(&mut m, null_mut(), 0, 0) > 0 {
        if m.message == WM_TIMER {
            // Do not reorder Wing and the taskbar in the middle of a capture chord.
            // The timer stays active and retries once the modifiers have been released.
            if [0x5b, 0x5c, 0x10].iter().any(|&key| GetAsyncKeyState(key) < 0) {
                continue;
            }
            let next = install();
            if !next.is_null() {
                KillTimer(null_mut(), m.wParam);
                RENEW.store(false, Ordering::Relaxed);
                UnhookWindowsHookEx(handle);
                handle = next;
            }
        }
    }
    UnhookWindowsHookEx(handle);
}
pub fn run(cfg: &Options) -> Result<(), String> {
    let mut flags = 0;
    for (i, (feature, option, _)) in SHORTCUTS.iter().enumerate() {
        if on(cfg, feature) && on(cfg, option) {
            flags |= 1 << i;
        }
    }
    let exe = env::current_exe().map_err(|e| e.to_string())?;
    let home = data()?;
    unsafe {
        let e = CreateEventW(null(), 1, 0, wide(STOP).as_ptr());
        if e.is_null() {
            return Err("Cannot initialize shortcuts".into());
        }
        if GetLastError() == 183 {
            CloseHandle(e);
            return Ok(());
        }
        ENABLED.store(flags, Ordering::Relaxed);
        let (tx, rx) = sync_channel(16);
        *lock(&QUEUE) = Some(tx);
        let log = home.clone();
        std::thread::spawn(move || {
            for i in rx {
                launch(&exe, &home, i);
            }
        });
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
        let h = install();
        if h.is_null() {
            let code = GetLastError();
            note(&log, &format!("Windows rejected the shortcut hook ({code})"));
            CloseHandle(e);
            return Err("Windows rejected the Wing shortcut handler".into());
        }
        let ready = CreateEventW(null(), 1, 1, wide(&ready_name(std::process::id())).as_ptr());
        if ready.is_null() {
            UnhookWindowsHookEx(h);
            CloseHandle(e);
            return Err("Cannot publish shortcut readiness".into());
        }
        let watched = cfg.clone();
        std::thread::spawn(move || {
            // Every new window in the session is reported here. Keep that away from the hook.
            let _handoff = super::handoff::listen(&watched);
            let mut m: MSG = std::mem::zeroed();
            while GetMessageW(&mut m, null_mut(), 0, 0) > 0 {}
        });
        super::health::watch();
        let tid = GetCurrentThreadId();
        let token = e as usize;
        std::thread::spawn(move || {
            WaitForSingleObject(token as HANDLE, u32::MAX);
            PostThreadMessageW(tid, WM_QUIT, 0, 0);
        });
        serve(h);
        CloseHandle(ready);
        CloseHandle(e);
    }
    Ok(())
}
fn retry_allowed(history: &mut Vec<std::time::Instant>, now: std::time::Instant) -> bool {
    history.retain(|then| now.saturating_duration_since(*then).as_secs() < 600);
    if history.len() >= 3 {return false}
    history.push(now);
    true
}
// Monitor just Wing's own published session. Never open a target for modification.
// An explicit off, upgrade or uninstall withdraws the ticket before stopping anything.
pub fn guard(home: &std::path::Path, root: &std::path::Path) -> Result<(), String> {
    let state = home.join("session-active.json");
    let stop_name = wide(r"Local\AchmageWing.Guard.Stop.v1");
    let stop = unsafe { CreateEventW(null(), 1, 0, stop_name.as_ptr()) };
    if stop.is_null() { return Err("Session monitor unavailable".into()) }
    if unsafe { GetLastError() } == 183 { unsafe { CloseHandle(stop); } return Ok(()) }
    let mut retries = Vec::new();
    let mut previous = String::new();
    let mut watched = Vec::<HANDLE>::new();
    let mut incomplete = false;
    let mut child: Option<std::process::Child> = None;
    while unsafe { WaitForSingleObject(stop, 8000) } == 258 {
        if let Some(ref mut c) = child {
            if let Ok(None) = c.try_wait() { continue }
            child = None;
        }
        let Ok(raw) = fs::read_to_string(&state) else { break };
        if raw != previous {
            let Ok(plan) = serde_json::from_str::<serde_json::Value>(&raw) else {break};
            let Some(pids) = plan["pids"].as_array() else {break};
            if pids.len()>8 {break}
            for handle in watched.drain(..) { unsafe { CloseHandle(handle); } }
            incomplete = plan["retry"].as_bool().unwrap_or(false);
            for id in pids {
                if let Some(pid) = id.as_u64().and_then(|p| u32::try_from(p).ok()) {
                    let h = unsafe { OpenProcess(PROCESS_SYNCHRONIZE, 0, pid) };
                    if h.is_null() {incomplete=true} else {watched.push(h)}
                }
            }
            previous=raw;
        }
        if (incomplete || watched.iter().any(|h| unsafe { WaitForSingleObject(*h,0) } != 258))
            && retry_allowed(&mut retries, Instant::now()) {
            child=Command::new(root.join("aw.exe")).arg("heal")
                .creation_flags(0x08000000).spawn().ok();
        }
    }
    for h in watched { unsafe { CloseHandle(h); } }
    unsafe { CloseHandle(stop); }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc::channel;
    const TYPED: usize = 0x7e57;
    static SEEN: Mutex<Vec<(u32, bool)>> = Mutex::new(Vec::new());
    /// Stands in for the taskbar, Windows or another tool. Keeps E from the desktop.
    unsafe extern "system" fn next_program(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
        if code == 0 {
            let k = &*(l as *const KBDLLHOOKSTRUCT);
            if matches!(k.dwExtraInfo, TYPED | OWN_KEY) {
                lock(&SEEN).push((k.vkCode, k.flags & 0x80 != 0));
                if k.vkCode == 0x45 {
                    return 1;
                }
            }
        }
        CallNextHookEx(null_mut(), code, w, l)
    }
    static SLOW: AtomicBool = AtomicBool::new(false);
    unsafe extern "system" fn slow_program(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
        if SLOW.load(Ordering::Relaxed) {
            std::thread::sleep(Duration::from_millis(450));
        }
        CallNextHookEx(null_mut(), code, w, l)
    }
    /// The live tests share the desktop, the queue and the hook.
    static LIVE: Mutex<()> = Mutex::new(());
    fn on_thread(start: unsafe fn() -> *mut std::ffi::c_void) -> (u32, std::thread::JoinHandle<()>) {
        let (tx, rx) = channel();
        let thread = std::thread::spawn(move || unsafe {
            let h = start();
            tx.send((!h.is_null()).then(|| GetCurrentThreadId())).unwrap();
            serve(h);
        });
        (rx.recv().unwrap().expect("Windows rejected a test hook"), thread)
    }
    fn stop_hooks(hooks: impl IntoIterator<Item = (u32, std::thread::JoinHandle<()>)>) {
        for (id, thread) in hooks {
            assert_ne!(unsafe { PostThreadMessageW(id, WM_QUIT, 0, 0) }, 0);
            thread.join().unwrap();
        }
    }
    fn types(keys: &[(u16, bool)]) {
        for (vk, up) in keys {
            let input = INPUT {
                r#type: INPUT_KEYBOARD,
                Anonymous: INPUT_0 {
                    ki: KEYBDINPUT {
                        wVk: *vk,
                        wScan: 0,
                        dwFlags: if *up { KEYEVENTF_KEYUP } else { 0 },
                        time: 0,
                        dwExtraInfo: TYPED,
                    },
                },
            };
            assert_eq!(unsafe { SendInput(1, &input, std::mem::size_of::<INPUT>() as i32) }, 1);
            std::thread::sleep(Duration::from_millis(25));
        }
    }
    #[test]
    fn failed_renewal_timer_allows_another_attempt() {
        let pending = AtomicBool::new(false);
        schedule_renewal(&pending, || 0);
        assert!(!pending.load(Ordering::Relaxed));
        schedule_renewal(&pending, || 7);
        assert!(pending.load(Ordering::Relaxed));
        schedule_renewal(&pending, || panic!("a renewal is already pending"));
    }
    #[test]
    fn record_shortcut_uses_the_toggle_without_changing_the_start_command() {
        assert_eq!(SHORTCUTS[1], ("shot", "key_shot", &["shot"][..]));
        assert_eq!(SHORTCUTS[2], ("record", "key_record", &["__recordkey"][..]));
    }
    #[test]
    fn bounded_session_retry() {
        let now = std::time::Instant::now();
        let mut r = Vec::new();
        for _ in 0..3 {
            assert!(retry_allowed(&mut r, now));
        }
        assert!(!retry_allowed(&mut r, now));
        assert!(retry_allowed(&mut r, now + std::time::Duration::from_secs(600)));
    }
    /// cargo test --bin aw live_ -- --ignored
    #[test]
    #[ignore = "types Win+E on the live desktop, which the test then holds back"]
    fn live_a_kept_win_chord_never_looks_like_a_tap_on_win() {
        let _alone = lock(&LIVE);
        lock(&SEEN).clear();
        let behind = on_thread(|| unsafe {
            SetWindowsHookExW(WH_KEYBOARD_LL, Some(next_program), GetModuleHandleW(null()), 0)
        });
        let ours = on_thread(install);
        let (tx, rx) = sync_channel(4);
        *lock(&QUEUE) = Some(tx);
        ENABLED.store(1, Ordering::Relaxed);
        types(&[(0x5b, false), (0x45, false), (0x45, false), (0x45, true), (0x5b, true)]);
        stop_hooks([ours, behind]);
        assert_eq!(rx.try_iter().collect::<Vec<_>>(), [0], "one press, one launch");
        let seen = lock(&SEEN).clone();
        assert_eq!(seen.first(), Some(&(0x5b, false)));
        assert_eq!(seen.last(), Some(&(0x5b, true)));
        assert!(!seen.iter().any(|(vk, _)| *vk == 0x45), "E leaked: {seen:x?}");
        assert!(seen.contains(&(0xe8, false)), "looks like a bare Win tap: {seen:x?}");
    }
    #[test]
    #[ignore = "slows the live keyboard down for a moment and types Win+E, which the test holds back"]
    fn live_only_a_late_answer_moves_the_hook_to_the_front() {
        let _alone = lock(&LIVE);
        lock(&SEEN).clear();
        let older = on_thread(|| unsafe {
            SetWindowsHookExW(WH_KEYBOARD_LL, Some(slow_program), GetModuleHandleW(null()), 0)
        });
        let ours = on_thread(install);
        // Newer, so it gets every key first. It keeps E for itself until ours is installed again.
        let newer = on_thread(|| unsafe {
            SetWindowsHookExW(WH_KEYBOARD_LL, Some(next_program), GetModuleHandleW(null()), 0)
        });
        let (tx, rx) = sync_channel(4);
        *lock(&QUEUE) = Some(tx);
        ENABLED.store(1, Ordering::Relaxed);
        // The unassigned key keeps the Start menu closed when Windows sees no E.
        let win_e = [
            (0x5b, false),
            (0xe8, false),
            (0xe8, true),
            (0x45, false),
            (0x45, true),
            (0x5b, true),
        ];
        types(&win_e);
        let before = rx.try_iter().count();
        SLOW.store(true, Ordering::Relaxed);
        types(&[(0xe8, false), (0xe8, true)]);
        SLOW.store(false, Ordering::Relaxed);
        std::thread::sleep(Duration::from_millis(1500));
        types(&win_e);
        stop_hooks([older, ours, newer]);
        assert_eq!((before, rx.try_iter().collect::<Vec<_>>()), (0, vec![0]));
    }
}
