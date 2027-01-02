//! Wing's public command line. No shell parsing, registry redirection or elevation.
#[cfg(windows)]
use std::os::windows::process::CommandExt;
use std::{
    collections::BTreeMap,
    env, fs,
    path::{Path, PathBuf},
    process::{Command, ExitCode},
};
mod chords;
#[cfg(windows)]
mod handoff;
#[cfg(windows)]
mod health;
#[cfg(windows)]
mod diet;
#[cfg(windows)]
mod power;
#[cfg(windows)]
mod index;
#[cfg(windows)]
mod keys;
mod place;
#[cfg(windows)]
mod retire;
#[cfg(windows)]
mod system;
#[cfg(test)]
#[path = "../integrations/wing_search.rs"]
mod wing_search;
const HELP: &str = concat!(
    "Achmage Wing ",
    env!("CARGO_PKG_VERSION"),
    " • Windows 10 1809+ / 11 x64
aw power [status|normal|saver|extreme|restore|panel|vendors-on|vendors-off]\naw memory [report|recover]\naw diet [scan|report|panel|restore] [--json]
aw diet apply --review SHA256 --selection id,id [--json]
aw ram detail [SNAPSHOT.rmp] [--json] | leaks [hourly] [--json] | compare [baseline] [--json]
aw insights             Memory, snapshots and growth history
aw care [auto-on|auto-off|quiet-on|quiet-off|restart-dropbox]
aw ram | handles | health | dashboard | optimize [user] | benchmark | restore search | search TEXT | finish | finish-pca
aw settings | defaults | start | status | doctor [--objects] | check | repair | off | rescue
aw files [PATH] | lookup | find TEXT [--in FOLDER] | note [FILE] | calc | photo [FILE] | media [FILE]
aw shot [screen] | rec start | rec stop | monitor | left | right | swap
aw plan COMMAND ...     Show the launch target without starting it"
);
type Options = BTreeMap<String, String>;
fn parse(text: &str) -> Options {
    text.lines()
        .filter_map(|l| l.trim_start_matches('\u{feff}').trim().split_once('='))
        .map(|(k, v)| (k.trim().to_owned(), v.trim().to_owned()))
        .collect()
}
fn on(cfg: &Options, k: &str) -> bool {
    cfg.get(k).is_some_and(|v| v == "1")
}
fn data() -> Result<PathBuf, String> {
    Ok(
        PathBuf::from(env::var_os("LOCALAPPDATA").ok_or("LOCALAPPDATA missing")?)
            .join("Achmage")
            .join("Wing"),
    )
}
fn escape(s: &str) -> String {
    s.as_bytes()
        .iter()
        .map(|&b| {
            if b.is_ascii_alphanumeric() || b"-._~".contains(&b) {
                (b as char).to_string()
            } else {
                format!("%{b:02X}")
            }
        })
        .collect()
}
#[derive(Debug, PartialEq)]
struct Launch {
    feature: &'static str,
    exe: &'static str,
    args: Vec<String>,
    wait: bool,
}
fn plan(a: &[String]) -> Result<Launch, String> {
    let op = a.first().map(String::as_str).unwrap_or("");
    let tail = a.get(1..).unwrap_or_default();
    let mut args = tail.to_vec();
    let (feature, exe, wait) = match (op, tail.len()) {
        ("files", 0..=1) => ("files", "files/rustyfiles.exe", false),
        ("lookup", 0) => {
            args = vec!["--quick-search".into()];
            ("files", "files/rustyfiles.exe", false)
        }
        ("find", 1 | 3) => {
            let q = &tail[0];
            if q.trim().is_empty() || q.chars().any(char::is_control) {
                return Err("Enter a search term".into());
            }
            let root = if tail.len() == 3 {
                if tail[1] != "--in" || tail[2].is_empty() {
                    return Err("Usage: aw find TEXT [--in FOLDER]".into());
                }
                let p = std::path::absolute(&tail[2]).map_err(|e| e.to_string())?;
                if !p.is_dir() {
                    return Err("Search folder not found".into());
                }
                p.to_string_lossy().into_owned()
            } else {
                String::new()
            };
            args = vec![format!(
                "search-ms:query={}&crumb=location:{}",
                escape(q),
                escape(&root)
            )];
            ("files", "files/rustyfiles.exe", false)
        }
        ("note" | "calc" | "media", 0..=1) => {
            if op == "calc" && !tail.is_empty() {
                return Err("Usage: aw calc".into());
            }
            let (feat, verb) = match op {
                "note" => ("note", "notepad"),
                "media" => ("media", "player"),
                _ => ("calc", "calc"),
            };
            args.insert(0, verb.into());
            (feat, "apps/wintools.exe", false)
        }
        ("photo", 0..=1) => ("photo", "apps/photoview.exe", false),
        ("shot", 0) => {
            args = vec!["--clip".into()];
            ("shot", "capture/wing-capture.exe", false)
        }
        ("shot", 1) if tail[0] == "screen" => {
            args = vec!["--shot".into()];
            ("shot", "capture/wing-capture.exe", false)
        }
        ("__recordkey", 0) => {
            args = vec!["--record-key".into()];
            ("record", "capture/wing-capture.exe", false)
        }
        ("rec", 1) if tail[0] == "start" => {
            args = vec!["--clip".into(), "video".into()];
            ("record", "capture/wing-capture.exe", false)
        }
        ("rec", 1) if tail[0] == "stop" => {
            args = vec!["--stop".into()];
            ("record", "capture/wing-capture.exe", true)
        }
        ("monitor", 0) => ("argus", "apps/Argus.exe", false),
        ("left" | "right" | "swap", 0) => {
            args = if op == "swap" {
                vec!["swap-vertical-workspaces".into()]
            } else {
                vec!["focus".into(), op.into()]
            };
            ("wm", "wm/lwm.exe", true)
        }
        _ => return Err(HELP.into()),
    };
    if matches!(op, "files" | "note" | "photo" | "media") && !tail.is_empty() {
        if op == "files"
            && matches!(
                tail[0].as_str(),
                "shell:MyComputerFolder" | "shell:RecycleBinFolder" | "shell:HomeFolder"
            )
        {
            // Windows has no folder by the name "shell:HomeFolder" and opens Documents for it.
            // RustyFiles knows its Home by the id that Windows 11 gives to the one in Explorer.
            if tail[0] == "shell:HomeFolder" {
                args = vec!["::{f874310e-b6b7-47dc-bc84-b9e6b38f5903}".into()];
            }
            return Ok(Launch {
                feature,
                exe,
                args,
                wait,
            });
        }
        if tail[0].starts_with('-') || tail[0].trim().is_empty() {
            return Err("Use a path, not a program option.".into());
        }
        let path = std::path::absolute(&tail[0]).map_err(|e| e.to_string())?;
        if op == "files" && path.is_file() {
            args.insert(0, "--select".into());
        }
        *args.last_mut().unwrap() = path.to_string_lossy().into_owned();
    }
    Ok(Launch {
        feature,
        exe,
        args,
        wait,
    })
}
fn status(cmd: &mut Command) -> Result<(), String> {
    let result = cmd.status().map_err(|e| e.to_string())?;
    match result.code() {
        Some(0) => Ok(()),
        // The user closed the window with the features. Setup must not call that a failure.
        Some(2) => std::process::exit(2),
        _ => Err(format!("Component exited with {result}")),
    }
}
fn manage(root: &Path, a: &[String]) -> Result<(), String> {
    let host = PathBuf::from(env::var_os("SystemRoot").ok_or("Windows missing")?)
        .join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
    #[cfg(debug_assertions)]
    let host = env::var_os("WING_DEV_PWSH")
        .map(PathBuf::from)
        .unwrap_or(host);
    if !host.is_file() {
        return Err("Wing runtime missing. Repair the installation.".into());
    }
    let mut cmd = Command::new(host);
    cmd.env("POWERSHELL_TELEMETRY_OPTOUT", "1")
        .env("POWERSHELL_UPDATECHECK", "Off");
    cmd.args([
        "-NoProfile",
        "-NonInteractive",
        "-Sta",
        "-ExecutionPolicy",
        "RemoteSigned",
        "-File",
    ])
    .arg(root.join("wing.ps1"))
    .arg(&a[0]);
    if a.len() == 2 && a[0] == "apply" {
        cmd.arg("-Selection").arg(&a[1]);
    } else if a.len() == 2 {
        cmd.arg(if a[0] == "unregister" { "-All" } else { "-Objects" });
    }
    status(place::at_home(&mut cmd))
}
fn run(mut a: Vec<String>) -> Result<(), String> {
    let op = a.first().map(String::as_str).unwrap_or("help");
    match op {
        "help" | "--help" | "-h" => {
            println!("{HELP}");
            return Ok(());
        }
        "--version" => {
            println!("Achmage Wing {}", env!("CARGO_PKG_VERSION"));
            return Ok(());
        }
        "plan" => {
            a.remove(0);
            println!("{:?}", plan(&a)?);
            return Ok(());
        }
        _ => {}
    }
    let root = env::current_exe()
        .map_err(|e| e.to_string())?
        .parent()
        .unwrap()
        .to_path_buf();
    #[cfg(windows)]
    if op=="power" {return power::run(&root,&a[1..])}
    #[cfg(windows)]
    if matches!(op, "diet" | "insights") {
        return diet::run(&root, &a);
    }
    #[cfg(windows)]
    if let Some(result) = health::command(&root, &data()?, &a) {
        return result;
    }
    if (matches!(
        op,
        "start"
            | "repair"
            | "heal"
            | "check"
            | "off"
            | "rescue"
            | "settings"
            | "defaults"
            | "doctor"
            | "status"
            | "install"
            | "configure"
            | "unregister"
            | "stage"
            | "recover"
            | "finish"
            | "finish-pca"
            | "retire"
            | "dashboard"
    ) && a.len() == 1)
        || (op == "doctor" && a.len() == 2 && a[1] == "--objects")
        || (op == "unregister" && a.len() == 2 && a[1] == "--all")
    {
        return manage(&root, &a);
    }
    if op == "__apply" {
        if a.len() != 2 || a[1].len() != 24 || !a[1].bytes().all(|b| matches!(b, b'0' | b'1')) {
            return Err("Invalid settings selection".into());
        }
        return manage(&root, &["apply".to_string(), a[1].clone()]);
    }
    let home = data()?;
    let cfg =
        parse(&fs::read_to_string(home.join("wing.ini")).map_err(|_| "Run aw settings first.")?);
    #[cfg(windows)]
    if op == "search" && a.len() == 2 && !a[1].trim().is_empty() {
        print!("{}", index::ask(&root, &home, &cfg, &a[1])?);
        return Ok(());
    }
    #[cfg(windows)]
    if op == "__keys" {
        return keys::run(&cfg);
    }
    #[cfg(windows)]
    if op == "__guard" {
        return keys::guard(&home, &root);
    }
    #[cfg(windows)]
    if op == "__stopkeys" {
        return keys::stop();
    }
    let app = plan(&a)?;
    if !on(&cfg, app.feature) {
        return Err(format!("{} disabled. See aw settings.", app.feature));
    }
    if op == "swap" && cfg.get("layout").map(String::as_str) != Some("stacked") {
        return Err("Swap requires two vertically stacked screens.".into());
    }
    let path = root.join(app.exe);
    if !path.is_file() {
        return Err(format!(
            "Missing component: {}. Repair the installation.",
            app.exe
        ));
    }
    let mut cmd = Command::new(path);
    // Portable Argus reads APPDATA/<identifier>/settings.json. Scope it to this child only.
    if app.feature == "argus" {
        let roaming = home.join("argus").join("roaming");
        let config = roaming.join("dev.argus.taskmanager");
        fs::create_dir_all(&config).map_err(|e| e.to_string())?;
        let settings = config.join("settings.json");
        if !settings.exists() {
            use std::io::Write;
            let mut file = fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(settings)
                .map_err(|e| e.to_string())?;
            file.write_all(br#"{"closeToTray":false,"trayVisible":false}"#)
                .map_err(|e| e.to_string())?;
        }
        // The protected Task Manager copy and portable Argus both read Wing's
        // sample from the real LocalAppData. Only the portable preferences move.
        cmd.env("APPDATA", roaming);
    }
    if app.feature == "files" {
        // Isolated instances normally skip indexing. Wing explicitly owns its local index.
        #[cfg(windows)]
        index::environment(&mut cmd, &home, &cfg);
        #[cfg(not(windows))]
        cmd.env("RUSTYFILES_CONFIG_DIR", home.join("files"))
            .env("RUSTYFILES_INSTANCE", "AchmageWing")
            .env("RUSTYFILES_INDEX", "1")
            .env_remove("RUSTYFILES_NO_INDEX")
            .env_remove("RUSTYFILES_INDEX_ROOTS");
    }
    cmd.args(&app.args)
        .env("WING_DATA", &home)
        .env(
            "WING_NAME_INDEX",
            if on(&cfg, "name_index") { "1" } else { "0" },
        )
        .env(
            "LEOPARDWM_PIPE_SCOPE",
            cfg.get("scope").ok_or("No session scope")?,
        );
    #[cfg(windows)]
    cmd.creation_flags(0x08000000);
    if app.wait {
        status(&mut cmd)
    } else {
        #[cfg(windows)]
        index::detach_output();
        // An app that is already open is reached through a second copy of itself. Pass on the right
        // to come to the front, or its window stays where it was.
        #[cfg(windows)]
        unsafe {
            use windows_sys::Win32::UI::WindowsAndMessaging::{AllowSetForegroundWindow, ASFW_ANY};
            AllowSetForegroundWindow(ASFW_ANY);
        }
        cmd.stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
            .map(|_| ())
            .map_err(|e| e.to_string())
    }
}
fn main() -> ExitCode {
    match run(env::args().skip(1).collect()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("Wing: {e}");
            ExitCode::FAILURE
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn p(a: &[&str]) -> Result<Launch, String> {
        plan(&a.iter().map(|s| s.to_string()).collect::<Vec<_>>())
    }
    #[test]
    fn file_picker() {
        assert_eq!(p(&["files"]).unwrap().exe, "files/rustyfiles.exe");
        assert_eq!(p(&["note", "한글 노트.txt"]).unwrap().args[0], "notepad");
    }
    #[test]
    fn search() {
        assert_eq!(p(&["lookup"]).unwrap().args, ["--quick-search"]);
        let x = p(&["find", "한 글&%#"]).unwrap();
        assert_eq!(
            x.args,
            ["search-ms:query=%ED%95%9C%20%EA%B8%80%26%25%23&crumb=location:"]
        );
        assert!(p(&["find", "a", "--in", "."]).unwrap().args[0].contains("%"));
        assert!(p(&["find", " "]).is_err());
    }
    #[test]
    fn home_is_a_place_that_windows_can_open() {
        assert_eq!(
            p(&["files", "shell:HomeFolder"]).unwrap().args,
            ["::{f874310e-b6b7-47dc-bc84-b9e6b38f5903}"]
        );
        for place in ["shell:MyComputerFolder", "shell:RecycleBinFolder"] {
            assert_eq!(p(&["files", place]).unwrap().args, [place]);
        }
    }
    #[test]
    fn reject() {
        for args in [
            &["calc", "extra"][..],
            &["__run", "regedit"],
            &["files", "--dock"],
            &["shot", "--install"],
            &["rec", "unknown"],
            &["swap", "x"],
        ] {
            assert!(p(args).is_err());
        }
    }
    #[test]
    fn dedicated_capture() {
        assert_eq!(p(&["rec", "start"]).unwrap().args, ["--clip", "video"]);
        let stop = p(&["rec", "stop"]).unwrap();
        assert_eq!(stop.args, ["--stop"]);
        assert!(stop.wait);
        let key = p(&["__recordkey"]).unwrap();
        assert_eq!(key.feature, "record");
        assert_eq!(key.exe, "capture/wing-capture.exe");
        assert_eq!(key.args, ["--record-key"]);
        assert!(!key.wait);
        assert!(p(&["__recordkey", "start"]).is_err());
        assert_eq!(p(&["shot"]).unwrap().args, ["--clip"]);
    }
    #[test]
    fn config() {
        let c = parse("\u{feff}wm=1\r\nfiles=0\n");
        assert!(on(&c, "wm"));
        assert!(!on(&c, "files"));
        assert!(!on(&c, "missing"));
    }
    #[test]
    fn navigation() {
        assert_eq!(p(&["swap"]).unwrap().args, ["swap-vertical-workspaces"]);
        assert_eq!(p(&["right"]).unwrap().args, ["focus", "right"]);
    }
}
