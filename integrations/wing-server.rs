//! Local-only, bounded, request/reply bridge for Wing clients. Runs in the single index owner.
use std::{
    fs::File,
    io::{Read, Write},
    os::windows::io::FromRawHandle,
    time::{Duration, Instant},
};
type H = *mut std::ffi::c_void;
#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateNamedPipeW(
        name: *const u16,
        open: u32,
        mode: u32,
        max: u32,
        out: u32,
        input: u32,
        timeout: u32,
        security: *const u8,
    ) -> H;
    fn ConnectNamedPipe(h: H, ov: *mut u8) -> i32;
    fn GetNamedPipeClientProcessId(h: H, pid: *mut u32) -> i32;
    fn PeekNamedPipe(
        h: H,
        buf: *mut u8,
        size: u32,
        read: *mut u32,
        avail: *mut u32,
        left: *mut u32,
    ) -> i32;
    fn OpenProcess(access: u32, inherit: i32, pid: u32) -> H;
    fn QueryFullProcessImageNameW(h: H, flags: u32, path: *mut u16, len: *mut u32) -> i32;
    fn CloseHandle(h: H) -> i32;
    fn ProcessIdToSessionId(pid: u32, s: *mut u32) -> i32;
}
fn trusted(h: H, root: &std::path::Path) -> bool {
    let (mut pid, mut session) = (0, 0);
    let mut path = vec![0u16; 32768];
    let mut len = path.len() as u32;
    unsafe {
        if GetNamedPipeClientProcessId(h, &mut pid) == 0
            || ProcessIdToSessionId(pid, &mut session) == 0
            || session != rf_win::single_instance::session_id()
        {
            return false;
        }
        let p = OpenProcess(0x1000, 0, pid);
        if p.is_null() {
            return false;
        }
        let ok = QueryFullProcessImageNameW(p, 0, path.as_mut_ptr(), &mut len) != 0;
        CloseHandle(p);
        ok && root
            .join("aw.exe")
            .to_string_lossy()
            .eq_ignore_ascii_case(&String::from_utf16_lossy(&path[..len as usize]))
    }
}
static CURRENT: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());
static UNTIL: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
fn clock()->u64{std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_secs()}
pub fn checking()->bool{UNTIL.load(std::sync::atomic::Ordering::Relaxed)>clock()}
pub fn current(place:&rf_core::Location, selected:Vec<std::path::PathBuf>){
    let mut value=format!("ready\n{}\n",rf_win::wing_open::place_name(place));
    if let [item]=selected.as_slice(){value.push_str(&item.to_string_lossy());value.push('\n');}
    if let Ok(mut c)=CURRENT.lock(){*c=value;}
}
fn reply(q: &str) -> String {
    use crate::quick_search::{Target, search_files};
    crate::search_pipe::touch();
    if q=="::wing-arm-view" {
        if let Ok(mut c)=CURRENT.lock(){c.clear();}
        UNTIL.store(clock()+15,std::sync::atomic::Ordering::Relaxed);
        return "ready\n".to_owned()
    }
    if q=="::wing-current-view" {
        return CURRENT.lock().ok().filter(|c|!c.is_empty()&&checking()).map(|c|c.clone()).unwrap_or_else(||"ready\n".to_owned());
    }
    crate::settings::wing_need_index();
    let status = rf_win::indexer::status();
    let ready = status
        .iter()
        .filter(|(_, s, _, _)| *s == rf_win::indexer::State::Ready)
        .count();
    let mut result = if ready == 0 {
        "building\n"
    } else if ready < status.len() {
        "partial\n"
    } else {
        "ready\n"
    }
    .to_owned();
    if q.is_empty() {
        return result;
    }
    let found = search_files(q, true);
    for i in found.items.into_iter().take(48) {
        if let Target::Path { path, dir } = i.target {
            let p = path.to_string_lossy();
            if p.contains(['\t', '\n', '\r']) || p.len() + result.len() > 60000 {
                continue;
            }
            result.push_str(if dir { "d\t" } else { "f\t" });
            result.push_str(&p);
            result.push('\n');
        }
    }
    result
}
pub fn serve(tx: futures::channel::mpsc::UnboundedSender<String>) {
    let Ok(exe) = std::env::current_exe() else {
        return;
    };
    let Some(root) = exe.parent().and_then(|p| p.parent()).map(|x| x.to_owned()) else {
        return;
    };
    if std::env::var("RUSTYFILES_INSTANCE").as_deref() != Ok("AchmageWing")
        || std::env::var_os("WING_DATA").is_none()
    {
        return;
    }
    let name = format!(
        r"\\.\pipe\Achmage.Wing.Search.1.{}",
        rf_win::single_instance::session_id()
    )
    .encode_utf16()
    .chain([0])
    .collect::<Vec<_>>();
    let _ = std::thread::Builder::new()
        .name("wing-search".into())
        .spawn(move || {
            loop {
                let h = unsafe {
                    CreateNamedPipeW(
                        name.as_ptr(),
                        0x80003,
                        8,
                        1,
                        65536,
                        8192,
                        500,
                        std::ptr::null(),
                    )
                };
                if h as isize == -1 {
                    break;
                }
                let mut file = unsafe { File::from_raw_handle(h) };
                if unsafe { ConnectNamedPipe(h, std::ptr::null_mut()) } == 0
                    && std::io::Error::last_os_error().raw_os_error() != Some(535)
                {
                    continue;
                }
                if !trusted(h, &root) {
                    continue;
                }
                let until = Instant::now() + Duration::from_millis(300);
                let mut buf = [0u8; 4096];
                while Instant::now() < until {
                    let mut size = 0;
                    if unsafe {
                        PeekNamedPipe(
                            h,
                            std::ptr::null_mut(),
                            0,
                            std::ptr::null_mut(),
                            &mut size,
                            std::ptr::null_mut(),
                        )
                    } == 0
                        || size > 4096
                    {
                        break;
                    }
                    if size == 0 {
                        std::thread::sleep(Duration::from_millis(2));
                        continue;
                    }
                    if file.read_exact(&mut buf[..size as usize]).is_err() {
                        break;
                    }
                    if let Ok(q) = std::str::from_utf8(&buf[..size as usize])
                        && let Some(q) = q.strip_suffix('\n')
                        && !q.chars().any(char::is_control)
                    {
                        if q == "::wing-retire-idle" {
                            let _ = file.write_all(b"ready\n");
                            let _ = tx.unbounded_send("\x01wing-idle-only".into());
                        } else {
                            let _ = file.write_all(reply(q).as_bytes());
                        }
                    }
                    break;
                }
            }
        });
}
