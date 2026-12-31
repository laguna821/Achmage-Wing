//! Wing has a single name index per user session. This CLI never reads document contents.
use super::*;
use std::{
    io::{Read, Write},
    os::windows::{fs::OpenOptionsExt, io::AsRawHandle},
    time::{Duration, Instant},
};
#[link(name = "kernel32")]
extern "system" {
    fn GetStdHandle(kind: u32) -> *mut std::ffi::c_void;
    fn SetHandleInformation(handle: *mut std::ffi::c_void, mask: u32, flags: u32) -> i32;
    fn ProcessIdToSessionId(pid: u32, session: *mut u32) -> i32;
    fn GetNamedPipeServerProcessId(h: *mut std::ffi::c_void, pid: *mut u32) -> i32;
    fn PeekNamedPipe(
        h: *mut std::ffi::c_void,
        buf: *mut u8,
        len: u32,
        read: *mut u32,
        avail: *mut u32,
        left: *mut u32,
    ) -> i32;
    fn OpenProcess(access: u32, inherit: i32, pid: u32) -> *mut std::ffi::c_void;
    fn QueryFullProcessImageNameW(
        h: *mut std::ffi::c_void,
        flags: u32,
        path: *mut u16,
        len: *mut u32,
    ) -> i32;
    fn CloseHandle(h: *mut std::ffi::c_void) -> i32;
}
// A redirected stdout/stderr on aw can still be inheritable even when
// Command supplies NUL to the child. Do not keep a caller's pipes alive for
// the entire index lifetime. Only change inheritance in this short-lived CLI.
pub fn detach_output() {
    for kind in [-10i32, -11, -12] {
        unsafe {
            let handle = GetStdHandle(kind as u32);
            if !handle.is_null() && handle as isize != -1 {
                let _ = SetHandleInformation(handle, 1, 0);
            }
        }
    }
}
pub fn environment(cmd: &mut Command, home: &Path, cfg: &Options) {
    cmd.env("RUSTYFILES_CONFIG_DIR", home.join("files"))
        .env("RUSTYFILES_INSTANCE", "AchmageWing")
        .env("RUSTYFILES_INDEX", "1")
        .env("WING_DATA", home)
        .env("WING_POWER", crate::power::mode(home))
        .env(
            "WING_NAME_INDEX",
            if on(cfg, "name_index") { "1" } else { "0" },
        )
        .env_remove("RUSTYFILES_MULTI_INSTANCE")
        .env_remove("RUSTYFILES_NO_INDEX")
        .env_remove("RUSTYFILES_INDEX_ROOTS");
}
fn matches_image(h: *mut std::ffi::c_void, exe: &Path) -> bool {
    let mut pid = 0;
    let mut path = vec![0u16; 32768];
    let mut len = path.len() as u32;
    unsafe {
        if GetNamedPipeServerProcessId(h, &mut pid) == 0 {
            return false;
        }
        let proc = OpenProcess(0x1000, 0, pid);
        if proc.is_null() {
            return false;
        }
        let ok = QueryFullProcessImageNameW(proc, 0, path.as_mut_ptr(), &mut len) != 0;
        CloseHandle(proc);
        ok && exe
            .to_string_lossy()
            .eq_ignore_ascii_case(&String::from_utf16_lossy(&path[..len as usize]))
    }
}
pub fn ask(root: &Path, home: &Path, cfg: &Options, q: &str) -> Result<String, String> {
    if !on(cfg, "files") || !on(cfg, "name_index") {
        return Err("Wing file index is disabled".into());
    }
    if q.len() > 4000 || q.chars().any(char::is_control) {
        return Err("Invalid search".into());
    }
    let exe = root.join("files").join("rustyfiles.exe");
    let mut session = 0;
    if unsafe { ProcessIdToSessionId(std::process::id(), &mut session) } == 0 {
        return Err("Session unavailable".into());
    }
    let path = format!(r"\\.\pipe\Achmage.Wing.Search.1.{session}");
    let end = Instant::now() + Duration::from_secs(9);
    let mut started = false;
    let mut partial = None;
    while Instant::now() < end {
        // Identification only; the file manager cannot impersonate its client.
        let mut file = match fs::OpenOptions::new()
            .read(true)
            .write(true)
            .security_qos_flags(0x10000)
            .open(&path)
        {
            Ok(file) => file,
            Err(e) => {
                if q == "::wing-retire-idle" && e.raw_os_error() == Some(2) {
                    return Ok("absent\n".to_owned());
                }
                if !started && e.raw_os_error() == Some(2) {
                    detach_output();
                    let mut cmd = Command::new(&exe);
                    environment(&mut cmd, home, cfg);
                    crate::place::at_home(&mut cmd)
                        .arg("--no-window")
                        .stdin(std::process::Stdio::null())
                        .stdout(std::process::Stdio::null())
                        .stderr(std::process::Stdio::null())
                        .creation_flags(0x08000000)
                        .spawn()
                        .map_err(|e| e.to_string())?;
                    started = true;
                }
                std::thread::sleep(Duration::from_millis(45));
                continue;
            }
        };
        if !matches_image(file.as_raw_handle(), &exe) {
            return Err("Unexpected Wing search server".into());
        }
        file.write_all(format!("{q}\n").as_bytes())
            .map_err(|e| e.to_string())?;
        let mut text = String::new();
        while Instant::now() < end {
            let mut available = 0;
            if unsafe {
                PeekNamedPipe(
                    file.as_raw_handle(),
                    std::ptr::null_mut(),
                    0,
                    std::ptr::null_mut(),
                    &mut available,
                    std::ptr::null_mut(),
                )
            } == 0
            {
                break;
            }
            if available > 0 && available <= 65536 {
                let mut bytes = vec![0u8; available as usize];
                file.read_exact(&mut bytes).map_err(|e| e.to_string())?;
                text = String::from_utf8(bytes).map_err(|e| e.to_string())?;
                break;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        drop(file);
        if text.starts_with("ready\n") || text.starts_with("partial\n") {
            return Ok(text);
        }
        if text.starts_with("building\n") {
            partial = Some(text)
        }
        std::thread::sleep(Duration::from_millis(170));
    }
    partial.ok_or_else(|| "RustyFiles did not answer".to_string())
}
