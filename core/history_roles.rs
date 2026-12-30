//! Identify the actor behind shared hosts without retaining file paths or command lines.
use super::*;
use std::{
    collections::HashMap,
    ptr::{null, null_mut},
};
use windows_sys::Win32::System::Services::*;

fn service_hosts() -> HashMap<u32, Vec<String>> {
    let mut hosts = HashMap::<u32, Vec<String>>::new();
    let Ok(m) = manager(SC_MANAGER_ENUMERATE_SERVICE) else {
        return hosts;
    };
    let mut data = vec![0u64; 32_768];
    let (mut len, mut count) = (0, 0);
    let bytes = data.len() * 8;
    unsafe {
        if EnumServicesStatusExW(
            m.0,
            SC_ENUM_PROCESS_INFO,
            SERVICE_WIN32,
            SERVICE_ACTIVE,
            data.as_mut_ptr().cast(),
            bytes as u32,
            &mut len,
            &mut count,
            null_mut(),
            null(),
        ) == 0
            || count as usize > bytes / size_of::<ENUM_SERVICE_STATUS_PROCESSW>()
        {
            return hosts;
        }
        let base = data.as_ptr() as usize;
        for row in std::slice::from_raw_parts(
            data.as_ptr().cast::<ENUM_SERVICE_STATUS_PROCESSW>(),
            count as usize,
        ) {
            let pid = row.ServiceStatusProcess.dwProcessId;
            let addr = row.lpServiceName as usize;
            if pid == 0 || addr < base || addr >= base + bytes || addr % 2 != 0 {
                continue;
            }
            let s =
                std::slice::from_raw_parts(row.lpServiceName, ((base + bytes - addr) / 2).min(257));
            if let Some(n) = s.iter().position(|&x| x == 0) {
                hosts
                    .entry(pid)
                    .or_default()
                    .push(String::from_utf16_lossy(&s[..n]));
            }
        }
    }
    for names in hosts.values_mut() {
        names.sort_unstable()
    }
    hosts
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

fn node_role(p: &Proc) -> Option<&'static str> {
    if !image(p.pid)?
        .to_str()?
        .to_ascii_lowercase()
        .contains(r"\openai\codex\runtimes\cua_node\")
    {
        return None;
    }
    let mut buf = vec![0usize; 16_384];
    let mut used = 0;
    let (mut born, mut exit, mut kernel, mut user) = Default::default();
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, p.pid);
        if h.is_null() {
            return None;
        }
        let ok = GetProcessTimes(h, &mut born, &mut exit, &mut kernel, &mut user) != 0
            && filetime(born) == p.born
            && NtQueryInformationProcess(
                h,
                60,
                buf.as_mut_ptr().cast(),
                (buf.len() * size_of::<usize>()) as u32,
                &mut used,
            ) == 0;
        CloseHandle(h);
        if !ok
            || (used as usize) < size_of::<UNICODE_STRING>()
            || used as usize > buf.len() * size_of::<usize>()
        {
            return None;
        }
        let cmd = &*buf.as_ptr().cast::<UNICODE_STRING>();
        let pos = cmd.Buffer as usize;
        let base = buf.as_ptr() as usize;
        if pos < base + size_of::<UNICODE_STRING>()
            || pos % 2 != 0
            || cmd.Length % 2 != 0
            || pos.checked_add(cmd.Length as usize)? > base + used as usize
        {
            return None;
        }
        let text = String::from_utf16_lossy(std::slice::from_raw_parts(
            cmd.Buffer,
            cmd.Length as usize / 2,
        ))
        .to_ascii_lowercase();
        Some(if text.contains("trusted-worker.js") {
            "Codex trusted-worker"
        } else if text.contains("kernel.js") {
            "Codex kernel"
        } else {
            "Codex Node"
        })
    }
}

fn root_host<'a>(p: &'a Proc, by_id: &HashMap<u32, &'a Proc>) -> Option<&'a Proc> {
    let mut q = p;
    for _ in 0..16 {
        let parent = *by_id.get(&q.parent)?;
        if parent.pid == 0
            || parent.born == 0
            || parent.born >= q.born
            || parent.session != q.session
        {
            return None;
        }
        if parent.name != "msedgewebview2.exe" {
            return Some(parent);
        }
        q = parent;
    }
    None
}

fn label(p: &Proc, by_id: &HashMap<u32, &Proc>, hosts: &HashMap<u32, Vec<String>>) -> String {
    match p.name.as_str() {
        "msedgewebview2.exe" => format!(
            "WebView2 · {}",
            root_host(p, by_id).map_or("미확인", |q| q.name.as_str())
        ),
        "node.exe" if root_host(p, by_id).is_some_and(|q| q.name == "node_repl.exe") => {
            node_role(p).unwrap_or("node_repl Node").to_string()
        }
        "svchost.exe" if hosts.contains_key(&p.pid) => {
            format!("svchost · {}", hosts[&p.pid].join("+"))
        }
        _ => p.name.clone(),
    }
}

// Rows retain the PID and start FILETIME together; aggregate labels never identify an instance.
pub(super) fn collect(ps: &[Proc]) -> (Value, Value) {
    let hosts = service_hosts();
    let by_id = ps.iter().map(|p| (p.pid, p)).collect::<HashMap<_, _>>();
    let mut group = BTreeMap::<String, [u64; 4]>::new();
    let mut rows = serde_json::Map::new();
    for p in ps
        .iter()
        .filter(|p| p.pid != 0 && p.born != 0 && !p.name.is_empty())
    {
        let name = label(p, &by_id, &hosts)
            .chars()
            .filter(|c| !c.is_control())
            .take(200)
            .collect::<String>();
        let bucket = match p.name.as_str() {
            "aw.exe"
            | "wing-keeper.exe"
            | "smooth.exe"
            | "leopardwm.exe"
            | "leopardwm-watchdog.exe"
            | "argus.exe"
            | "argus-service.exe"
            | "argus-taskmgr-ui.exe"
            | "rustyfiles.exe"
            | "wing-open.exe"
            | "wing-capture.exe" => "Wing",
            "dropbox.exe" => "Dropbox",
            "radeonsoftware.exe" | "amdrsserv.exe" | "amdnoise.exe" => "AMD",
            "msedge.exe" | "codex.exe" | "node.exe" | "msedgewebview2.exe" | "explorer.exe"
            | "memory compression" => name.as_str(),
            "svchost.exe" if name.contains("PcaSvc") => name.as_str(),
            "svchost.exe" => "svchost (other)",
            _ => "other",
        };
        let v = group.entry(bucket.to_owned()).or_default();
        v[0] += p.private_ws;
        v[1] += p.commit;
        v[2] += p.handles as u64;
        v[3] += 1;
        rows.insert(
            format!("{}:{}", p.pid, p.born),
            json!([
                name,
                p.private_ws,
                p.commit,
                p.handles,
                p.io_bytes[0],
                p.io_bytes[1],
                p.cpu
            ]),
        );
    }
    (Value::Object(rows), json!(group))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn runtime_owner_must_be_older_and_in_same_session() {
        let mut p = Proc {
            pid: 3,
            name: "msedgewebview2.exe".into(),
            parent: 2,
            born: 30,
            ..Default::default()
        };
        let q = Proc {
            pid: 2,
            name: "msedgewebview2.exe".into(),
            parent: 1,
            born: 20,
            ..Default::default()
        };
        let root = Proc {
            pid: 1,
            name: "widgets.exe".into(),
            born: 10,
            ..Default::default()
        };
        let lookup = HashMap::from([(1, &root), (2, &q)]);
        assert_eq!(root_host(&p, &lookup).unwrap().name, "widgets.exe");
        p.born = 19;
        assert!(root_host(&p, &lookup).is_none());
        p.born = 30;
        p.session = 1;
        assert!(root_host(&p, &lookup).is_none());
    }
}
