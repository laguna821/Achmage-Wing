//! Session-only shortcuts. Never collect input text. The hook just posts a small command ID.
use super::*;
use std::{
    ffi::c_void,
    ptr::null_mut,
    sync::atomic::{AtomicU32, Ordering},
};
type Handle = *mut c_void;
#[repr(C)]
#[derive(Default)]
struct Msg {
    hwnd: isize,
    message: u32,
    wparam: usize,
    lparam: isize,
    time: u32,
    x: i32,
    y: i32,
    private: u32,
}
#[repr(C)]
struct Key {
    vk: u32,
    scan: u32,
    flags: u32,
    time: u32,
    extra: usize,
}
#[link(name = "user32")]
extern "system" {
    fn GetAsyncKeyState(v: i32) -> i16;
    fn GetMessageW(m: *mut Msg, h: Handle, min: u32, max: u32) -> i32;
    fn PostThreadMessageW(id: u32, m: u32, w: usize, l: isize) -> i32;
    fn SetWindowsHookExW(
        kind: i32,
        cb: unsafe extern "system" fn(i32, usize, isize) -> isize,
        module: Handle,
        thread: u32,
    ) -> Handle;
    fn CallNextHookEx(h: Handle, c: i32, w: usize, l: isize) -> isize;
    fn UnhookWindowsHookEx(h: Handle) -> i32;
}
#[link(name = "kernel32")]
extern "system" {
    fn GetModuleHandleW(s: *const u16) -> Handle;
    fn GetCurrentThreadId() -> u32;
    fn CreateEventW(sec: Handle, manual: i32, value: i32, name: *const u16) -> Handle;
    fn OpenEventW(access: u32, inherit: i32, name: *const u16) -> Handle;
    fn SetEvent(h: Handle) -> i32;
    fn CloseHandle(h: Handle) -> i32;
    fn WaitForSingleObject(h: Handle, timeout: u32) -> u32;
    fn GetLastError() -> u32;
    fn OpenProcess(access: u32, inherit: i32, pid: u32) -> Handle;
}
static THREAD: AtomicU32 = AtomicU32::new(0);
static FLAGS: AtomicU32 = AtomicU32::new(0);
static DOWN: AtomicU32 = AtomicU32::new(0);
const ACTION: u32 = 0x8001;
const CHORDS: [(&str, &str, &[&str]); 5] = [
    ("files", "key_files", &["files"]),
    ("shot", "key_shot", &["shot"]),
    ("record", "key_record", &["rec", "start"]),
    ("argus", "key_monitor", &["monitor"]),
    ("wm", "key_rescue", &["rescue"]),
];
fn event() -> Vec<u16> {
    r"Local\AchmageWing.Keys.Stop.v1"
        .encode_utf16()
        .chain([0])
        .collect()
}
fn chord(key: u32, win: bool, shift: bool, ctrl: bool, alt: bool) -> Option<u32> {
    match (key, win, shift, ctrl, alt) {
        (0x45, true, false, false, false) => Some(0),
        (0x53, true, true, false, false) => Some(1),
        (0x52, true, true, false, false) => Some(2),
        (0x1b, false, true, true, false) => Some(3),
        (0x1b, true, false, true, false) => Some(4),
        _ => None,
    }
}
unsafe extern "system" fn hook(code: i32, w: usize, l: isize) -> isize {
    if code == 0 {
        let k = &*(l as *const Key);
        if k.flags & 0x10 == 0 && matches!(k.vk, 0x45 | 0x53 | 0x52 | 0x1b) {
            let mask = match k.vk {
                0x45 => 1,
                0x53 => 2,
                0x52 => 4,
                _ => 8,
            };
            if matches!(w, 0x101 | 0x105) {
                if DOWN.fetch_and(!mask, Ordering::Relaxed) & mask != 0 {
                    return 1;
                }
            } else if matches!(w, 0x100 | 0x104) {
                if DOWN.load(Ordering::Relaxed) & mask != 0 {
                    return 1;
                }
                let pressed = |key| GetAsyncKeyState(key) < 0;
                if let Some(i) = chord(
                    k.vk,
                    pressed(0x5b) || pressed(0x5c),
                    pressed(0x10),
                    pressed(0x11),
                    pressed(0x12),
                ) {
                    if FLAGS.load(Ordering::Relaxed) & (1 << i) != 0
                        && PostThreadMessageW(THREAD.load(Ordering::Relaxed), ACTION, i as usize, 0)
                            != 0
                    {
                        DOWN.fetch_or(mask, Ordering::Relaxed);
                        return 1;
                    }
                }
            }
        }
    }
    CallNextHookEx(null_mut(), code, w, l)
}
pub fn stop() -> Result<(), String> {
    unsafe {
        let h = OpenEventW(2, 0, event().as_ptr());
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
            let check = OpenEventW(2, 0, event().as_ptr());
            if check.is_null() {
                return Ok(());
            }
            CloseHandle(check);
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
        Err("Shortcut session has not stopped yet".into())
    }
}
pub fn run(cfg: &Options) -> Result<(), String> {
    let mut flags = 0;
    for (i, (feature, option, _)) in CHORDS.iter().enumerate() {
        if on(cfg, feature) && on(cfg, option) {
            flags |= 1 << i;
        }
    }

    let exe = env::current_exe().map_err(|e| e.to_string())?;
    unsafe {
        let e = CreateEventW(null_mut(), 1, 0, event().as_ptr());
        if e.is_null() {
            return Err("Cannot initialize shortcuts".into());
        }
        if GetLastError() == 183 {
            CloseHandle(e);
            return Ok(());
        }
        let tid = GetCurrentThreadId();
        THREAD.store(tid, Ordering::Relaxed);
        FLAGS.store(flags, Ordering::Relaxed);
        let h = SetWindowsHookExW(13, hook, GetModuleHandleW(std::ptr::null()), 0);
        if h.is_null() {
            CloseHandle(e);
            return Err("Windows rejected the Wing shortcut handler".into());
        }
        // Only advertise a working hook after the input thread has a message queue.
        let mut first = Msg::default();
        PeekMessageW(&mut first, null_mut(), 0, 0, 0);
        let ready = CreateEventW(null_mut(), 1, 1, wide(&format!("Local\\AchmageWing.Keys.Ready.{}",std::process::id())).as_ptr());
        if ready.is_null() {
            UnhookWindowsHookEx(h);
            CloseHandle(e);
            return Err("Cannot publish shortcut readiness".into());
        }
        let _handoff = super::handoff::listen(cfg);
        super::health::watch();
        let token = e as usize;
        std::thread::spawn(move || {
            WaitForSingleObject(token as Handle, u32::MAX);
            PostThreadMessageW(tid, 0x12, 0, 0);
        });
        let mut m = Msg::default();
        while GetMessageW(&mut m, null_mut(), 0, 0) > 0 {
            if m.message == ACTION {
                if let Some((_, _, args)) = CHORDS.get(m.wparam) {
                    if Command::new(&exe)
                        .args(*args)
                        .creation_flags(0x08000000)
                        .spawn().is_err() {
                        eprintln!("Wing shortcut launch failed ({})", m.wparam);
                    }
                }
            }
        }
        CloseHandle(ready);
        UnhookWindowsHookEx(h);
        CloseHandle(e);
    }
    Ok(())
}
#[link(name = "user32")]
extern "system" {
    fn PeekMessageW(msg: *mut Msg, window: Handle, low: u32, high: u32, remove: u32) -> i32;
}
fn wide(s: &str) -> Vec<u16> { s.encode_utf16().chain([0]).collect() }

fn retry_allowed(history: &mut Vec<std::time::Instant>, now: std::time::Instant) -> bool {
    history.retain(|then| now.saturating_duration_since(*then).as_secs() < 600);
    if history.len() >= 3 {return false}
    history.push(now);
    true
}
// Monitor just Wing's own published session. Never open a target for modification.
// An explicit off, upgrade or uninstall withdraws the ticket before stopping anything.
pub fn guard(home: &std::path::Path, root: &std::path::Path) -> Result<(), String> {
    use std::time::Instant;
    let state = home.join("session-active.json");
    let stop_name = wide(r"Local\AchmageWing.Guard.Stop.v1");
    let stop = unsafe { CreateEventW(null_mut(), 1, 0, stop_name.as_ptr()) };
    if stop.is_null() { return Err("Session monitor unavailable".into()) }
    if unsafe { GetLastError() } == 183 { unsafe { CloseHandle(stop); } return Ok(()) }
    let mut retries = Vec::new();
    let mut previous = String::new();
    let mut watched = Vec::<Handle>::new();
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
                    let h = unsafe { OpenProcess(0x00100000, 0, pid) };
                    if h.is_null() {incomplete=true} else {watched.push(h)}
                }
            }
            previous=raw;
        }
        if (incomplete || watched.iter().any(|h| unsafe { WaitForSingleObject(*h,0) } != 258))
            && retry_allowed(&mut retries, Instant::now()) {
            child=Command::new(root.join("aw.exe")).arg("heal").current_dir(root)
                .creation_flags(0x08000000).spawn().ok();
        }
    }
    for h in watched { unsafe { CloseHandle(h); } }
    unsafe { CloseHandle(stop); }
    Ok(())
}
#[test]
fn bounded_session_retry() {
    let now = std::time::Instant::now();
    let mut r=Vec::new();
    for _ in 0..3 { assert!(retry_allowed(&mut r,now)); }
    assert!(!retry_allowed(&mut r,now));
    assert!(retry_allowed(&mut r,now + std::time::Duration::from_secs(600)));
}
#[test]
fn exact_chords() {
    assert_eq!(chord(0x45, true, false, false, false), Some(0));
    assert_eq!(chord(0x45, false, false, false, false), None);
    assert_eq!(chord(0x53, true, true, false, false), Some(1));
    assert_eq!(chord(0x52, true, true, false, false), Some(2));
    assert_eq!(chord(0x1b, false, true, true, false), Some(3));
    assert_eq!(chord(0x1b, true, false, true, false), Some(4));
    assert_eq!(chord(0x1b, false, true, true, true), None);
}
