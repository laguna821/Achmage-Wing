//! Only a newly created file-browser window is eligible. Never close an Explorer process.
use super::*;
use windows_sys::Win32::Foundation::HWND;
use windows_sys::Win32::UI::WindowsAndMessaging::*;
type Hook = *mut std::ffi::c_void;
#[link(name = "user32")]
extern "system" {
    fn SetWinEventHook(
        lo: u32,
        hi: u32,
        dll: Hook,
        callback: unsafe extern "system" fn(Hook, u32, HWND, i32, i32, u32, u32),
        pid: u32,
        tid: u32,
        flags: u32,
    ) -> Hook;
    fn UnhookWinEvent(h: Hook) -> i32;
}
unsafe extern "system" fn created(
    _: Hook,
    _: u32,
    w: HWND,
    object: i32,
    child: i32,
    _: u32,
    _: u32,
) {
    if object != 0 || child != 0 || w.is_null() {
        return;
    }
    let mut class = [0u16; 64];
    let n = GetClassNameW(w, class.as_mut_ptr(), 64);
    if n <= 0
        || !matches!(
            String::from_utf16_lossy(&class[..n as usize]).as_str(),
            "CabinetWClass" | "ExploreWClass"
        )
    {
        return;
    }
    let mut pid = 0;
    GetWindowThreadProcessId(w, &mut pid);
    if pid == 0 || w == GetShellWindow() {
        return;
    }
    let handle = w as usize;
    let _ = std::thread::Builder::new()
        .name("wing-handoff".into())
        .spawn(move || {
            let Ok(exe) = env::current_exe() else { return };
            let Some(dir) = exe.parent() else { return };
            let Some(system) = env::var_os("SystemRoot") else {
                return;
            };
            let _ = Command::new(
                PathBuf::from(system).join(r"System32\WindowsPowerShell\v1.0\powershell.exe"),
            )
            .args([
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "RemoteSigned",
                "-STA",
                "-File",
            ])
            .arg(dir.join("handoff.ps1"))
            .arg(handle.to_string())
            .arg(pid.to_string())
            .creation_flags(0x08000000)
            .status();
        });
}
pub struct Watch(Hook);
impl Drop for Watch {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                UnhookWinEvent(self.0);
            }
        }
    }
}
pub fn listen(cfg: &Options) -> Watch {
    // EVENT_OBJECT_CREATE, out of context, skip our process. No injection or content capture.
    Watch(if on(cfg, "files") && on(cfg, "associations") {
        unsafe { SetWinEventHook(0x8000, 0x8000, std::ptr::null_mut(), created, 0, 0, 2) }
    } else {
        std::ptr::null_mut()
    })
}
