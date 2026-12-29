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
        "apply" | "files" | "monitor" | "off" | "rescue" | "shot" | "record" | "stop" => {}
        _ => return Err(invalid()),
    }
    let path = std::env::current_exe()?;
    let root = path.parent().and_then(|x| x.parent()).ok_or_else(invalid)?;
    let mut child = std::process::Command::new(root.join("aw.exe"));
    child.creation_flags(0x08000000);
    match command {
        "apply" => { child.arg("__apply").arg(state.pack()); }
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
