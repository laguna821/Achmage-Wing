//! Session health and measurements. The UI reads the last sample, never kernel object pointers.
use super::{system::*, *};
use serde_json::{json, Value};
use std::{
    io::Write,
    mem::size_of,
    thread,
    time::{Duration, Instant},
};
use windows_sys::Win32::{
    Foundation::*,
    System::{SystemInformation::*, Threading::*},
    UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
};
use winreg::{enums::*, RegKey};
#[path = "detail.rs"]
mod detail;
#[path = "history.rs"]
mod history;
#[path = "pressure.rs"]
mod pressure;
fn ioerr(e: std::io::Error) -> String {
    e.to_string()
}
fn read_config(home: &Path) -> Res<Options> {
    Ok(parse(
        &fs::read_to_string(home.join("wing.ini")).map_err(ioerr)?,
    ))
}
fn load(path: &Path) -> Value {
    fs::read(path)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or(Value::Null)
}
fn save(path: &Path, v: &Value) -> Res<()> {
    replace(path, v, false)
}
// A record that a restore depends on is on the disk before it replaces the last one. Otherwise a
// power cut can leave zeros in its place.
fn keep(path: &Path, v: &Value) -> Res<()> {
    replace(path, v, true)
}
fn replace(path: &Path, v: &Value, flush: bool) -> Res<()> {
    use windows_sys::Win32::Storage::FileSystem::*;
    let tmp = path.with_extension(format!("tmp-{}-{}", std::process::id(), now()));
    let mut f = fs::File::create_new(&tmp).map_err(ioerr)?;
    f.write_all(v.to_string().as_bytes()).map_err(ioerr)?;
    if flush {
        f.sync_all().map_err(ioerr)?;
    }
    drop(f);
    if unsafe {
        MoveFileExW(
            wide(&tmp.to_string_lossy()).as_ptr(),
            wide(&path.to_string_lossy()).as_ptr(),
            MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH,
        )
    } == 0
    {
        let e = last();
        let _ = fs::remove_file(tmp);
        return Err(e);
    }
    Ok(())
}
// Never make a file publication failure look like a gap in process observations.
// Two independent atomic writes also cover rollback of a single directory entry.
fn publish(home: &Path, name: &str, mirror: &str, value: &Value) {
    let dir = home.join("history");
    let a = save(&home.join(name), value);
    let b = fs::create_dir_all(&dir)
        .map_err(ioerr)
        .and_then(|_| save(&dir.join(mirror), value));
    if a.is_err() || b.is_err() {
        note(home, &format!("{name} publish: primary={a:?} mirror={b:?}"));
    }
}
fn newest(home: &Path, name: &str, mirror: &str) -> Value {
    let at = now();
    [
        load(&home.join(name)),
        load(&home.join("history").join(mirror)),
    ]
    .into_iter()
    .filter(|v| v["time"].as_u64().is_some_and(|t| t != 0 && t <= at))
    .filter(|v| {
        if name == "ram-guard.json" {
            let m = &v["ram"];
            let plus = |a: &str, b: &str, c: &str| {
                m[a].as_u64()
                    .zip(m[b].as_u64())
                    .and_then(|(x, y)| x.checked_add(y))
                    .is_some_and(|n| m[c].as_u64() == Some(n))
            };
            v["schema"] == 1
                && plus("private", "outside", "used")
                && plus("used", "available", "total")
        } else {
            v["enabled"].is_boolean()
        }
    })
    .max_by_key(|v| v["time"].as_u64())
    .unwrap_or(Value::Null)
}
fn note(home: &Path, message: &str) {
    let file = home.join("maintenance.log");
    if fs::metadata(&file).is_ok_and(|m| m.len() > 131072) {
        let _ = fs::rename(&file, home.join("maintenance.old.log"));
    }
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&file) {
        let _ = writeln!(f, "{} {}", now(), message);
    }
}
fn image(pid: u32) -> Option<PathBuf> {
    let mut path = vec![0u16; 32768];
    let mut n = path.len() as u32;
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if h.is_null() {
            return None;
        }
        let ok = QueryFullProcessImageNameW(h, 0, path.as_mut_ptr(), &mut n);
        CloseHandle(h);
        (ok != 0).then(|| PathBuf::from(String::from_utf16_lossy(&path[..n as usize])))
    }
}
fn filetime(t: FILETIME) -> u64 {
    (t.dwHighDateTime as u64) << 32 | t.dwLowDateTime as u64
}
fn system_cpu() -> (u64, u64) {
    let (mut i, mut k, mut u) = Default::default();
    unsafe {
        GetSystemTimes(&mut i, &mut k, &mut u);
    }
    let total = filetime(k) + filetime(u);
    (total.saturating_sub(filetime(i)), total)
}
fn idle() -> bool {
    idle_for(60_000)
}
fn idle_for(ms: u32) -> bool {
    let mut v = LASTINPUTINFO {
        cbSize: size_of::<LASTINPUTINFO>() as u32,
        dwTime: 0,
    };
    unsafe { GetLastInputInfo(&mut v) != 0 && GetTickCount().wrapping_sub(v.dwTime) >= ms }
}
fn app(p: &Proc, root: &Path) -> bool {
    (matches!(
        p.name.as_str(),
        "aw.exe"
            | "smooth.exe"
            | "leopardwm.exe"
            | "leopardwm-watchdog.exe"
            | "rustyfiles.exe"
            | "argus.exe"
            | "wintools.exe"
            | "photoview.exe"
            | "wing-capture.exe"
            | "wing-keeper.exe"
    ) || p.name.starts_with("wing "))
        && image(p.pid).is_some_and(|s| s.starts_with(root))
}
fn fields(p: &Proc) -> Value {
    json!({"app":p.name,"pid":p.pid,"start":p.born,"private_mib":p.private_ws/1048576,"commit_mib":p.commit/1048576,"handles":p.handles,"cpu_ticks":p.cpu})
}
fn policy() -> Value {
    let mut result = json!({});
    if let Ok(k) = RegKey::predef(HKEY_LOCAL_MACHINE).open_subkey(POLICY) {
        result["last_result"] = json!(k.get_value::<String, _>("LastResult").ok());
        result["last_failure"] = json!(k.get_value::<String, _>("LastFailure").ok());
        result["observations"] = json!(k.get_value::<u32, _>("Samples").unwrap_or(0));
        result["inactive_lower_bound"] = json!(k.get_value::<u32, _>("InactiveLowerBound").ok());
        result["restart_required"] =
            json!(k.get_value::<u32, _>("RestartRequired").unwrap_or(0) != 0);
    }
    result
}
pub fn snapshot(root: &Path, detail: bool) -> Res<Value> {
    let ps = processes()?;
    let mut mem = MEMORYSTATUSEX {
        dwLength: size_of::<MEMORYSTATUSEX>() as u32,
        ..Default::default()
    };
    if unsafe { GlobalMemoryStatusEx(&mut mem) } == 0 {
        return Err(last());
    }
    let cpu = system_cpu();
    let mut shell = 0;
    unsafe {
        GetWindowThreadProcessId(GetShellWindow(), &mut shell);
    }
    let session = ps
        .iter()
        .find(|p| p.pid == std::process::id())
        .map_or(0, |p| p.session);
    let resident = env::args().nth(1).as_deref() == Some("__keys");
    let wing = ps
        .iter()
        .filter(|p| {
            (resident || p.pid != std::process::id()) && p.session == session && app(p, root)
        })
        .collect::<Vec<_>>();
    let explorer = ps
        .iter()
        .filter(|p| p.name == "explorer.exe" && p.session == session)
        .collect::<Vec<_>>();
    let mut targets: Vec<u32> = explorer.iter().map(|p| p.pid).collect();
    let pca = state("PcaSvc").map_or(0, |s| s.dwProcessId);
    targets.push(pca);
    let mut services = json!({});
    for name in ["Everything", "WSearch", "PcaSvc", BROKER] {
        let mode = RegKey::predef(HKEY_LOCAL_MACHINE)
            .open_subkey(format!(r"SYSTEM\CurrentControlSet\Services\{name}"))
            .and_then(|k| k.get_value::<u32, _>("Start"))
            .ok();
        services[name] = json!({"start":mode,"state":state(name).map(|s|s.dwCurrentState)});
    }
    let mut report = json!({"time":now(),"build":env!("CARGO_PKG_VERSION"),"uptime":unsafe{GetTickCount64()}/1000,
        "processes":ps.len(),"used_mib":(mem.ullTotalPhys-mem.ullAvailPhys)>>20,"available_mib":mem.ullAvailPhys>>20,
        "cpu_busy":cpu.0,"cpu_total":cpu.1,"shell":shell,"explorer_count":explorer.len(),
        "explorer_private_kib":explorer.iter().map(|p|p.private_ws).sum::<u64>()>>10,
        "aux_explorer_commit_kib":explorer.iter().filter(|p|p.pid!=shell).map(|p|p.commit).sum::<u64>()>>10,
        "aux_explorer_private_kib":explorer.iter().filter(|p|p.pid!=shell).map(|p|p.private_ws).sum::<u64>()>>10,
        "explorer_handles":explorer.iter().map(|p|p.handles as u64).sum::<u64>(),
        "explorer_commit_mib":explorer.iter().map(|p|p.commit).sum::<u64>()>>20,
        "wing":wing.iter().map(|p|fields(p)).collect::<Vec<_>>(),
        "wing_private_kib":wing.iter().map(|p|p.private_ws).sum::<u64>()>>10,
        "wing_commit_kib":wing.iter().map(|p|p.commit).sum::<u64>()>>10,
        "wing_handles":wing.iter().map(|p|p.handles as u64).sum::<u64>(),
        "search":ps.iter().filter(|p|matches!(p.name.as_str(),"everything.exe"|"searchindexer.exe"|"searchhost.exe"|"searchprotocolhost.exe"|"searchfilterhost.exe")).map(fields).collect::<Vec<_>>(),
        "services":services,"pca_host":pca,"pca_handles":ps.iter().find(|p|p.pid==pca).map(|p|p.handles),"maintenance":policy(),
        "pca_born":ps.iter().find(|p|p.pid==pca).map(|p|p.born),
        "pca_private_kib":ps.iter().find(|p|p.pid==pca).map(|p|p.private_ws>>10),
        "pca_commit_kib":ps.iter().find(|p|p.pid==pca).map(|p|p.commit>>10)});
    if detail {
        match retention(&targets){
            Ok(t)=>report["references"]=Value::Array(t.iter().map(|(pid,r)|json!({"pid":pid,"handles":r.handles,"unique":r.unique,"inactive_estimate":r.absent,"exclusive":r.exclusive,"self_only":r.self_only})).collect()),
            Err(e)=>report["reference_error"]=json!(e),
        }
    }
    if detail {
        report["explorer_preview"] = retire::Guard::preview();
        report["pca_stop_access"] =
            json!(service("PcaSvc", windows_sys::Win32::System::Services::SERVICE_STOP).is_ok());
    }
    Ok(report)
}
fn delta(a: &Value, b: &mut Value) {
    let ticks = |v: &Value, k: &str| v[k].as_u64().unwrap_or_default();
    let denom = ticks(b, "cpu_total").saturating_sub(ticks(a, "cpu_total"));
    if denom == 0 || ticks(a, "uptime") > ticks(b, "uptime") {
        return;
    }
    let percent = |n: u64| (10000.0 * n as f64 / denom as f64).round() / 100.0;
    b["system_cpu_pct"] = json!(percent(
        ticks(b, "cpu_busy").saturating_sub(ticks(a, "cpu_busy"))
    ));
    let mut total = 0;
    if let (Some(old), Some(new)) = (a["wing"].as_array(), b["wing"].as_array_mut()) {
        for p in new.iter_mut() {
            if let Some(prev) = old
                .iter()
                .find(|x| x["pid"] == p["pid"] && x["start"] == p["start"])
            {
                let diff = ticks(p, "cpu_ticks").saturating_sub(ticks(prev, "cpu_ticks"));
                total += diff;
                p["cpu_pct"] = json!(percent(diff));
            }
        }
    }
    b["wing_cpu_pct"] = json!(percent(total));
}
fn persist(root: &Path, home: &Path, detail: bool) -> Res<Value> {
    let path = home.join("health.json");
    let last = load(&path);
    let mut s = snapshot(root, detail)?;
    s["search_scope"] = load(&home.join("search-owner.json"))["scope"].clone();
    let alert = s["pca_handles"].as_u64().unwrap_or(0) >= 2000
        || s["explorer_count"].as_u64().unwrap_or(0) > 4
        || s["explorer_handles"].as_u64().unwrap_or(0) > 20000;
    let trend_file = home.join("explorer-trend.json");
    let mut trend = load(&trend_file).as_array().cloned().unwrap_or_default();
    let last_inspect = trend.last().and_then(|x| x["time"].as_u64()).unwrap_or(0);
    if alert && now().saturating_sub(last_inspect) >= 300 {
        if !detail {
            s = snapshot(root, true)?;
            s["search_scope"] = load(&home.join("search-owner.json"))["scope"].clone();
        }
        trend.push(json!({"time":s["time"],"shell":s["shell"],"hosts":s["explorer_count"],"handles":s["explorer_handles"],"commit_mib":s["explorer_commit_mib"],"pca":s["pca_host"],"pca_born":s["pca_born"],"references":s["references"]}));
        if trend.len() > 48 {
            trend.drain(..trend.len() - 48);
        }
        save(&trend_file, &Value::Array(trend))?;
    }
    s["retirement"] = newest(home, "explorer-guard.json", "explorer-live.json");
    let observation =
        |x: &Value, pid: &Value| x.as_array()?.iter().find(|r| r["pid"] == *pid).cloned();
    let fresh = observation(&s["references"], &s["pca_host"]);
    if let Some(row) = fresh {
        s["pca_references"] = row;
        s["pca_sample_time"] = s["time"].clone();
    } else if s["reference_error"].is_null()
        && s["pca_born"] == last["pca_born"]
        && s["pca_host"] == last["pca_host"]
        && now().saturating_sub(last["pca_sample_time"].as_u64().unwrap_or(0)) <= 360
    {
        for k in ["pca_references", "pca_sample_time", "pca_stop_access"] {
            s[k] = last[k].clone();
        }
    }
    s["pca_recovery"] = json!(if s["pca_host"] == 0 {
        "not-running"
    } else if policy()["restart_required"] == true {
        "recovery-pending"
    } else if s["pca_references"]["inactive_estimate"]
        .as_u64()
        .unwrap_or(0)
        < 2000
    {
        "observing"
    } else if s["services"][BROKER]["state"].is_null() {
        "needs-permission"
    } else if home.join("maintenance.paused").exists() {
        "paused"
    } else {
        "watching"
    });
    delta(&last, &mut s);
    save(&path, &s)?;
    if s["shell"].as_u64().unwrap_or(0) > 0
        && (s["shell"] != last["shell"]
            || last["uptime"].as_u64() > s["uptime"].as_u64()
            || !home.join("login-samples.json").exists())
    {
        let file = home.join("login-samples.json");
        let mut history = load(&file).as_array().cloned().unwrap_or_default();
        history.push(json!({"time":s["time"],"shell":s["shell"],"hosts":s["explorer_count"],"handles":s["explorer_handles"],"commit_mib":s["explorer_commit_mib"],"uptime":s["uptime"]}));
        if history.len() > 16 {
            history.drain(..history.len() - 16);
        }
        save(&file, &Value::Array(history))?;
    }
    Ok(s)
}
fn benchmark(root: &Path, home: &Path) -> Res<()> {
    let mut rows = Vec::new();
    let start = Instant::now();
    for i in 0..=30 {
        thread::sleep(Duration::from_secs(i * 5).saturating_sub(start.elapsed()));
        let mut row = snapshot(root, false)?;
        if let Some(prev) = rows.last() {
            delta(prev, &mut row)
        }
        rows.push(row);
    }
    let mut stats = json!({});
    for key in [
        "system_cpu_pct",
        "wing_cpu_pct",
        "used_mib",
        "wing_private_kib",
        "wing_commit_kib",
        "wing_handles",
        "aux_explorer_private_kib",
        "aux_explorer_commit_kib",
        "pca_private_kib",
        "pca_commit_kib",
        "pca_handles",
        "explorer_count",
        "explorer_handles",
        "explorer_commit_mib",
    ] {
        let mut vals: Vec<_> = rows.iter().filter_map(|r| r[key].as_f64()).collect();
        vals.sort_by(f64::total_cmp);
        if !vals.is_empty() {
            stats[key] = json!(vals[vals.len() / 2])
        }
    }
    let result = json!({"median":stats,"rows":rows});
    let folder = home.join("benchmarks");
    fs::create_dir_all(&folder).map_err(ioerr)?;
    let path = folder.join(format!("{}.json", now()));
    save(&path, &result)?;
    save(&home.join("benchmark.json"), &stats)?;
    println!("{}\n{}", stats, path.display());
    Ok(())
}
fn search_enabled(home: &Path) -> bool {
    load(&home.join("search-owner.json"))["active"] == true
}
fn search_test(root: &Path, home: &Path, wait: u64) -> Res<()> {
    let cfg = read_config(home)?;
    if !on(&cfg, "bar") || !on(&cfg, "menu") || !on(&cfg, "files") || !on(&cfg, "name_index") {
        return Err("Enable Wing Start and file indexing first".into());
    }
    let test = home
        .parent()
        .and_then(|p| p.parent())
        .and_then(|p| p.parent())
        .and_then(|p| p.parent())
        .ok_or("Profile missing")?;
    let token = format!("WingCheck{}{}", std::process::id(), now());
    let path = test.join(format!("{token} 한글 검색.txt"));
    let mut f = fs::File::create_new(&path).map_err(ioerr)?;
    f.write_all(b"Wing search test\n").map_err(ioerr)?;
    drop(f);
    let result = (|| {
        let end = Instant::now() + Duration::from_secs(wait);
        loop {
            let text = index::ask(root, home, &cfg, &token)?;
            if text
                .lines()
                .skip(1)
                .any(|l| l.strip_prefix("f\t").is_some_and(|p| Path::new(p) == path))
            {
                println!("OK RustyFiles indexed local file");
                break Ok(());
            }
            if Instant::now() >= end {
                break Err("Index readiness check timed out. Kept the previous services.".into());
            }
            thread::sleep(Duration::from_secs(2));
        }
    })();
    let _ = fs::remove_file(&path);
    result
}
const RUN: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
/// Setup shows its progress window for this long at most. A new index may need minutes, and the
/// resident part of Wing comes back to it.
const READY: u64 = 40;
fn search_apply(root: &Path, home: &Path, machine: bool) -> Res<()> {
    search_test(root, home, READY)?;
    let file = home.join("search-owner.json");
    let key = RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey_with_flags(RUN, KEY_READ | KEY_WRITE)
        .map_err(ioerr)?;
    let mut prior = load(&file);
    if prior["active"] == true {
        if !machine {
            return Ok(());
        }
        request("pause")?;
        if let Err(e) = search_test(root, home, 120) {
            request("restore")?;
            return Err(e);
        }
        prior["scope"] = json!("machine");
        keep(&file, &prior)?;
        note(
            home,
            "Search services suspended. Original user receipt retained.",
        );
        return Ok(());
    }
    // A damaged record. Start over from the state of Windows.
    restore_search(home)?;
    let session = processes()?
        .iter()
        .find(|p| p.pid == std::process::id())
        .map(|p| p.session)
        .filter(|s| *s > 0)
        .ok_or("No interactive session")?;
    let old = key.get_value::<String, _>("Everything").ok();
    let installed = RegKey::predef(HKEY_LOCAL_MACHINE)
        .open_subkey(r"SOFTWARE\Microsoft\Windows\CurrentVersion")
        .and_then(|k| k.get_value::<String, _>("ProgramFilesDir"))
        .map_err(ioerr)?;
    let exe = PathBuf::from(installed).join(r"Everything\Everything.exe");
    if let Some(s) = &old {
        let first = s
            .trim_start()
            .strip_prefix('"')
            .and_then(|s| s.split_once('"'))
            .map_or_else(|| s.split_whitespace().next().unwrap_or(""), |p| p.0);
        if !first.eq_ignore_ascii_case(&exe.to_string_lossy()) {
            return Err("Unrecognized Everything login entry".into());
        }
    }
    let running = processes()?.iter().any(|p| {
        p.name == "everything.exe" && p.session == session && image(p.pid).as_ref() == Some(&exe)
    });
    if !machine && old.is_none() && !running {
        return Ok(());
    }
    prior = json!({"run":old,"running":running,"active":true,"scope":if machine{"machine"}else{"user"}});
    keep(&file, &prior)?;
    let result = (|| {
        if running {
            let quit_result = Command::new(&exe)
                .arg("-quit")
                .creation_flags(0x08000000)
                .status()
                .map_err(ioerr)?;
            if !quit_result.success() {
                return Err("Everything is busy".into());
            }
            for _ in 0..50 {
                if !processes()?.iter().any(|p| {
                    p.name == "everything.exe"
                        && p.session == session
                        && image(p.pid).as_ref() == Some(&exe)
                }) {
                    break;
                }
                thread::sleep(Duration::from_millis(100));
            }
            if processes()?
                .iter()
                .any(|p| p.name == "everything.exe" && p.session == session)
            {
                return Err("Everything still active".into());
            }
        }
        if old.is_some() && key.get_value::<String, _>("Everything").ok() == old {
            key.delete_value("Everything").map_err(ioerr)?;
        }
        if machine {
            request("pause")?;
        }
        search_test(root, home, 120)?;
        Ok(())
    })();
    if let Err(e) = result {
        let _ = restore_search(home);
        return Err(e);
    }
    note(
        home,
        if machine {
            "RustyFiles verified before and after search replacement"
        } else {
            "Everything user app and login disabled. System services unchanged."
        },
    );
    Ok(())
}
fn restore_search(home: &Path) -> Res<()> {
    restore_with(home, || {
        if state(BROKER).is_some() {
            request("restore")
        } else {
            Ok(())
        }
    })
}
// The service has a record of its own. So Windows Search comes back even when this one is damaged.
fn restore_with(home: &Path, services: impl Fn() -> Res<()>) -> Res<()> {
    let path = home.join("search-owner.json");
    if !path.exists() {
        return Ok(());
    }
    services()?;
    let p = load(&path);
    if p["active"] == true {
        let k = RegKey::predef(HKEY_CURRENT_USER)
            .open_subkey_with_flags(RUN, KEY_READ | KEY_WRITE)
            .map_err(ioerr)?;
        if let Some(old) = p["run"].as_str() {
            if k.get_raw_value("Everything").is_err() {
                k.set_value("Everything", &old).map_err(ioerr)?;
            }
        }
        if p["running"] == true {
            let exe = PathBuf::from(env::var_os("ProgramFiles").ok_or("ProgramFiles missing")?)
                .join(r"Everything\Everything.exe");
            if exe.is_file() {
                index::detach_output();
                Command::new(exe)
                    .arg("-startup")
                    .stdin(std::process::Stdio::null())
                    .stdout(std::process::Stdio::null())
                    .stderr(std::process::Stdio::null())
                    .creation_flags(0x08000000)
                    .spawn()
                    .map_err(ioerr)?;
            }
        }
    }
    fs::remove_file(path).map_err(ioerr)?;
    note(home, "Original search settings restored");
    Ok(())
}

fn optimize(root: &Path, home: &Path, manual: bool) -> Res<()> {
    let mut s = persist(root, home, manual)?;
    if state(BROKER).is_none() {
        if manual {
            println!("{s}");
        }
        return Ok(());
    }
    if policy()["restart_required"] == true
        || (s["pca_handles"].as_u64().unwrap_or(0) >= 2000
            && idle()
            && !setup_active(&processes()?))
    {
        let before = policy();
        let result = request("observe");
        s = persist(root, home, false)?;
        if let Err(e) = result {
            note(home, &e);
            return Err(e);
        }
        if before["last_result"] != s["maintenance"]["last_result"] {
            note(
                home,
                s["maintenance"]["last_result"]
                    .as_str()
                    .unwrap_or("Checked compatibility service"),
            );
        }
    } else if manual {
        note(home, "No safe service reset due. Monitoring continues.");
    }
    if manual {
        println!("{s}");
    }
    Ok(())
}
fn watch_hosts() {
    let Ok(home) = data() else {
        return;
    };
    let mut guard = retire::Guard::default();
    let mut starting = true;
    let enabled = || {
        !home.join("maintenance.paused").exists()
            && read_config(&home).is_ok_and(|cfg| on(&cfg, "files") && on(&cfg, "associations"))
    };
    loop {
        let start = Instant::now();
        if enabled() {
            if let Some(event) = guard.tick(|| idle() && enabled()) {
                note(&home, &event);
            }
        } else {
            guard.clear();
        }
        let mut report = guard.summary();
        report["time"] = json!(now());
        report["enabled"] = json!(enabled());
        publish(&home, "explorer-guard.json", "explorer-live.json", &report);
        let seconds = if starting || report["tracking"].as_u64().unwrap_or(0) > 0 {
            35
        } else {
            120
        };
        starting = false;
        thread::sleep(
            Duration::from_secs(seconds)
                .saturating_sub(start.elapsed())
                .max(Duration::from_secs(5)),
        );
    }
}
/// Counts minutes: tries at once, then after 2, 4, 8 and so on, up to once an hour.
#[derive(Default)]
struct Retry {
    wait: u32,
    step: u32,
}
impl Retry {
    fn due(&mut self, wanted: bool) -> bool {
        if !wanted {
            *self = Self::default();
            return false;
        }
        if self.wait > 0 {
            self.wait -= 1;
            return false;
        }
        self.step = (self.step * 2).clamp(2, 60);
        self.wait = self.step - 1;
        true
    }
}
pub fn watch() {
    pressure::watch();
    let _ = thread::Builder::new()
        .name("wing-hosts".into())
        .spawn(watch_hosts);
    let _ = thread::Builder::new().name("wing-health".into()).spawn(|| {
        let Ok(home) = data() else { return };
        let Ok(exe) = env::current_exe() else { return };
        let Some(root) = exe.parent() else { return };
        let mut t = 0;
        let mut search = Retry::default();
        loop {
            let paused = home.join("maintenance.paused").exists();
            let waiting = home.join("search-pending");
            if search.due(!paused && waiting.exists() && state(BROKER).is_some()) {
                match search_apply(root, &home, true) {
                    Ok(()) => drop(fs::remove_file(&waiting)),
                    Err(e) => note(&home, &format!("Search stays with Windows for now: {e}")),
                }
            }
            if !home.join("maintenance.paused").exists() && t % 5 == 0 {
                if let Err(e) = optimize(root, &home, false) {
                    if t == 0 {
                        note(&home, &e)
                    }
                }
            } else {
                let _ = persist(root, &home, false);
            }
            t += 1;
            thread::sleep(Duration::from_secs(60));
        }
    });
}
pub fn command(root: &Path, home: &Path, a: &[String]) -> Option<Res<()>> {
    if let Some(result) = history::command(home, a).or_else(|| detail::command(home, a)) {
        return Some(result);
    }
    let op = a.first()?.as_str();
    if op == "memory" {
        return Some(match a.get(1).map(String::as_str) {
            Some("report") | None if a.len() <= 2 => pressure::show(home, false),
            Some("recover") if a.len() == 2 => pressure::care::recover(home),
            _ => Err("aw memory [report|recover]".into()),
        });
    }
    if op == "care" {
        return Some(pressure::care::command(home, &a[1..]));
    }
    if a.len() == 2 && op == "optimize" && a[1] == "user" {
        return Some(search_apply(root, home, false));
    }
    if a.len() == 2 && op == "restore" && a[1] == "search" {
        return Some(restore_search(home));
    }
    if a.len() != 1 {
        return None;
    }
    Some(match op {
        "ram" | "handles" => pressure::show(home, op == "handles"),
        "health" => persist(root, home, true).map(|s| println!("{s}")),
        "optimize" => optimize(root, home, true),
        "benchmark" => benchmark(root, home),
        "__probe" => search_test(root, home, 120),
        "__reduce" => search_apply(root, home, true),
        "__remove" => restore_search(home).and_then(|_| {
            if state(BROKER).is_some() {
                request("remove")
            } else {
                Ok(())
            }
        }),
        "__pause-health" => fs::write(home.join("maintenance.paused"), b"1").map_err(ioerr),
        "__resume-health" => {
            let p = home.join("maintenance.paused");
            if p.exists() {
                fs::remove_file(p).map_err(ioerr)
            } else {
                Ok(())
            }
        }
        "__search-owned" => {
            println!("{}", search_enabled(home));
            Ok(())
        }
        _ => return None,
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_slow_index_is_asked_less_and_less_often() {
        let mut r = Retry::default();
        assert!(!r.due(false));
        let tries: Vec<u32> = (0..200).filter(|_| r.due(true)).collect();
        assert_eq!(tries, [0, 2, 6, 14, 30, 62, 122, 182]);
        assert!(!r.due(false));
        assert!(r.due(true), "a new request starts over");
    }
    #[test]
    fn a_damaged_search_record_still_brings_windows_search_back() {
        let home = env::temp_dir().join(format!("wing-search-{}", std::process::id()));
        fs::create_dir_all(&home).unwrap();
        let record = home.join("search-owner.json");
        let asked = std::cell::Cell::new(0);
        let ask = || {
            asked.set(asked.get() + 1);
            Ok(())
        };
        restore_with(&home, ask).unwrap();
        assert_eq!(asked.get(), 0, "Wing had not replaced it");
        for damage in [&[0u8; 40][..], b"{\"active\":tr"] {
            fs::write(&record, damage).unwrap();
            assert!(restore_with(&home, || Err("busy".into())).is_err());
            assert!(record.exists(), "kept for the next try");
            restore_with(&home, ask).unwrap();
            assert!(!record.exists());
        }
        assert_eq!(asked.get(), 2);
        keep(&record, &json!({"active":true})).unwrap();
        assert_eq!(load(&record)["active"], true);
        fs::remove_dir_all(home).unwrap();
    }
    #[test]
    fn denominator_and_pid_reuse() {
        let a = json!({"cpu_busy":1,"cpu_total":100,"wing":[{"start":4,"pid":5,"cpu_ticks":1}]});
        let mut b =
            json!({"cpu_busy":26,"cpu_total":200,"wing":[{"start":5,"pid":5,"cpu_ticks":50}]});
        delta(&a, &mut b);
        assert_eq!(b["system_cpu_pct"], 25.0);
        assert_eq!(b["wing_cpu_pct"], 0.0);
    }
}
