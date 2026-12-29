//! Smooth owns the bar. A complete LeopardWM snapshot replaces the previous view atomically.
use serde_json::Value;
use std::{collections::{HashMap,HashSet}, fs::OpenOptions, io::{BufRead,BufReader,Read,Write}, os::windows::fs::OpenOptionsExt, sync::RwLock, time::Duration};

static HIDDEN:RwLock<Option<HashSet<u64>>> = RwLock::new(None);
pub fn with_hidden(f:impl FnOnce(&HashSet<u64>)){
    if let Ok(g)=HIDDEN.read(){if let Some(h)=g.as_ref(){f(h)}}
}
fn update(set:Option<HashSet<u64>>,wake:&impl Fn()){
    if let Ok(mut g)=HIDDEN.write(){
        if *g!=set{*g=set;drop(g);wake();}
    }
}
pub fn subscribe(wake:impl Fn()+Send+'static) {
    let Ok(scope)=std::env::var("LEOPARDWM_PIPE_SCOPE") else{return};
    if !matches!(std::env::var("WING_WM").as_deref(),Ok("1")) || scope.is_empty() || !scope.bytes().all(|b|b.is_ascii_alphanumeric()||b==b'-'){return}
    let name=format!(r"\\.\pipe\leopardwm_{}",scope.to_ascii_lowercase());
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
                update(Some(hidden),wake);last=pending.take();
            }
            "focused_window_changed"=>wake(),
            "workspace_snapshot_error"=>return None,
            _=>()
        }
    }
}
