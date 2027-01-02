//! Native Smooth settings. Keep an edit in memory until the user applies or discards it.
use serde_json::Value;
use std::os::windows::process::CommandExt;
use std::sync::{Mutex, OnceLock};

pub fn available() -> bool {
    static WING: OnceLock<bool> = OnceLock::new();
    *WING.get_or_init(|| std::env::var_os("WING_DATA").is_some())
}
pub fn label(s: &str) -> &str {
    let (en, ko) = s.split_once('|').unwrap_or((s, s));
    if smooth_core::i18n::language_code() == "ko" { ko } else { en }
}
pub fn catalog() -> &'static [Value] {
    static ITEMS: OnceLock<Vec<Value>> = OnceLock::new();
    ITEMS.get_or_init(|| serde_json::from_str(include_str!("wing-features.json")).expect("Wing catalog"))
}
pub struct Draft {
    pub original: Vec<bool>,
    pub selected: Vec<bool>,
    pub stacked: bool,
}
impl Draft {
    pub fn changed(&self) -> bool { self.original != self.selected }
    fn load() -> Self {
        let raw = std::env::var_os("WING_DATA")
            .and_then(|p| std::fs::read_to_string(std::path::PathBuf::from(p).join("wing.ini")).ok())
            .unwrap_or_default();
        let val = |k: &str| raw.lines().filter_map(|s| s.split_once('=')).find(|(key,_)| *key == k).map(|(_,v)| v);
        let selected: Vec<bool> = catalog().iter().map(|f| val(f["key"].as_str().unwrap()) == Some("1")).collect();
        Self { original: selected.clone(), selected, stacked: val("layout") == Some("stacked") }
    }
    pub fn parent(&self, i: usize) -> Option<usize> {
        let name = catalog()[i]["needs"].as_str()?;
        if name.is_empty() { return None; }
        catalog().iter().position(|f| f["key"] == name)
    }
    pub fn enabled(&self, i: usize) -> bool {
        (self.stacked || catalog()[i]["stacked"] != true) && self.parent(i).is_none_or(|j| self.selected[j])
    }
    fn pack(&self) -> String {
        self.selected.iter().enumerate().map(|(i,x)| if *x && self.enabled(i) { '1' } else { '0' }).collect()
    }
}
pub fn draft() -> std::sync::MutexGuard<'static, Draft> {
    static STATE: OnceLock<Mutex<Draft>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(Draft::load())).lock().unwrap_or_else(|e| e.into_inner())
}
pub fn installed(key: &str) -> bool {
    available() && catalog().iter().position(|x| x["key"] == key).is_some_and(|i| draft().original[i])
}
/// Resolve only known Windows applications or trusted system executables.
/// Never replace a document shortcut or a program by its display name.
fn replacement(id: &str) -> Option<(&'static str, &'static str)> {
    let key = id.to_ascii_lowercase().replace('/', "\\");
    let system = std::env::var("SystemRoot").unwrap_or_else(|_| r"C:\Windows".into()).to_ascii_lowercase();
    let file = key.strip_prefix(&format!("{system}\\")).unwrap_or(&key);
    match file {
        "microsoft.windows.explorer" | "explorer.exe" => Some(("files","files")),
        "microsoft.windowsnotepad_8wekyb3d8bbwe!app" | "notepad.exe" | r"system32\notepad.exe" => Some(("note","note")),
        "microsoft.windowscalculator_8wekyb3d8bbwe!app" | "calc.exe" | r"system32\calc.exe" => Some(("calc","calc")),
        "microsoft.windows.photos_8wekyb3d8bbwe!app" => Some(("photo","photo")),
        "microsoft.zunemusic_8wekyb3d8bbwe!microsoft.zunemusic" | "microsoft.zunevideo_8wekyb3d8bbwe!microsoft.zunevideo" | "wmplayer.exe" => Some(("media","media")),
        "microsoft.screensketch_8wekyb3d8bbwe!app" | "snippingtool.exe" | r"system32\snippingtool.exe" => Some(("shot","shot")),
        r"system32\taskmgr.exe" | "taskmgr.exe" | "microsoft.windows.taskmanager" => Some(("argus","monitor")),
        _ => None,
    }
}

pub fn launch_for(st: &crate::state::State, id: &str) -> Option<&'static str> {
    if !available() { return None; }
    let direct = replacement(id);
    let app = st.app(id);
    let matched = direct.or_else(|| app.and_then(|a| replacement(&a.target))).or_else(|| {
        let link = st.shortcuts.iter().find(|s| s.file.eq_ignore_ascii_case(id) || s.id.eq_ignore_ascii_case(id))?;
        replacement(&link.program).or_else(|| replacement(&link.id))
    }).or_else(|| {
        // Imported Windows taskbar pins can outlive their source .lnk.
        let pinned = std::path::PathBuf::from(std::env::var_os("APPDATA")?)
            .join(r"Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\File Explorer.lnk");
        id.eq_ignore_ascii_case(&pinned.to_string_lossy()).then_some(("files","files"))
    });
    let (key, action) = matched?;
    installed(key).then_some(action)
}

#[test]
fn wing_routes_windows_identities_but_leaves_other_programs_alone() {
    for (id, action) in [
        ("Microsoft.Windows.Explorer","files"),
        (r"C:\Windows\System32\Taskmgr.exe","monitor"),
        ("Microsoft.WindowsNotepad_8wekyb3d8bbwe!App","note"),
        ("Microsoft.WindowsCalculator_8wekyb3d8bbwe!App","calc"),
        ("Microsoft.Windows.Photos_8wekyb3d8bbwe!App","photo"),
        ("Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic","media"),
        ("Microsoft.ScreenSketch_8wekyb3d8bbwe!App","shot"),
    ] {
        assert_eq!(replacement(id).unwrap().1,action);
    }
    for id in [r"D:\My Apps\notepad.exe",r"D:\Work\File Explorer.lnk","My Photos","ms-settings:defaultapps"] {
        assert!(replacement(id).is_none());
    }
}

pub fn act(command: &str, index: usize) -> std::io::Result<()> {
    use std::io::{Error,ErrorKind};
    let invalid = || Error::new(ErrorKind::InvalidInput,"Invalid Wing command");
    if !available() { return Err(invalid()); }
    let mut state = draft();
    match command {
        "toggle" => {
            if index < state.selected.len() && state.enabled(index) { state.selected[index] ^= true; }
            return Ok(());
        }
        "undo" => { state.selected = state.original.clone(); return Ok(()); }
        "apply" | "defaults" | "dashboard" | "diet" | "insights" | "optimize" | "restore-search" | "benchmark" | "files" | "note" | "photo" | "media" | "calc" | "monitor" | "off" | "rescue" | "shot" | "record" | "__recordkey" | "stop" => {}
        _ => return Err(invalid()),
    }
    let path = std::env::current_exe()?;
    let root = path.parent().and_then(|x| x.parent()).ok_or_else(invalid)?;
    let mut child = std::process::Command::new(root.join("aw.exe"));
    child.creation_flags(0x08000000);
    match command {
        "apply" => { child.arg("__apply").arg(state.pack()); }
        "restore-search" => { child.args(["restore","search"]); }
        "record" => { child.args(["rec", "start"]); }
        "stop" => { child.args(["rec", "stop"]); }
        _ => { child.arg(command); }
    }
    child.spawn()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn wing_catalog_and_dependencies() {
        assert_eq!(catalog().len(), 24);
        let mut d = Draft {selected:vec![true;24], original:vec![true;24], stacked:false};
        assert!(!d.enabled(5) && !d.enabled(6));
        d.selected[9] = false;
        assert!(!d.enabled(10) && !d.enabled(11));
        assert_eq!(&d.pack()[9..12], "000");
        assert!(d.changed());
        d.stacked = true;
        assert!(d.enabled(5) && d.enabled(6));
    }
}

fn wing_command() -> Option<std::process::Command> {
    let exe = std::env::current_exe().ok()?;
    let mut cmd = std::process::Command::new(exe.parent()?.parent()?.join("aw.exe"));
    cmd.creation_flags(0x08000000);
    Some(cmd)
}
pub fn show_file(path:&str) -> bool {
    std::path::Path::new(path).is_absolute() && wing_command().is_some_and(|mut cmd|cmd.args(["files",path]).status().is_ok_and(|s|s.success()))
}
pub fn search_files(q:&str, limit:usize) -> Vec<smooth_platform::files::Hit> {
    let Some(out)=wing_command().and_then(|mut c|c.args(["search",q]).output().ok()) else{return vec![]};
    if !out.status.success(){return vec![]}
    parse_results(&String::from_utf8_lossy(&out.stdout),limit)
}
fn parse_results(text:&str,limit:usize)->Vec<smooth_platform::files::Hit>{
    text.lines().skip(1).filter_map(|line|{
        let (kind,path)=line.split_once('\t')?;
        let p=std::path::Path::new(path);
        if !p.is_absolute() || !matches!(kind,"d"|"f") || path.chars().any(char::is_control){return None}
        Some(smooth_platform::files::Hit{name:p.file_name()?.to_string_lossy().into_owned(),path:path.to_owned(),folder:kind=="d"})
    }).take(limit).collect()
}
#[test]
fn wing_search_reply(){
    let x=parse_results("ready\nf\tC:\\보고서 최종.pdf\nd\tD:\\연구실\nf\tbad\n",8);
    assert_eq!(x.len(),2);
    assert_eq!(x[0].name,"보고서 최종.pdf");
    assert!(x[1].folder);
}
