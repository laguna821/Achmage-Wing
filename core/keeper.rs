//! Demand-start SCM helper. No command execution, arbitrary paths, PID control or client-supplied service names.
#![windows_subsystem = "windows"]
#![cfg_attr(windows, allow(dead_code))]
#[cfg(windows)]
mod system;
#[cfg(windows)]
mod maintenance {
    use super::system::*;
    use std::{
        env, fs,
        path::{Path, PathBuf},
        ptr::{null, null_mut},
    };
    use windows_sys::Win32::{
        Foundation::*,
        Security::{Authorization::*, DACL_SECURITY_INFORMATION},
        System::Services::*,
    };
    use winreg::{enums::*, RegKey};

    fn registry() -> Res<RegKey> {
        RegKey::predef(HKEY_LOCAL_MACHINE)
            .open_subkey_with_flags(POLICY, KEY_READ | KEY_WRITE)
            .map_err(|e| e.to_string())
    }
    fn pf() -> Res<PathBuf> {
        let p = RegKey::predef(HKEY_LOCAL_MACHINE)
            .open_subkey(r"SOFTWARE\Microsoft\Windows\CurrentVersion")
            .and_then(|k| k.get_value::<String, _>("ProgramFilesDir"))
            .map_err(|e| e.to_string())?;
        Ok(PathBuf::from(p))
    }
    fn target() -> Res<PathBuf> {
        Ok(pf()?.join(r"Achmage Wing Maintenance\wing-keeper.exe"))
    }
    fn secure_folder(path: &Path) -> Res<()> {
        use std::os::windows::fs::MetadataExt;
        if fs::symlink_metadata(path)
            .map_err(|e| e.to_string())?
            .file_attributes()
            & 0x400
            != 0
        {
            return Err("Unexpected redirect".into());
        }
        Ok(())
    }
    fn valid_sid(s: &str) -> bool {
        let fields: Vec<_> = s.split('-').collect();
        fields.len() == 8
            && s.starts_with("S-1-5-21-")
            && fields[4..]
                .iter()
                .all(|x| x.parse::<u32>().is_ok() && x.chars().all(|c| c.is_ascii_digit()))
    }
    fn install(sid: &str) -> Res<()> {
        if !valid_sid(sid) {
            return Err("Invalid maintenance owner".into());
        }
        let dest = target()?;
        let folder = dest.parent().unwrap();
        let scm = manager(SC_MANAGER_CREATE_SERVICE)?;
        let me = env::current_exe().map_err(|e| e.to_string())?;
        let key = RegKey::predef(HKEY_LOCAL_MACHINE)
            .create_subkey(POLICY)
            .map_err(|e| e.to_string())?
            .0;
        if let Ok(owner) = key.get_value::<String, _>("Owner") {
            if owner != sid {
                return Err("Maintenance belongs to another account".into());
            }
        }
        if state(BROKER).is_some() {
            return Err("Service already registered".into());
        }
        // Require a fresh directory owned by this elevated installation.
        fs::create_dir(folder).map_err(|e| e.to_string())?;
        secure_folder(folder)?;
        let result = (|| {
            let mut reader = fs::File::open(&me).map_err(|e| e.to_string())?;
            let mut out = fs::File::create_new(&dest).map_err(|e| e.to_string())?;
            std::io::copy(&mut reader, &mut out).map_err(|e| e.to_string())?;
            out.sync_all().map_err(|e| e.to_string())?;
            drop(out);
            key.set_value("Owner", &sid).map_err(|e| e.to_string())?;
            let svc = unsafe {
                CreateServiceW(
                    scm.0,
                    wide(BROKER).as_ptr(),
                    wide("Achmage Wing Maintenance").as_ptr(),
                    SERVICE_ALL_ACCESS,
                    SERVICE_WIN32_OWN_PROCESS,
                    SERVICE_DEMAND_START,
                    SERVICE_ERROR_NORMAL,
                    wide(&format!("\"{}\"", dest.display())).as_ptr(),
                    null(),
                    null_mut(),
                    null(),
                    null(),
                    null(),
                )
            };
            if svc.is_null() {
                return Err(last());
            }
            let svc = Sc(svc);
            // LocalSystem/admin own the service. The installing user may only query and request a fixed action.
            let acl = wide(&format!("D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;LCRPCC;;;{sid})"));
            let mut sd = null_mut();
            unsafe {
                if ConvertStringSecurityDescriptorToSecurityDescriptorW(
                    acl.as_ptr(),
                    SDDL_REVISION_1,
                    &mut sd,
                    null_mut(),
                ) == 0
                {
                    let e = last();
                    DeleteService(svc.0);
                    return Err(e);
                }
                let ok = SetServiceObjectSecurity(svc.0, DACL_SECURITY_INFORMATION, sd);
                let error = last();
                LocalFree(sd);
                if ok == 0 {
                    DeleteService(svc.0);
                    return Err(error);
                }
            }
            Ok(())
        })();
        if result.is_err() {
            let _ = fs::remove_file(dest.as_path());
            let _ = fs::remove_dir(folder);
        }
        result
    }
    fn change(s: &Sc, mode: u32) -> Res<()> {
        if !matches!(
            mode,
            SERVICE_AUTO_START | SERVICE_DEMAND_START | SERVICE_DISABLED
        ) {
            return Err("Unknown startup mode".into());
        }
        if unsafe {
            ChangeServiceConfigW(
                s.0,
                SERVICE_NO_CHANGE,
                mode,
                SERVICE_NO_CHANGE,
                null(),
                null(),
                null_mut(),
                null(),
                null(),
                null(),
                null(),
            )
        } == 0
        {
            Err(last())
        } else {
            Ok(())
        }
    }
    fn stop(s: &Sc) -> Res<()> {
        let st = status(s)?;
        if st.dwCurrentState == SERVICE_STOPPED {
            return Ok(());
        }
        if st.dwCurrentState != SERVICE_RUNNING || st.dwControlsAccepted & SERVICE_ACCEPT_STOP == 0
        {
            return Err("Service busy".into());
        }
        if unsafe { ControlService(s.0, SERVICE_CONTROL_STOP, &mut SERVICE_STATUS::default()) } == 0
        {
            return Err(last());
        }
        wait(s, SERVICE_STOPPED, 20).map(|_| ())
    }
    fn start(s: &Sc) -> Res<()> {
        let st = status(s)?;
        if st.dwCurrentState == SERVICE_STOP_PENDING {
            wait(s, SERVICE_STOPPED, 35)?;
        }
        if status(s)?.dwCurrentState == SERVICE_STOPPED
            && unsafe { StartServiceW(s.0, 0, null()) } == 0
        {
            return Err(last());
        }
        wait(s, SERVICE_RUNNING, 25).map(|_| ())
    }
    fn configure_search(key: &RegKey, name: &str, restore: bool) -> Res<()> {
        let root = RegKey::predef(HKEY_LOCAL_MACHINE);
        let path = format!(r"SYSTEM\CurrentControlSet\Services\{name}");
        let cfg = match root.open_subkey(&path) {
            Ok(c) => c,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(e) => return Err(e.to_string()),
        };
        let image: String = cfg.get_value("ImagePath").map_err(|e| e.to_string())?;
        if name == "Everything"
            && !image.eq_ignore_ascii_case(&format!(
                "\"{}\" -svc",
                pf()?.join(r"Everything\Everything.exe").display()
            ))
        {
            return Err("Unrecognized Everything service".into());
        }
        if name == "WSearch"
            && !image
                .to_ascii_lowercase()
                .contains(r"\system32\searchindexer.exe")
        {
            return Err("Unexpected search service".into());
        }
        let s = service(
            name,
            SERVICE_QUERY_STATUS | SERVICE_STOP | SERVICE_START | SERVICE_CHANGE_CONFIG,
        )?;
        let current: u32 = cfg.get_value("Start").map_err(|e| e.to_string())?;
        let saved = key.get_value::<u32, _>(name).ok();
        let marker = format!("{name}Running");
        let delay = format!("{name}Delay");
        let state = status(&s)?.dwCurrentState;
        if !matches!(state, SERVICE_RUNNING | SERVICE_STOPPED) {
            return Err(format!("{name} pending"));
        }
        if restore {
            if let Some(old) = saved {
                // A later administrator's change takes precedence.
                if current == SERVICE_DISABLED || current == old {
                    if current == SERVICE_DISABLED && old != current {
                        change(&s, old)?;
                    }
                    if old == SERVICE_AUTO_START {
                        let value = SERVICE_DELAYED_AUTO_START_INFO {
                            fDelayedAutostart: key.get_value::<u32, _>(&delay).unwrap_or(0) as i32,
                        };
                        if unsafe {
                            ChangeServiceConfig2W(
                                s.0,
                                SERVICE_CONFIG_DELAYED_AUTO_START_INFO,
                                (&value as *const SERVICE_DELAYED_AUTO_START_INFO).cast(),
                            )
                        } == 0
                        {
                            return Err(last());
                        }
                    }
                    if old != SERVICE_DISABLED && key.get_value::<u32, _>(&marker).unwrap_or(0) == 1
                    {
                        start(&s)?;
                    }
                }
                key.delete_value(name).map_err(|e| e.to_string())?;
                let _ = key.delete_value(marker);
                let _ = key.delete_value(delay);
            }
            return Ok(());
        }
        if saved.is_some() && current == SERVICE_DISABLED && state == SERVICE_STOPPED {
            return Ok(());
        }
        if saved.is_some() {
            return Err(format!("{name} policy changed outside Wing"));
        }
        if current == SERVICE_DISABLED && state == SERVICE_STOPPED {
            return Ok(());
        }
        if current != SERVICE_AUTO_START && current != SERVICE_DEMAND_START {
            return Err("Unsupported service mode".into());
        }
        key.set_value(&marker, &u32::from(state == SERVICE_RUNNING))
            .map_err(|e| e.to_string())?;
        key.set_value(
            &delay,
            &cfg.get_value::<u32, _>("DelayedAutoStart").unwrap_or(0),
        )
        .map_err(|e| e.to_string())?;
        key.set_value(name, &current).map_err(|e| e.to_string())?;
        stop(&s)?;
        change(&s, SERVICE_DISABLED)?;
        if status(&s)?.dwCurrentState != SERVICE_STOPPED {
            return Err("Stop not confirmed".into());
        }
        Ok(())
    }
    fn restore(key: &RegKey) -> Res<()> {
        let a = configure_search(key, "WSearch", true);
        let b = configure_search(key, "Everything", true);
        a.and(b)
    }
    fn should_recover(samples: u32, absent: usize, last: u64, at: u64) -> bool {
        samples >= 3 && absent >= 2000 && at.saturating_sub(last) >= 86400
    }
    fn same_quiet_host(ps: &[Proc], pid: u32, born: u64) -> bool {
        !setup_active(ps)
            && ps.iter().any(|p| {
                p.pid == pid && p.born == born && p.name == "svchost.exe" && p.session == 0
            })
    }
    fn pca(key: &RegKey) -> Res<()> {
        let s = service(
            "PcaSvc",
            SERVICE_QUERY_STATUS | SERVICE_STOP | SERVICE_START,
        )?;
        let st = status(&s)?;
        let pid = st.dwProcessId;
        if key.get_value::<u32, _>("RestartRequired").unwrap_or(0) == 1 {
            start(&s)?;
            let _ = key.delete_value("RestartRequired");
            return Ok(());
        }
        if st.dwCurrentState != SERVICE_RUNNING
            || st.dwControlsAccepted & SERVICE_ACCEPT_STOP == 0
            || !only_service(pid, "PcaSvc")
        {
            return Err("PcaSvc is not a dedicated stoppable host".into());
        }
        let ps = processes()?;
        let born = ps
            .iter()
            .find(|p| p.pid == pid && p.name == "svchost.exe")
            .ok_or("PcaSvc changed")?
            .born;
        let t = now();
        let last = key.get_value::<u64, _>("LastRestart").unwrap_or(0);
        if t.saturating_sub(last) < 86400
            || key.get_value::<u32, _>("Ineffective").unwrap_or(0) != 0
        {
            return Ok(());
        }
        let older = key.get_value::<u64, _>("SampleTime").unwrap_or(0);
        let same = key.get_value::<u64, _>("PcaBorn").ok() == Some(born);
        if same && t.saturating_sub(older) < 300 {
            return Ok(());
        }
        let mark = update_mark(&ps);
        let previous = key.get_value::<String, _>("UpdateStamp").ok();
        let stamp = format!("{mark:?}");
        let prior = if same && t.saturating_sub(older) <= 720 && previous.as_ref() == Some(&stamp) {
            key.get_value::<u32, _>("Samples").unwrap_or(0)
        } else {
            0
        };
        let refs = retention(&[pid])?.remove(&pid).ok_or("No PcaSvc sample")?;
        let count = if refs.absent >= 2000 && refs.exclusive >= 2000 {
            prior.saturating_add(1)
        } else {
            0
        };
        key.set_value("UpdateStamp", &stamp)
            .map_err(|e| e.to_string())?;
        key.set_value("PcaBorn", &born).map_err(|e| e.to_string())?;
        key.set_value("SampleTime", &t).map_err(|e| e.to_string())?;
        key.set_value("Samples", &count)
            .map_err(|e| e.to_string())?;
        key.set_value("InactiveLowerBound", &(refs.absent as u32))
            .map_err(|e| e.to_string())?;
        if !should_recover(count, refs.absent, last, t)
            || setup_active(&ps)
            || status(&s)?.dwProcessId != pid
            || !same_quiet_host(&processes()?, pid, born)
            || update_mark(&processes()?) != mark
            || !only_service(pid, "PcaSvc")
        {
            return Ok(());
        }
        key.set_value("LastRestart", &t)
            .map_err(|e| e.to_string())?;
        key.set_value("RestartRequired", &1u32)
            .map_err(|e| e.to_string())?;
        let stopped = stop(&s);
        let restarted = start(&s).or_else(|_| start(&s));
        restarted?;
        let _ = key.delete_value("RestartRequired");
        stopped?;
        std::thread::sleep(std::time::Duration::from_secs(2));
        let new_pid = status(&s)?.dwProcessId;
        if new_pid == 0
            || !only_service(new_pid, "PcaSvc")
            || status(&s)?.dwCurrentState != SERVICE_RUNNING
        {
            return Err("PcaSvc restarted but new host not verified".into());
        }
        let post = processes()?;
        let restarted_host = post
            .iter()
            .find(|p| {
                p.pid == new_pid && p.name == "svchost.exe" && p.session == 0 && p.born != born
            })
            .ok_or("PcaSvc host was not replaced")?;
        let new = retention(&[new_pid])?
            .remove(&new_pid)
            .ok_or("No post-recovery observation")?;
        if status(&s)?.dwProcessId != new_pid {
            return Err("PcaSvc changed after restart".into());
        }
        let old_commit = ps.iter().find(|p| p.pid == pid).map_or(0, |p| p.commit);
        let new_commit = restarted_host.commit;
        key.set_value("Samples", &0u32).map_err(|e| e.to_string())?;
        key.set_value("InactiveLowerBound", &(new.absent as u32))
            .map_err(|e| e.to_string())?;
        let summary = format!(
            "{t} PcaSvc targets {} -> {}, commit MiB {} -> {}",
            refs.unique,
            new.unique,
            old_commit >> 20,
            new_commit >> 20
        );
        key.set_value("LastResult", &summary)
            .map_err(|e| e.to_string())?;
        if new.absent >= refs.absent / 2 {
            key.set_value("Ineffective", &1u32)
                .map_err(|e| e.to_string())?
        }
        Ok(())
    }
    fn action(op: &str) -> Res<()> {
        let key = registry()?;
        match op {
            "pause" => {
                let result = configure_search(&key, "Everything", false)
                    .and_then(|_| configure_search(&key, "WSearch", false));
                if result.is_err() {
                    restore(&key)?;
                }
                result
            }
            "restore" => restore(&key),
            "observe" => pca(&key),
            "remove" => {
                restore(&key)?;
                let exe = target()?;
                let dir = exe.parent().unwrap();
                secure_folder(dir)?;
                let svc = service(BROKER, 0x10000)?;
                if unsafe { DeleteService(svc.0) } == 0 {
                    return Err(last());
                }
                drop(key);
                let _ = RegKey::predef(HKEY_LOCAL_MACHINE).delete_subkey(POLICY);
                // The SCM still has this executable mapped. Only the two fixed, protected paths may be retired.
                use windows_sys::Win32::Storage::FileSystem::*;
                unsafe {
                    if MoveFileExW(
                        wide(&exe.to_string_lossy()).as_ptr(),
                        null(),
                        MOVEFILE_DELAY_UNTIL_REBOOT,
                    ) == 0
                    {
                        return Err(last());
                    }
                    MoveFileExW(
                        wide(&dir.to_string_lossy()).as_ptr(),
                        null(),
                        MOVEFILE_DELAY_UNTIL_REBOOT,
                    );
                }
                Ok(())
            }
            _ => Err("Unsupported maintenance operation".into()),
        }
    }
    unsafe extern "system" fn handler(_: u32) {}
    unsafe extern "system" fn entry(n: u32, argv: *mut *mut u16) {
        let h = RegisterServiceCtrlHandlerW(wide(BROKER).as_ptr(), Some(handler));
        if h.is_null() {
            return;
        }
        let mut st = SERVICE_STATUS {
            dwServiceType: SERVICE_WIN32_OWN_PROCESS,
            dwCurrentState: SERVICE_RUNNING,
            ..Default::default()
        };
        SetServiceStatus(h, &st);
        let mut result = Err("No operation".to_string());
        if n == 2 {
            let cmd = *argv.add(1);
            let mut len = 0;
            while len < 12 && *cmd.add(len) != 0 {
                len += 1
            }
            if len < 12 {
                result = action(&String::from_utf16_lossy(std::slice::from_raw_parts(
                    cmd, len,
                )));
            }
        }
        st.dwCurrentState = SERVICE_STOPPED;
        if let Err(error) = result {
            if let Ok(k) = registry() {
                let _ = k.set_value("LastFailure", &format!("{} {error}", now()));
            }
            st.dwWin32ExitCode = 1066;
            st.dwServiceSpecificExitCode = 1;
        }
        SetServiceStatus(h, &st);
    }
    pub fn main() -> Res<()> {
        let args: Vec<_> = env::args().skip(1).collect();
        if let [cmd, sid] = args.as_slice() {
            if cmd == "install" {
                return install(sid);
            }
        }
        if !args.is_empty() || env::current_exe().ok() != Some(target()?) {
            return Err("Invalid service".into());
        }
        let mut name = wide(BROKER);
        let entries = [
            SERVICE_TABLE_ENTRYW {
                lpServiceName: name.as_mut_ptr(),
                lpServiceProc: Some(entry),
            },
            SERVICE_TABLE_ENTRYW::default(),
        ];
        if unsafe { StartServiceCtrlDispatcherW(entries.as_ptr()) } == 0 {
            Err(last())
        } else {
            Ok(())
        }
    }
    #[cfg(test)]
    mod tests {
        use super::*;
        #[test]
        fn scoped_owner() {
            assert!(valid_sid("S-1-5-21-123-456-789-1001"));
            assert!(!valid_sid("S-1-5-21-1-2-3-4)(A;;GA;;;WD)"));
        }
        #[test]
        fn service_identity_and_installers() {
            let host = Proc {
                pid: 91,
                born: 324,
                name: "svchost.exe".into(),
                ..Default::default()
            };
            assert!(same_quiet_host(std::slice::from_ref(&host), 91, 324));
            assert!(!same_quiet_host(std::slice::from_ref(&host), 91, 323));
            assert!(!same_quiet_host(
                &[
                    host,
                    Proc {
                        name: "setup.exe".into(),
                        ..Default::default()
                    }
                ],
                91,
                324
            ));
        }
        #[test]
        fn limits() {
            assert!(!should_recover(2, 5000, 0, 100000));
            assert!(should_recover(3, 2000, 0, 100000));
            assert!(!should_recover(3, 1999, 0, 100000));
            assert!(!should_recover(3, 3000, 99999, 100000));
        }
    }
}
fn main() {
    #[cfg(windows)]
    if maintenance::main().is_err() {
        std::process::exit(1)
    }
}
