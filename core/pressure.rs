//! The shortcut session is the sole writer. Diagnostics never grant authority
//! to close an app. All counters are tied to a process incarnation, not a name.
use super::*;
use crate::retire::automation;
use std::collections::{HashMap, VecDeque};
#[path = "amd.rs"]
mod amd;
#[path = "care.rs"]
pub(super) mod care;
#[path = "physical.rs"]
pub(super) mod physical;

const SNAP: &str = "ram-guard.json";
const PERIOD: u64 = 12;
const WINDOW: u64 = 300;
const HISTORY: usize = 24;
type Identity = (u32, u64);

#[derive(Default)]
struct Series {
    values: VecDeque<(u64, u32)>,
    incident: Option<&'static str>,
    peak: u32,
}
impl Series {
    fn push(&mut self, t: u64, n: u32) -> (u32, u64, Option<&'static str>) {
        if self
            .values
            .back()
            .is_some_and(|(prev, _)| t <= *prev || t - prev > PERIOD * 3)
        {
            *self = Self::default();
        }
        self.values
            .retain(|(at, _)| t.saturating_sub(*at) <= WINDOW);
        self.values.push_back((t, n));
        let &(start, baseline) = self.values.front().unwrap();
        let delta = n.saturating_sub(baseline);
        let rises = self
            .values
            .iter()
            .zip(self.values.iter().skip(1))
            .filter(|(a, b)| b.1 > a.1)
            .count();
        let reason = if n >= 100_000 {
            Some("extreme")
        } else if delta >= 8192
            || (delta >= 2048
                && rises >= 2
                && n >= baseline.saturating_add(baseline / 2)
                && t - start >= 2 * PERIOD)
        {
            Some("growth")
        } else if n >= 20_000
            && self.values.len() >= 3
            && self.values.iter().rev().take(3).all(|v| v.1 >= 20_000)
        {
            Some("sustained")
        } else {
            None
        };
        self.peak = self.peak.max(n);
        (delta, t - start, reason)
    }
}
#[derive(Default)]
struct Monitor {
    seen: HashMap<Identity, Series>,
    history: VecDeque<Value>,
    workers: automation::Orphans,
    collector: amd::Collector,
    care: care::Watch,
    burst_open: bool,
    tags: Value,
    checked: u64,
    holders: HashMap<Identity, Retention>,
    classes: HashMap<Identity, HashMap<String, u32>>,
    pca: Option<Identity>,
    scan: &'static str,
}
fn event_log(home: &Path) -> VecDeque<Value> {
    let mut out = VecDeque::new();
    // Only human-readable evidence is reloaded. No eligibility, commands or handles.
    for v in newest(home, SNAP, "live.json")["events"]
        .as_array()
        .into_iter()
        .flatten()
        .take(HISTORY)
    {
        if v.is_object() && v.to_string().len() < 768 {
            out.push_back(v.clone());
        }
    }
    out
}
fn status_for(p: &Proc, health: &Value, at: u64) -> Option<(u64, &'static str)> {
    let sample = health["pca_sample_time"].as_u64()?;
    if sample > at
        || at - sample > 360
        || health["pca_host"] != p.pid
        || health["pca_born"] != p.born
    {
        return None;
    }
    let absent = health["pca_references"]["inactive_estimate"].as_u64()?;
    (absent >= 2000).then_some((
        absent,
        match health["pca_recovery"].as_str() {
            Some("needs-permission") => "permission",
            Some("paused") => "paused",
            _ => "service",
        },
    ))
}
fn owner<'a>(p: &Proc, ps: &'a [Proc]) -> Option<&'a Proc> {
    ps.iter()
        .find(|q| p.parent != 0 && q.pid == p.parent && q.born > 0 && q.born < p.born)
}
impl Monitor {
    // Read process-object counts only. Never open or close somebody else's handles.
    // A full system table can be enormous during a leak. Fall back to cheap owner
    // counts before asking the kernel for that table.
    fn scan_owners(&mut self, ps: &[Proc], at: u64, trends: &[Value]) {
        if self.checked != 0 && at >= self.checked && at - self.checked < 120 {
            return;
        }
        self.checked = at;
        self.holders.clear();
        self.classes.clear();
        self.pca = None;
        if ps.iter().map(|p| p.handles as u64).sum::<u64>() > 1_000_000 {
            self.scan = "budget";
            return;
        }
        let ids: Vec<_> = ps
            .iter()
            .filter(|p| {
                p.pid != 0
                    && (p.handles >= 2000
                        || trends
                            .iter()
                            .any(|v| v["pid"] == p.pid && v["start"] == p.born))
            })
            .map(|p| p.pid)
            .collect();
        if ids.is_empty() {
            self.scan = "ok";
            return;
        }
        let mut groups = ObjectCounts::default();
        let refs = retention_snapshot(&ids, Some(&mut groups));
        let Ok(after) = processes() else {
            self.scan = "unavailable";
            return;
        };
        let pca = state("PcaSvc").map(|svc| svc.dwProcessId);
        for p in ps {
            if !after.iter().any(|q| q.pid == p.pid && q.born == p.born) {
                continue;
            }
            let id = (p.pid, p.born);
            if let Some(kinds) = groups.remove(&p.pid) {
                self.classes.insert(id, kinds);
            }
            let Some(&r) = refs.as_ref().ok().and_then(|all| all.get(&p.pid)) else {
                continue;
            };
            if Some(p.pid) == pca && only_service(p.pid, "PcaSvc") {
                self.pca = Some(id);
            }
            self.holders.insert(id, r);
        }
        self.scan = if refs.is_ok() { "ok" } else { "unavailable" };
    }
    fn remember(&mut self, row: Value) {
        self.history.push_front(row);
        self.history.truncate(HISTORY);
    }
    fn inspect(&mut self, ps: &[Proc], h: &Value, at: u64, paused: bool) -> Vec<Value> {
        let mut list = Vec::new();
        let mut next = HashMap::with_capacity(ps.len());
        for p in ps.iter().filter(|p| p.pid != 0 && p.born != 0) {
            let id = (p.pid, p.born);
            let mut trend = self.seen.remove(&id).unwrap_or_default();
            let (delta, elapsed, why) = trend.push(at, p.handles);
            let holder = self.holders.get(&id).copied();
            let absent = holder.map(|r| r.absent as u64).filter(|n| *n >= 2000);
            let pca = if self.pca == Some(id) && absent.is_some() {
                absent.map(|n| {
                    (
                        n,
                        if state(BROKER).is_some() {
                            "service"
                        } else {
                            "permission"
                        },
                    )
                })
            } else {
                None
            };
            let fallback =
                if self.scan != "ok" && h["pca_host"] == p.pid && only_service(p.pid, "PcaSvc") {
                    status_for(p, h, at)
                } else {
                    None
                };
            let pca = pca.or(fallback);
            let why = why.or_else(|| absent.or(pca.map(|a| a.0)).map(|_| "retained"));
            let previous = trend.incident;
            trend.incident = why;
            let action = if paused {
                "paused"
            } else if let Some((_, a)) = pca {
                a
            } else if p.name == "explorer.exe" && h["shell"] != p.pid {
                "explorer-check"
            } else if self.workers.tracking(p) {
                "idle-check"
            } else if let Some(a) = self.collector.action(p) {
                a
            } else {
                "observe"
            };
            if why.is_some() || previous.is_some() {
                let mut row = json!({"time":at,"name":p.name,"pid":p.pid,"start":p.born,
                    "handles":p.handles,"peak":trend.peak,"delta":delta,"seconds":elapsed,
                    "parent":owner(p,ps).map(|q|json!({"pid":q.pid,"name":q.name})),
                    "reason":why.unwrap_or("settled"),"action":action,
                    "inactive_min":absent.or(pca.map(|(count,_)|count)),
                    "process_handles":holder.map(|r|r.handles),"distinct_processes":holder.map(|r|r.unique),
                    "reference_time":if fallback.is_some(){h["pca_sample_time"].clone()}else{json!(self.checked)}});
                if pca.is_some() {
                    row["identity"] = json!("PcaSvc");
                }
                if let Some(types) = self.classes.get(&id) {
                    if let Some((name, count)) = types.iter().max_by_key(|(_, n)| **n) {
                        row["dominant"] = json!({"type":name,"count":count});
                    }
                }
                if why != previous {
                    self.remember(row.clone())
                }
                if why.is_some() {
                    list.push(row);
                }
            }
            next.insert(id, trend);
        }
        for ((pid, born), old) in std::mem::replace(&mut self.seen, next) {
            if old.incident.is_some() {
                let prior = self
                    .history
                    .iter()
                    .find(|v| v["pid"] == pid && v["start"] == born);
                let name = prior
                    .and_then(|v| v["name"].as_str())
                    .unwrap_or("")
                    .to_owned();
                self.remember(json!({"time":at,"pid":pid,"start":born,"name":name,"reason":"gone","peak":old.peak,"action":"not-observed"}));
            }
        }
        list.sort_by_key(|r| std::cmp::Reverse(r["handles"].as_u64().unwrap_or(0)));
        list
    }
    fn run(&mut self, home: &Path) -> Res<()> {
        let ps = processes()?;
        let mem = physical::capture(&ps)?;
        let at = now();
        let h = load(&home.join("health.json"));
        let enabled =
            || !home.join("maintenance.paused").exists() && !home.join("handoff.pending").exists();
        let paused = !enabled();
        let mut trends = history::trends(home, at);
        trends.retain(|v| {
            ps.iter()
                .any(|p| v["pid"] == p.pid && v["start"] == p.born && v["name"] == p.name)
        });
        self.scan_owners(&ps, at, &trends);
        for v in &mut trends {
            if let (Some(pid), Some(start)) = (v["pid"].as_u64(), v["start"].as_u64()) {
                v["kinds"] = json!(self.classes.get(&(pid as u32, start)));
            }
        }
        let care = self.care.update(
            &ps,
            home,
            at,
            mem["available"].as_u64().unwrap_or(u64::MAX),
            paused,
        );
        let is_burst = care["burst"].is_object();
        if is_burst && !self.burst_open {
            self.remember(json!({"time":at,"reason":"process-burst","details":care["burst"],"action":"observe"}));
        }
        self.burst_open = is_burst;
        let result = self
            .workers
            .tick(&ps, paused, || enabled() && idle())
            .or_else(|| {
                self.collector
                    .tick(&ps, &self.classes, self.checked, at, || enabled() && idle())
            });
        let mut alerts = self.inspect(&ps, &h, at, paused);
        if let Some(row) = result {
            for item in &mut alerts {
                if item["pid"] == row["pid"] && item["start"] == row["start"] {
                    item["action"] = row["action"].clone();
                }
            }
            self.remember(row);
        }
        if self.tags["time"]
            .as_u64()
            .is_none_or(|t| at < t || at - t >= 60)
        {
            self.tags = physical::tags().unwrap_or(Value::Null);
        }
        let mut top: Vec<_> = ps.iter().filter(|p| p.pid > 0 && p.handles > 0).collect();
        top.sort_by_key(|p| std::cmp::Reverse(p.handles));
        let high = top
            .iter()
            .take(6)
            .map(|p| {
                json!({"name":p.name,"pid":p.pid,"start":p.born,"handles":p.handles,
                "kinds":self.classes.get(&(p.pid,p.born))})
            })
            .collect::<Vec<_>>();
        let n = alerts.len();
        alerts.truncate(16);
        let out = json!({"schema":1,"time":at,"monitor_pid":std::process::id(),"paused":paused,"ram":mem,"care":care,
            "all_handles":ps.iter().map(|p|p.handles as u64).sum::<u64>(),
            "top":high,"count":n,"alerts":alerts,"events":self.history,"tags":self.tags,
            "reference_scan":{"status":self.scan,"time":self.checked},
            "trends":trends,"explorer":newest(home,"explorer-guard.json","explorer-live.json"),"maintenance":h["maintenance"]});
        history::tick(home, &ps, &out);
        publish(home, SNAP, "live.json", &out);
        Ok(())
    }
}
pub(super) fn watch() {
    let _ = thread::Builder::new().name("wing-ram".into()).spawn(|| {
        let Ok(home) = data() else { return };
        let mut monitor = Monitor {
            history: event_log(&home),
            ..Default::default()
        };
        loop {
            let tick = Instant::now();
            if let Err(e) = monitor.run(&home) {
                note(&home, &format!("memory capture: {e}"));
                monitor.seen.clear();
                monitor.workers = Default::default();
                monitor.collector = Default::default();
            }
            thread::sleep(
                Duration::from_secs(PERIOD)
                    .saturating_sub(tick.elapsed())
                    .max(Duration::from_secs(2)),
            );
        }
    });
}
pub(super) fn show(home: &Path, handles: bool) -> Res<()> {
    let saved = newest(home, SNAP, "live.json");
    let at = now();
    let fresh = saved["time"]
        .as_u64()
        .is_some_and(|v| at >= v && at - v <= 3 * PERIOD);
    let mut out = json!({"time":at,"monitor_time":saved["time"],"fresh":fresh,
        "last_events":saved["events"],"paused":home.join("maintenance.paused").exists()});
    if fresh {
        for k in [
            "trends",
            "alerts",
            "count",
            "top",
            "all_handles",
            "care",
            "explorer",
            "maintenance",
        ] {
            out[k] = saved[k].clone();
        }
    }
    out["power"] = json!(crate::power::mode(home));
    out["explorer_fresh"] = json!(saved["explorer"]["time"]
        .as_u64()
        .and_then(|t| at.checked_sub(t))
        .is_some_and(|d| d <= 155));
    if !handles {
        out["ram"] = physical::capture(&processes()?)?;
        out["tags"] = json!(physical::tags());
    }
    println!("{out}");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn candidate(id: u32, start: u64, n: u32) -> Proc {
        Proc {
            pid: id,
            born: start,
            handles: n,
            name: "sample".into(),
            ..Default::default()
        }
    }
    #[test]
    fn rising_handles_are_attributed_and_pid_reuse_resets() {
        let mut t = Monitor::default();
        for (at, n) in [(10, 2000), (22, 3300)] {
            assert!(t
                .inspect(&[candidate(2, 3, n)], &Value::Null, at, false)
                .is_empty());
        }
        let a = t.inspect(&[candidate(2, 3, 4200)], &Value::Null, 34, false);
        assert_eq!(a[0]["delta"], 2200);
        assert_eq!(a[0]["reason"], "growth");
        assert_eq!(a[0]["action"], "observe");
        assert!(t
            .inspect(&[candidate(2, 4, 4200)], &Value::Null, 46, false)
            .is_empty());
        assert_eq!(t.history[0]["reason"], "gone");
    }
    #[test]
    fn bounded_history_and_no_action_for_large_app() {
        let mut m = Monitor::default();
        for i in 1..=60 {
            let row = m.inspect(&[candidate(2, i, 6_000_000)], &Value::Null, 10 * i, false);
            assert_eq!(row[0]["action"], "observe");
        }
        assert_eq!(m.history.len(), HISTORY);
        assert_eq!(m.seen.len(), 1);
    }
    #[test]
    fn sustained_and_gaps() {
        let mut s = Series::default();
        assert!(s.push(0, 20_001).2.is_none());
        assert!(s.push(12, 20_002).2.is_none());
        assert_eq!(s.push(24, 20_002).2, Some("sustained"));
        assert!(s.push(124, 30_000).2.is_none());
        assert!(s.push(125, 300).2.is_none());
    }
    #[test]
    fn stale_or_reused_pca_not_attributed() {
        let h = json!({"pca_host":33,"pca_born":31,"pca_sample_time":100,"pca_recovery":"needs-permission","pca_references":{"inactive_estimate":7453}});
        let p = candidate(33, 31, 8200);
        assert_eq!(status_for(&p, &h, 110), Some((7453, "permission")));
        assert!(status_for(&p, &h, 500).is_none());
        assert!(status_for(&candidate(33, 42, 8200), &h, 110).is_none());
        assert!(status_for(&p, &h, 99).is_none());
    }
    #[test]
    fn process_references_and_parent_never_follow_reused_ids() {
        let mut m = Monitor::default();
        let mut p = candidate(2, 40, 3456);
        p.parent = 3;
        m.holders.insert(
            (2, 40),
            Retention {
                absent: 2600,
                unique: 3000,
                handles: 3400,
                ..Default::default()
            },
        );
        let a = m.inspect(&[p.clone(), candidate(3, 41, 3)], &Value::Null, 200, true);
        assert_eq!(a[0]["inactive_min"], 2600);
        assert_eq!(a[0]["reason"], "retained");
        assert_eq!(a[0]["action"], "paused");
        assert!(a[0]["parent"].is_null() && a[0]["identity"].is_null());
        assert!(m
            .inspect(&[candidate(2, 42, 3456)], &Value::Null, 212, false)
            .is_empty());
    }
    #[test]
    fn own_handle_classes_are_dynamic() {
        let mut classes = ObjectCounts::default();
        let pid = std::process::id();
        let _ = retention_snapshot(&[pid], Some(&mut classes));
        assert!(classes[&pid]["Process"] >= 1);
        assert!(classes[&pid].values().sum::<u32>() >= 10);
    }
    #[test]
    fn real_handle_growth_and_release_is_seen_without_killing_anyone() {
        use windows_sys::Win32::System::Threading::CreateEventW;
        struct Batch(Vec<HANDLE>);
        impl Drop for Batch {
            fn drop(&mut self) {
                for h in self.0.drain(..) {
                    unsafe {
                        CloseHandle(h);
                    }
                }
            }
        }
        let sample = || {
            processes()
                .unwrap()
                .into_iter()
                .find(|p| p.pid == std::process::id())
                .unwrap()
        };
        let mut m = Monitor::default();
        let mut events = Batch(Vec::new());
        let baseline = sample();
        m.inspect(std::slice::from_ref(&baseline), &Value::Null, 100, false);
        for t in [112, 124] {
            for _ in 0..1536 {
                let h = unsafe { CreateEventW(std::ptr::null(), 0, 0, std::ptr::null()) };
                assert!(!h.is_null());
                events.0.push(h);
            }
            let alerts = m.inspect(&[sample()], &Value::Null, t, false);
            if t == 124 {
                assert_eq!(alerts[0]["pid"], baseline.pid);
                assert_eq!(alerts[0]["reason"], "growth");
            }
        }
        drop(events);
        assert!(m.inspect(&[sample()], &Value::Null, 136, false).is_empty());
        assert_eq!(m.history[0]["reason"], "settled");
    }
}
