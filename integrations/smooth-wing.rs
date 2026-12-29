//! Smooth owns the bar. A complete LeopardWM snapshot replaces the previous view atomically.
use serde_json::Value;
use std::{collections::{HashMap,HashSet}, fs::OpenOptions, io::{BufRead,BufReader,Read,Write}, os::windows::fs::OpenOptionsExt, sync::RwLock, time::Duration};

#[derive(Default, PartialEq)]
struct Snapshot {
    hidden: HashSet<u64>,
    homes: HashMap<u64, String>,
}
static SNAPSHOT: RwLock<Option<Snapshot>> = RwLock::new(None);
pub fn with_hidden(f: impl FnOnce(&HashSet<u64>)) {
    if let Ok(g) = SNAPSHOT.read() {
        if let Some(v) = g.as_ref() { f(&v.hidden); }
    }
}
fn update(set: Option<Snapshot>, wake: &impl Fn()) {
    if let Ok(mut g) = SNAPSHOT.write() {
        if *g != set { *g = set; drop(g); wake(); }
    }
}

#[derive(Clone)]
pub(crate) struct DisplayLabel {
    pub handle: isize, pub(crate) name: String, pub text: String,
    pub x: i32, pub y: i32, pub w: i32, pub h: i32,
}
static DISPLAYS: RwLock<Vec<DisplayLabel>> = RwLock::new(Vec::new());

fn labels(monitors: &[smooth_platform::util::Monitor], ko: bool) -> Vec<DisplayLabel> {
    if monitors.len() < 2 { return vec![]; }
    monitors.iter().enumerate().map(|(i, m)| {
        let n = m.name.rsplit("DISPLAY").next().and_then(|s| s.parse::<usize>().ok()).unwrap_or(i + 1);
        let dir = if monitors.len() == 2 {
            let other = &monitors[1 - i];
            if m.y + m.h <= other.y { "↑ " }
            else if other.y + other.h <= m.y { "↓ " }
            else if m.x + m.w <= other.x { "← " }
            else if other.x + other.w <= m.x { "→ " }
            else { "" }
        } else { "" };
        let unit = if ko { "화면" } else { "Display" };
        DisplayLabel { handle: m.id, name: m.name.clone(), text: format!("{dir}{unit} {n}"),
            x: m.x, y: m.y, w: m.w, h: m.h }
    }).collect()
}

pub fn set_displays(monitors: &[smooth_platform::util::Monitor]) {
    if std::env::var_os("WING_PROFILE").is_none() { return; }
    if let Ok(mut g) = DISPLAYS.write() {
        *g = labels(monitors, smooth_core::i18n::language_code() == "ko");
    }
}

fn resolve<'a>(displays: &'a [DisplayLabel], home: Option<&str>, physical: isize) -> Option<&'a DisplayLabel> {
    home.and_then(|name| displays.iter().find(|m| m.name.eq_ignore_ascii_case(name)))
        .or_else(|| displays.iter().find(|m| m.handle == physical))
}

/// Resolve a whole switch in one read so a monitor exchange cannot split a group.
pub(crate) fn membership(st: &crate::state::State) -> Option<(Vec<DisplayLabel>, Vec<isize>)> {
    let panels = DISPLAYS.read().ok()?;
    if panels.len() < 2 { return None; }
    let snapshot = SNAPSHOT.read().ok()?;
    let physical: HashMap<_, _> = st.wins.iter().map(|w| (w.hwnd, w.monitor)).collect();
    let homes = st.switch.iter().map(|hwnd| {
        let home = snapshot.as_ref().and_then(|v| v.homes.get(&(*hwnd as u64)));
        let monitor = physical.get(hwnd).copied().unwrap_or(st.main);
        resolve(&panels, home.map(String::as_str), monitor)
            .or_else(|| panels.iter().find(|p| p.handle == st.main))
            .unwrap_or(&panels[0]).handle
    }).collect();
    Some((panels.clone(), homes))
}

#[test]
fn wing_labels_follow_logical_display_even_for_parked_windows() {
    let monitor = |id, y| smooth_platform::util::Monitor {
        id, name: format!(r"\\.\DISPLAY{id}"), x: 0, y, w: 3440, h: 1440,
        scale: 1.5, primary: id == 2,
    };
    let panels = [monitor(2, 1440), monitor(1, 0)];
    let list = labels(&panels, true);
    assert_eq!(resolve(&list, Some(r"\\.\DISPLAY1"), 2).map(|d| d.text.as_str()), Some("↑ 화면 1"));
    assert_eq!(resolve(&list, None, 2).map(|d| d.text.as_str()), Some("↓ 화면 2"));
    assert!(labels(&panels[..1], true).is_empty());
}
// A command uses its own connection, separate from the subscription stream.
// A single worker coalesces rapid selections without blocking Smooth's UI.
type Selection = (isize, u32, std::time::Instant);
static SELECT: std::sync::OnceLock<std::sync::mpsc::Sender<Selection>> = std::sync::OnceLock::new();

fn start_selection_worker(name: String) {
    let (tx, rx) = std::sync::mpsc::channel::<Selection>();
    if SELECT.set(tx).is_err() { return; }
    std::thread::spawn(move || {
        while let Ok(first) = rx.recv() {
            let (hwnd, pid, at) = rx.try_iter().last().unwrap_or(first);
            if at.elapsed() > Duration::from_millis(500) { continue; }
            let _ = request_tile(&name, hwnd, pid);
        }
    });
}

fn request_tile(name: &str, hwnd: isize, pid: u32) -> Option<()> {
    let mut pipe = OpenOptions::new().read(true).write(true).security_qos_flags(0x10000).open(name).ok()?;
    let command = serde_json::json!({"type":"wing_activate","hwnd":hwnd as u64,"process_id":pid});
    writeln!(pipe, "{command}").ok()?;
    let mut reply = String::new();
    BufReader::new(pipe).take(4096).read_line(&mut reply).ok()?;
    (serde_json::from_str::<Value>(&reply).ok()?["status"] == "ok").then_some(())
}

pub fn activate_selected(hwnd: isize, pid: u32) {
    // Preserve native activation for dialogs, minimized windows and unmanaged
    // apps. A cloaked tile also needs its owning workspace to reveal it.
    smooth_platform::wins::activate(hwnd);
    if let Some(tx) = SELECT.get() {
        let _ = tx.send((hwnd, pid, std::time::Instant::now()));
    }
}

pub fn subscribe(wake:impl Fn()+Send+'static) {
    let Ok(scope)=std::env::var("LEOPARDWM_PIPE_SCOPE") else{return};
    if !matches!(std::env::var("WING_WM").as_deref(),Ok("1")) || scope.is_empty() || !scope.bytes().all(|b|b.is_ascii_alphanumeric()||b==b'-'){return}
    let name=format!(r"\\.\pipe\leopardwm_{}",scope.to_ascii_lowercase());
    start_selection_worker(name.clone());
    std::thread::spawn(move||loop{
        let _=follow(&name,&wake);
        update(None,&wake);
        std::thread::sleep(Duration::from_secs(2));
    });
}
fn follow(name:&str,wake:&impl Fn())->Option<()>{
    // Identification only. The server does not need impersonation rights.
    let mut pipe=OpenOptions::new().read(true).write(true).security_qos_flags(0x10000).open(name).ok()?;
    pipe.write_all(b"{\"type\":\"subscribe\",\"events\":[\"workspace_state\",\"focused_window\"]}\n").ok()?;
    let mut input=BufReader::new(pipe);
    let mut pending=None;
    let mut active=HashMap::<String,u64>::new();
    let mut windows=Vec::new();
    let mut last=None;
    let mut line=String::new();
    loop{
        line.clear();
        if input.by_ref().take(1_048_577).read_line(&mut line).ok()?==0||line.len()>1_048_576||!line.ends_with('\n'){return None}
        let obj:Value=serde_json::from_str(&line).ok()?;
        if obj["status"]=="subscribed"{continue}
        match obj["type"].as_str()? {
            "workspace_snapshot_begin"=>{
                let rev=obj["revision"].as_u64()?;
                if last.is_some_and(|v|v>=rev){return None}
                pending=Some(rev);active.clear();windows.clear();
            }
            "workspace_snapshot_chunk"=>{
                if pending?!=obj["revision"].as_u64()?{return None}
                for rec in obj["records"].as_array()?{
                    let mon=rec["monitor_device_name"].as_str()?.to_owned();
                    match rec["kind"].as_str()?{
                        "monitor"=>{active.insert(mon,rec["active_workspace_index"].as_u64()?);}
                        "window" if !rec["is_sticky"].as_bool()?=>{
                            if windows.len()>=100_000{return None}
                            windows.push((mon,rec["workspace_index"].as_u64()?,rec["hwnd"].as_u64()?));
                        }
                        _=>()
                    }
                }
            }
            "workspace_snapshot_end"=>{
                if pending?!=obj["revision"].as_u64()?{return None}
                let hidden=windows.iter().filter(|(mon,index,_)|active.get(mon).is_some_and(|v|v!=index)).map(|x|x.2).collect();
                let homes=windows.drain(..).map(|(device,_,hwnd)|(hwnd,device)).collect();
                update(Some(Snapshot { hidden, homes }),wake);last=pending.take();
            }
            "focused_window_changed"=>wake(),
            "workspace_snapshot_error"=>return None,
            _=>()
        }
    }
}
