//! Only read global process counts. Never persist kernel pointers or touch another program's handles.
use std::{
    collections::{HashMap, HashSet},
    io,
    mem::size_of,
    ptr::{null, null_mut},
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use windows_sys::Win32::{
    Foundation::*,
    System::{Services::*, WindowsProgramming::SYSTEM_PROCESS_INFORMATION},
};
pub const BROKER: &str = "AchmageWingMaintenance";
pub const POLICY: &str = r"SOFTWARE\Achmage\Wing\Maintenance";
pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}
pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}
pub type Res<T> = Result<T, String>;
pub fn last() -> String {
    io::Error::last_os_error().to_string()
}
pub struct Sc(pub SC_HANDLE);
impl Drop for Sc {
    fn drop(&mut self) {
        unsafe {
            CloseServiceHandle(self.0);
        }
    }
}
pub fn manager(access: u32) -> Res<Sc> {
    let h = unsafe { OpenSCManagerW(null(), null(), access) };
    if h.is_null() {
        Err(last())
    } else {
        Ok(Sc(h))
    }
}
pub fn service(name: &str, rights: u32) -> Res<Sc> {
    let m = manager(SC_MANAGER_CONNECT)?;
    let h = unsafe { OpenServiceW(m.0, wide(name).as_ptr(), rights) };
    if h.is_null() {
        Err(format!("{name} {}", last()))
    } else {
        Ok(Sc(h))
    }
}
pub fn status(s: &Sc) -> Res<SERVICE_STATUS_PROCESS> {
    let mut st = SERVICE_STATUS_PROCESS::default();
    let mut n = 0;
    if unsafe {
        QueryServiceStatusEx(
            s.0,
            SC_STATUS_PROCESS_INFO,
            (&mut st as *mut SERVICE_STATUS_PROCESS).cast(),
            size_of::<SERVICE_STATUS_PROCESS>() as u32,
            &mut n,
        )
    } == 0
    {
        Err(last())
    } else {
        Ok(st)
    }
}
pub fn state(name: &str) -> Option<SERVICE_STATUS_PROCESS> {
    service(name, SERVICE_QUERY_STATUS)
        .and_then(|s| status(&s))
        .ok()
}
pub fn wait(s: &Sc, expected: u32, seconds: u64) -> Res<SERVICE_STATUS_PROCESS> {
    let start = Instant::now();
    loop {
        let st = status(s)?;
        if st.dwCurrentState == expected {
            return Ok(st);
        }
        if start.elapsed() > Duration::from_secs(seconds) {
            return Err(format!("Service timeout, state {}", st.dwCurrentState));
        }
        thread::sleep(Duration::from_millis(200));
    }
}
pub fn request(op: &str) -> Res<()> {
    let svc = service(BROKER, SERVICE_QUERY_STATUS | SERVICE_START)?;
    wait(&svc, SERVICE_STOPPED, 70)?;
    let arg = wide(op);
    if unsafe { StartServiceW(svc.0, 1, &arg.as_ptr()) } == 0 {
        return Err(last());
    }
    let st = wait(&svc, SERVICE_STOPPED, 100)?;
    if st.dwWin32ExitCode != 0 {
        return Err(format!(
            "Maintenance failed ({}/{})",
            st.dwWin32ExitCode, st.dwServiceSpecificExitCode
        ));
    }
    Ok(())
}
#[allow(dead_code)]
pub fn only_service(pid: u32, name: &str) -> bool {
    if pid == 0 {
        return false;
    }
    let Ok(m) = manager(SC_MANAGER_ENUMERATE_SERVICE) else {
        return false;
    };
    let mut data = vec![0u64; 32000];
    let (mut len, mut count) = (0, 0);
    unsafe {
        if EnumServicesStatusExW(
            m.0,
            SC_ENUM_PROCESS_INFO,
            SERVICE_WIN32,
            SERVICE_ACTIVE,
            data.as_mut_ptr().cast(),
            (data.len() * 8) as u32,
            &mut len,
            &mut count,
            null_mut(),
            null(),
        ) == 0
        {
            return false;
        }
        let all = std::slice::from_raw_parts(
            data.as_ptr().cast::<ENUM_SERVICE_STATUS_PROCESSW>(),
            count as usize,
        );
        let mut matching = all
            .iter()
            .filter(|s| s.ServiceStatusProcess.dwProcessId == pid);
        if let Some(s) = matching.next() {
            let mut i = 0;
            while i < 256 && *s.lpServiceName.add(i) != 0 {
                i += 1
            }
            return matching.next().is_none()
                && String::from_utf16_lossy(std::slice::from_raw_parts(s.lpServiceName, i))
                    .eq_ignore_ascii_case(name);
        }
    }
    false
}
#[link(name = "ntdll")]
extern "system" {
    pub(crate) fn NtQuerySystemInformation(
        kind: u32,
        data: *mut u8,
        len: u32,
        needed: *mut u32,
    ) -> i32;
}
fn info(kind: u32) -> Res<Vec<usize>> {
    let mut bytes = if kind == 5 {
        2usize << 20
    } else {
        16usize << 20
    };
    while bytes <= 128 << 20 {
        let mut buf = vec![0usize; bytes.div_ceil(size_of::<usize>())];
        let mut used = 0;
        let code = unsafe {
            NtQuerySystemInformation(kind, buf.as_mut_ptr().cast(), bytes as u32, &mut used)
        };
        if code == 0 && used as usize <= bytes {
            buf.truncate(used as usize / 8);
            return Ok(buf);
        }
        if code != 0xc0000004u32 as i32 {
            return Err(format!("Process metadata unavailable {code}"));
        }
        bytes = (bytes * 2).max(used as usize + 65536);
    }
    Err("Process table too large".into())
}
#[derive(Clone, Debug, Default)]
pub struct Proc {
    pub pid: u32,
    pub name: String,
    pub handles: u32,
    pub commit: u64,
    pub private_ws: u64,
    pub born: u64,
    pub cpu: u64,
    pub session: u32,
    pub parent: u32,
    pub io_bytes: [u64; 2],
}
pub fn processes() -> Res<Vec<Proc>> {
    let table = info(5)?;
    let bytes = table.len() * 8;
    let mut offset = 0usize;
    let mut out = Vec::new();
    while offset + size_of::<SYSTEM_PROCESS_INFORMATION>() <= bytes {
        let row = unsafe {
            &*table
                .as_ptr()
                .cast::<u8>()
                .add(offset)
                .cast::<SYSTEM_PROCESS_INFORMATION>()
        };
        let image = &row.ImageName;
        let start = image.Buffer as usize;
        let length = image.Length as usize;
        let name = if length > 0
            && start >= table.as_ptr() as usize
            && start
                .checked_add(length)
                .is_some_and(|x| x <= table.as_ptr() as usize + bytes)
            && start % 2 == 0
        {
            String::from_utf16_lossy(unsafe {
                std::slice::from_raw_parts(image.Buffer, length / 2)
            })
            .to_lowercase()
        } else {
            String::new()
        };
        let read = |i: usize| u64::from_le_bytes(row.Reserved1[i..i + 8].try_into().unwrap());
        out.push(Proc {
            pid: row.UniqueProcessId as u32,
            name,
            handles: row.HandleCount,
            commit: row.PrivatePageCount as u64,
            private_ws: read(0),
            born: read(24),
            cpu: read(32).saturating_add(read(40)),
            session: row.SessionId,
            parent: row.Reserved2 as u32,
            io_bytes: [row.Reserved7[3] as u64, row.Reserved7[4] as u64],
        });
        let next = row.NextEntryOffset as usize;
        if next == 0 {
            return Ok(out);
        }
        if next % 8 != 0 || next < size_of::<SYSTEM_PROCESS_INFORMATION>() {
            break;
        }
        offset += next;
    }
    Err("Unknown process table layout".into())
}
#[derive(Default, Debug, Clone, Copy)]
pub struct Retention {
    pub handles: usize,
    pub unique: usize,
    pub absent: usize,
    pub self_only: bool,
    pub exclusive: usize,
}
pub fn retention(owners: &[u32]) -> Res<HashMap<u32, Retention>> {
    retention_snapshot(owners, None)
}

pub type ObjectCounts = HashMap<u32, HashMap<String, u32>>;

// Read type names once for the whole system. Type indices vary between boots.
// This is the bounded x64 OBJECT_TYPES_INFORMATION layout. Do not dereference
// pointers supplied by the kernel until both ends fall inside our own buffer.
#[cfg(target_pointer_width = "64")]
fn object_classes() -> Option<HashMap<usize, String>> {
    #[link(name = "ntdll")]
    extern "system" {
        fn NtQueryObject(h: HANDLE, kind: u32, data: *mut u8, bytes: u32, needed: *mut u32) -> i32;
    }
    let mut storage = vec![0u64; 65536];
    let mut used = 0;
    let size = storage.len() * 8;
    if unsafe {
        NtQueryObject(
            null_mut(),
            3,
            storage.as_mut_ptr().cast(),
            size as u32,
            &mut used,
        )
    } != 0
        || !(8..=size).contains(&(used as usize))
    {
        return None;
    }
    let bytes = unsafe { std::slice::from_raw_parts(storage.as_ptr().cast::<u8>(), used as usize) };
    let count = u32::from_le_bytes(bytes[..4].try_into().ok()?);
    if !(1..=1024).contains(&count) {
        return None;
    }
    let mut names = HashMap::new();
    let mut at: usize = 8;
    for _ in 0..count {
        let row = bytes.get(at..at + 104)?;
        let n = u16::from_le_bytes(row[..2].try_into().ok()?) as usize;
        let cap = u16::from_le_bytes(row[2..4].try_into().ok()?) as usize;
        let ptr = usize::from_le_bytes(row[8..16].try_into().ok()?);
        let start = ptr.checked_sub(bytes.as_ptr() as usize)?;
        if n == 0 || n > cap || n % 2 != 0 || start < at + 104 || start > bytes.len() {
            return None;
        }
        let word = bytes
            .get(start..start + n)?
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .collect::<Vec<_>>();
        names.insert(row[90] as usize, String::from_utf16(&word).ok()?);
        at = (start + cap + 7) & !7;
    }
    Some(names)
}
#[cfg(not(target_pointer_width = "64"))]
fn object_classes() -> Option<HashMap<usize, String>> {
    None
}

pub fn retention_snapshot(
    owners: &[u32],
    counts: Option<&mut ObjectCounts>,
) -> Res<HashMap<u32, Retention>> {
    use windows_sys::Win32::System::Threading::*;
    let before = processes()?;
    let current = std::process::id();
    let myself = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, current) };
    if myself.is_null() {
        return Err(last());
    }
    // Keep read-only handles open just for this snapshot. Map a host to its own
    // object, without duplicating, inspecting or closing any of its handles.
    let own: HashMap<usize, u32> = before
        .iter()
        .filter(|p| p.name == "explorer.exe" && owners.contains(&p.pid))
        .filter_map(|p| {
            let h = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, p.pid) };
            (!h.is_null()).then_some((h as usize, p.pid))
        })
        .collect();
    let result = info(64);
    unsafe {
        CloseHandle(myself);
        for h in own.keys() {
            CloseHandle(*h as _);
        }
    }
    let table = result?;
    let Some(&count) = table.first() else {
        return Err("Empty handle table".into());
    };
    if table.len() < 2 || count > (table.len() - 2) / 5 {
        return Err("Unknown handle table layout".into());
    }
    let rows = table[2..2 + count * 5].chunks_exact(5);
    let kind = rows
        .clone()
        .find(|e| e[1] == current as usize && e[2] == myself as usize)
        .map(|e| e[3] >> 48)
        .ok_or("No object type")?;
    let mut refs: HashMap<u32, (usize, HashSet<usize>)> = HashMap::new();
    let mut identities = HashMap::new();
    for e in rows.clone() {
        if e[1] == current as usize && e[3] >> 48 == kind {
            if let Some(&pid) = own.get(&e[2]) {
                identities.insert(pid, e[0]);
            }
        }
    }
    let interesting: HashSet<u32> = owners.iter().copied().collect();
    if let Some(output) = counts {
        if let Some(types) =
            object_classes().filter(|m| m.get(&kind).is_some_and(|t| t == "Process"))
        {
            let mut groups: HashMap<(u32, usize), u32> = HashMap::new();
            for row in rows.clone() {
                let pid = row[1] as u32;
                if interesting.contains(&pid) {
                    *groups.entry((pid, row[3] >> 48)).or_default() += 1;
                }
            }
            for ((pid, index), n) in groups {
                if let Some(name) = types.get(&index) {
                    output.entry(pid).or_default().insert(name.clone(), n);
                }
            }
        }
    }
    for e in rows.clone() {
        if e[3] >> 48 != kind || !interesting.contains(&(e[1] as u32)) {
            continue;
        }
        if e[0] == 0 {
            return Err("Windows withheld object identity".into());
        }
        let r = refs.entry(e[1] as u32).or_default();
        r.0 += 1;
        r.1.insert(e[0]);
    }
    let mut shared: HashSet<usize> = HashSet::new();
    let ids: HashSet<_> = refs.values().flat_map(|r| r.1.iter().copied()).collect();
    for e in rows {
        if e[3] >> 48 != kind || !ids.contains(&e[0]) {
            continue;
        }
        let pid = e[1] as u32;
        if !interesting.contains(&pid) && !(pid == current && own.contains_key(&e[2])) {
            shared.insert(e[0]);
        }
    }
    let mut seen = HashSet::new();
    for id in refs.values().flat_map(|r| r.1.iter().copied()) {
        if !seen.insert(id) {
            shared.insert(id);
        }
    }
    let after = processes()?;
    let live = before
        .iter()
        .chain(after.iter())
        .map(|p| (p.pid, p.born))
        .collect::<HashSet<_>>()
        .len();
    Ok(refs
        .into_iter()
        .filter_map(|(pid, (handles, ids))| {
            let p = before.iter().find(|p| p.pid == pid)?;
            after.iter().find(|n| n.pid == p.pid && n.born == p.born)?;
            Some((
                pid,
                Retention {
                    handles,
                    unique: ids.len(),
                    absent: ids.len().saturating_sub(live),
                    self_only: ids.len() == 1
                        && identities.get(&pid).is_some_and(|id| ids.contains(id)),
                    exclusive: ids.difference(&shared).count(),
                },
            ))
        })
        .collect())
}
// Windows Update's coordinator may live for weeks. A change in its identity,
// CPU or disk counters invalidates the entire observation window in both guards.
pub fn update_mark(ps: &[Proc]) -> [u64; 5] {
    ps.iter()
        .find(|p| p.name == "mousocoreworker.exe")
        .map_or([0; 5], |p| {
            [p.pid as u64, p.born, p.cpu, p.io_bytes[0], p.io_bytes[1]]
        })
}
pub fn setup_active(ps: &[Proc]) -> bool {
    if ps
        .iter()
        .filter(|p| p.name == "mousocoreworker.exe")
        .count()
        > 1
    {
        return true;
    }
    ps.iter().any(|p| {
        matches!(
            p.name.as_str(),
            "msiexec.exe"
                | "trustedinstaller.exe"
                | "tiworker.exe"
                | "setup.exe"
                | "setuphost.exe"
                | "pcaui.exe"
                | "usoclient.exe"
                | "wuauclt.exe"
        ) || p.name.ends_with("-setup.exe")
            || p.name.starts_with("achmage-wing-setup-")
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sees_self() {
        let p = processes().unwrap();
        assert!(p
            .iter()
            .any(|x| x.pid == std::process::id() && x.handles > 0 && x.born > 0));
    }
    #[test]
    fn protects_setup() {
        assert!(setup_active(&[Proc {
            name: "msiexec.exe".into(),
            ..Default::default()
        }]));
        assert!(!setup_active(&[]));
        let mut p = Proc {
            name: "mousocoreworker.exe".into(),
            pid: 1,
            born: 1,
            ..Default::default()
        };
        assert!(!setup_active(std::slice::from_ref(&p)));
        let stamp = update_mark(std::slice::from_ref(&p));
        p.io_bytes[1] = 128;
        assert_ne!(stamp, update_mark(std::slice::from_ref(&p)));
        assert!(setup_active(&[p.clone(), p]));
    }
}
