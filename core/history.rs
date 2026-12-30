//! Bounded five-minute observations. A boot, clock discontinuity or sampling
//! gap starts a fresh trend. No observed process is ever a shutdown target.
use super::*;
use std::cell::Cell;
#[path = "history_roles.rs"]
mod roles;

const STEP: u64 = 300;
const DAY: u64 = 86_400;
const MIB: i64 = 1 << 20;
const WINDOWS: [u64; 5] = [1, 6, 24, 72, 168];
const RAW_LIMIT: u64 = 2 << 20;
const SUMMARY_LIMIT: u64 = 192 << 10;

fn number(x: &Value, key: &str) -> u64 {
    x[key].as_u64().unwrap_or(0)
}
fn time(x: &Value) -> u64 {
    number(x, "time")
}

fn read(path: &Path, limit: u64) -> Value {
    use std::io::Read;
    let mut data = Vec::new();
    if fs::File::open(path)
        .and_then(|f| f.take(limit + 1).read_to_end(&mut data))
        .is_err()
        || data.len() as u64 > limit
    {
        return Value::Null;
    }
    serde_json::from_slice::<Value>(&data)
        .ok()
        .filter(|v| v["schema"] == 1 && time(v) > 0)
        .unwrap_or(Value::Null)
}

fn raw(dir: &Path, slot: u64) -> PathBuf {
    dir.join(format!("raw-{:04}.json", slot % (7 * DAY / STEP + 1)))
}
fn hour(dir: &Path, slot: u64) -> PathBuf {
    dir.join(format!("hour-{:03}.json", slot % (30 * 24 + 1)))
}

fn sample(ps: &[Proc], s: &Value) -> Value {
    let at = time(s);
    let uptime = unsafe { GetTickCount64() } / 1000;
    let mut totals = s["ram"].clone();
    totals["handles"] = s["all_handles"].clone();
    for k in ["d2d_paged", "d2d_count", "file_np", "iofe_np"] {
        if !s["tags"][k].is_null() {
            totals[k] = s["tags"][k].clone()
        }
    }
    let (rows, groups) = roles::collect(ps);
    json!({"schema":1,"time":at,"boot":at.saturating_sub(uptime),"uptime":uptime,
        "totals":totals,"rows":rows,"groups":groups})
}
fn fresh() -> Res<Value> {
    let ps = processes()?;
    let mem = pressure::physical::capture(&ps)?;
    let handles = ps.iter().map(|p| u64::from(p.handles)).sum::<u64>();
    Ok(sample(
        &ps,
        &json!({"time":now(),"ram":mem,"tags":pressure::physical::tags(),"all_handles":handles}),
    ))
}
fn same_boot(prev: &Value, sample: &Value) -> bool {
    number(prev, "boot") > 0
        && number(prev, "boot").abs_diff(number(sample, "boot")) <= 5
        && number(prev, "uptime") <= number(sample, "uptime")
        && time(prev) <= time(sample)
}
fn start(prev: &Value, sample: &mut Value, interrupted: bool) {
    let t = time(sample);
    let continuation = !interrupted
        && same_boot(prev, sample)
        && number(prev, "start") != 0
        && t > time(prev)
        && t - time(prev) <= STEP + 90
        && t / STEP == time(prev) / STEP + 1;
    if continuation {
        sample["start"] = prev["start"].clone();
        sample["sample_count"] = json!(number(prev, "sample_count").saturating_add(1));
    } else {
        sample["start"] = json!(t);
        sample["sample_count"] = json!(1);
    }
}
fn prior(dir: &Path, current: &Value, steps: u64) -> Option<Value> {
    let slot = (time(current) / STEP).checked_sub(steps)?;
    if slot < number(current, "start") / STEP {
        return None;
    }
    let old = read(&raw(dir, slot), RAW_LIMIT);
    (time(&old) / STEP == slot && old["start"] == current["start"] && same_boot(&old, current))
        .then_some(old)
}
fn value_delta(old: &Value, current: &Value) -> Option<i64> {
    current.as_i64()?.checked_sub(old.as_i64()?)
}
fn deltas(old: &Value, current: &Value) -> Value {
    let mut out = json!({});
    if let Some(m) = current.as_object() {
        for (k, v) in m {
            if let Some(d) = value_delta(&old[k], v) {
                out[k] = json!(d)
            }
        }
    }
    out
}
fn group_deltas(old: &Value, current: &Value) -> Value {
    let mut out = json!({});
    if let Some(m) = current.as_object() {
        for (k, v) in m {
            if old[k].is_array() {
                out[k] = json!({"ram":value_delta(&old[k][0],&v[0]),"commit":value_delta(&old[k][1],&v[1]),
                      "handles":value_delta(&old[k][2],&v[2]),"count":value_delta(&old[k][3],&v[3])});
            }
        }
    }
    out
}
fn changes(older: &Value, current: &Value) -> Vec<Value> {
    let mut result = Vec::new();
    let Some(rows) = current["rows"].as_object() else {
        return Vec::new();
    };
    for (key, v) in rows {
        let before = &older["rows"][key];
        if before[0] != v[0] {
            continue;
        }
        let (Some(ram), Some(commit), Some(handles)) = (
            value_delta(&before[1], &v[1]),
            value_delta(&before[2], &v[2]),
            value_delta(&before[3], &v[3]),
        ) else {
            continue;
        };
        if ram < MIB && commit < MIB && handles < 10 {
            continue;
        }
        let score = (commit / MIB).max(ram / MIB).max(handles / 4);
        result.push((score, key, v, ram, commit, handles));
    }
    result.sort_unstable_by_key(|x| std::cmp::Reverse(x.0));
    result.into_iter().take(8).map(|(_,key,v,ram,commit,handles)|{
        let before=&older["rows"][key];
        let (pid,born)=identity(key);
        json!({"pid":pid,"start":born,"name":v[0],"ram_delta_mib":ram/MIB,"commit_delta_mib":commit/MIB,
            "handle_delta":handles,"read_delta":value_delta(&before[4],&v[4]),"write_delta":value_delta(&before[5],&v[5]),
            "cpu_delta_100ns":value_delta(&before[6],&v[6])})
    }).collect()
}

fn identity(id: &str) -> (u32, u64) {
    let (pid, born) = id.split_once(':').unwrap_or_default();
    (
        pid.parse().unwrap_or_default(),
        born.parse().unwrap_or_default(),
    )
}
fn windows(dir: &Path, current: &Value) -> Vec<Value> {
    WINDOWS
        .iter()
        .map(|&hours| {
            let span = hours * 3600;
            let seconds = time(current).saturating_sub(number(current, "start"));
            if let Some(old) = prior(dir, current, span / STEP) {
                let elapsed = time(current) - time(&old);
                if elapsed.abs_diff(span) <= STEP {
                    return json!({"hours":hours,"seconds":elapsed,"ready":true,
                    "delta":deltas(&old["totals"],&current["totals"]),
                    "group_delta":group_deltas(&old["groups"],&current["groups"]),
                    "changes":changes(&old,current)});
                }
            }
            json!({"hours":hours,"seconds":seconds,"ready":false})
        })
        .collect()
}

fn three_hours(dir: &Path, current: &Value) -> Option<Value> {
    if number(current, "sample_count") < 37 {
        return None;
    }
    // Sampling follows wall-clock slots. A first reading taken late in a slot
    // must not round an observation shorter than three hours up to three.
    let point = prior(dir, current, 36)?;
    if time(current) - time(&point) >= 10_800 {
        Some(point)
    } else {
        prior(dir, current, 37)
    }
}
// Accept only the same PID/start and label at all thirteen quarter-hour
// checkpoints. A single startup spike followed by a plateau cannot qualify.
fn candidates(dir: &Path, current: &Value) -> Vec<Value> {
    let Some(old) = three_hours(dir, current) else {
        return vec![];
    };
    let seconds = time(current) - time(&old);
    let Some(rows) = current["rows"].as_object() else {
        return vec![];
    };
    let mut suspects = Vec::new();
    for (id, v) in rows {
        let base = &old["rows"][id];
        if base[0] != v[0] {
            continue;
        }
        let commit = value_delta(&base[2], &v[2]).unwrap_or_default() / MIB;
        let handles = value_delta(&base[3], &v[3]).unwrap_or_default();
        if commit >= 256 || handles >= 2000 {
            suspects.push((id, v, commit, handles, 0u32, 0u32));
        }
    }
    if suspects.is_empty() {
        return vec![];
    }
    let mut earlier = old.clone();
    for i in (0..12).rev() {
        let next = if i == 0 {
            None
        } else {
            let Some(x) = prior(dir, current, i * 3) else {
                return vec![];
            };
            Some(x)
        };
        let newer = next.as_ref().unwrap_or(current);
        suspects.retain_mut(|(id, v, _, _, cm, hd)| {
            let a = &earlier["rows"][id.as_str()];
            let b = &newer["rows"][id.as_str()];
            if a[0] != v[0] || b[0] != v[0] {
                return false;
            }
            *cm += u32::from(value_delta(&a[2], &b[2]).is_some_and(|d| d >= MIB));
            *hd += u32::from(value_delta(&a[3], &b[3]).is_some_and(|d| d > 0));
            true
        });
        if suspects.is_empty() {
            return vec![];
        }
        if let Some(point) = next {
            earlier = point;
        }
    }
    let base = old;
    suspects.into_iter().filter(|(_,_,c,h,cm,hd)|(*c>=256 && *cm>=9)||(*h>=2000 && *hd>=9))
        .map(|(id,v,c,h,cm,hd)|{
            let (pid,born)=identity(id);
            let ram=value_delta(&base["rows"][id][1],&v[1]).unwrap_or_default()/MIB;
            json!({"name":v[0],"pid":pid,"start":born,"seconds":seconds,"commit_delta_mib":c,
                "ram_delta_mib":ram,"handle_delta":h,"rising_commit":cm,"rising_handles":hd,"action":"observe"})
        }).collect()
}
// Early warning only. Require twelve equal, positive five-minute deltas, no
// change of image, PID/start, boot or sample sequence. No action authority.
fn periodic(dir: &Path, current: &Value) -> Vec<Value> {
    let Some(rows) = current["rows"].as_object() else {
        return Vec::new();
    };
    let mut possible: Vec<_> = rows
        .iter()
        .filter(|(id, v)| {
            let (pid, born) = identity(id);
            pid > 0 && born > 0 && v[0].is_string()
        })
        .map(|(id, v)| (id.as_str(), v, 0u64))
        .collect();
    let mut newer = current.clone();
    for i in 1..=12 {
        let Some(older) = prior(dir, current, i) else {
            return Vec::new();
        };
        if time(&newer).saturating_sub(time(&older)).abs_diff(STEP) > 5 {
            return Vec::new();
        }
        possible.retain_mut(|(id, v, step)| {
            let prev = &older["rows"][*id];
            let next = &newer["rows"][*id];
            if prev[0] != v[0] || next[0] != v[0] {
                return false;
            }
            let Some(d) = next[3]
                .as_u64()
                .zip(prev[3].as_u64())
                .and_then(|(n, o)| n.checked_sub(o))
            else {
                return false;
            };
            if i == 1 {
                *step = d
            }
            d > 0 && d == *step
        });
        if possible.is_empty() {
            return Vec::new();
        }
        newer = older;
    }
    possible.sort_by_key(|(_, _, n)| std::cmp::Reverse(*n));
    possible.into_iter().take(8).map(|(id,v,step)| {
        let (pid,born)=identity(id);
        json!({"name":v[0],"pid":pid,"start":born,"reason":"periodic","step":step,"intervals":12,
           "handle_delta":step*12,"seconds":time(current)-time(&newer),"action":"observe",
           "ram_delta_mib":value_delta(&newer["rows"][id][1],&v[1]).map(|n|n/MIB),
           "commit_delta_mib":value_delta(&newer["rows"][id][2],&v[2]).map(|n|n/MIB)})
    }).collect()
}
pub(super) fn trends(home: &Path, at: u64) -> Vec<Value> {
    let s = read(&home.join("history/summary.json"), SUMMARY_LIMIT);
    if at.checked_sub(time(&s)).is_none_or(|age| age > STEP + 90) {
        return Vec::new();
    }
    s["periodic"]
        .as_array()
        .into_iter()
        .flatten()
        .take(8)
        .cloned()
        .collect()
}
fn accumulate(row: &mut Value, source: &Value) {
    if !row.is_object() {
        *row = json!({})
    }
    let Some(values) = source.as_object() else {
        return;
    };
    for (k, v) in values {
        let Some(n) = v.as_u64() else { continue };
        let slot = &mut row[k.as_str()];
        let count = number(slot, "samples").saturating_add(1);
        let total = number(slot, "sum").saturating_add(n);
        *slot = json!({"samples":count,"sum":total,"mean":total/count,"peak":number(slot,"peak").max(n)});
    }
}
fn hourly(dir: &Path, s: &Value) -> Res<()> {
    let at = time(s);
    let file = hour(dir, at / 3600);
    let mut aggregate = read(&file, SUMMARY_LIMIT);
    if time(&aggregate) / 3600 != at / 3600 || !aggregate["segments"].is_array() {
        aggregate = json!({"schema":1,"time":at,"segments":[]});
    }
    if time(&aggregate) > at {
        return Ok(());
    }
    aggregate["time"] = json!(at);
    let items = aggregate["segments"].as_array_mut().unwrap();
    if items
        .last()
        .is_none_or(|r| r["start"] != s["start"] || !r["groups"].is_object())
    {
        if items.len() >= 12 {
            items.remove(0);
        }
        items.push(json!({"boot":s["boot"],"start":s["start"],"first":at,"totals":{},"groups":{}}));
    }
    let row = items.last_mut().unwrap();
    if number(row, "last") / STEP == at / STEP {
        return Ok(());
    }
    row["last"] = json!(at);
    row["count"] = json!(number(row, "count").saturating_add(1));
    accumulate(&mut row["totals"], &s["totals"]);
    if let Some(groups) = s["groups"].as_object() {
        for (name, g) in groups {
            accumulate(
                &mut row["groups"][name.as_str()],
                &json!({"ram":g[0],"commit":g[1],"handles":g[2],"processes":g[3]}),
            );
        }
    }
    save(&file, &aggregate)
}

fn prune(dir: &Path, at: u64) {
    let Ok(files) = fs::read_dir(dir) else { return };
    for name in ["after-boot.json", "auto-baseline.json"] {
        let marker = dir.join(name);
        let sample = read(&marker, SUMMARY_LIMIT);
        if time(&sample) > 0 && at.saturating_sub(time(&sample)) > 30 * DAY {
            let _ = fs::remove_file(marker);
        }
    }
    for f in files.flatten() {
        let name = f.file_name();
        let Some(base) = name.to_str().and_then(|n| n.strip_suffix(".json")) else {
            continue;
        };
        let Some((kind, n)) = base.split_once('-') else {
            continue;
        };
        let Ok(slot) = n.parse::<u64>() else { continue };
        let (path, age) = match kind {
            "raw" => (raw(dir, slot), 7 * DAY),
            "hour" => (hour(dir, slot), 30 * DAY),
            _ => continue,
        };
        if path != f.path() || !f.file_type().is_ok_and(|t| t.is_file()) {
            continue;
        }
        let Some(t) = f
            .metadata()
            .ok()
            .and_then(|m| m.modified().ok())
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        else {
            continue;
        };
        if at.saturating_sub(t.as_secs()) <= age {
            continue;
        }
        let data = read(&path, RAW_LIMIT);
        let written = time(&data);
        if written > 0
            && at.saturating_sub(written) > age
            && (if kind == "raw" {
                raw(dir, written / STEP)
            } else {
                hour(dir, written / 3600)
            }) == path
        {
            let _ = fs::remove_file(path);
        }
    }
}

// D2d allocations are a recurrence signal, not a claim that a particular driver owns every page.
fn pool_signal(dir: &Path, current: &Value) -> Option<Value> {
    let old = three_hours(dir, current)?;
    let delta = value_delta(&old["totals"]["d2d_count"], &current["totals"]["d2d_count"])?;
    if delta < 32 {
        return None;
    }
    let mut rising = 0;
    let mut exits = 0usize;
    let mut earlier = old.clone();
    for i in (0..12).rev() {
        let next = if i == 0 {
            None
        } else {
            Some(prior(dir, current, i * 3)?)
        };
        let newer = next.as_ref().unwrap_or(current);
        if value_delta(
            &earlier["totals"]["d2d_count"],
            &newer["totals"]["d2d_count"],
        )? > 0
        {
            rising += 1
        }
        let active = newer["rows"].as_object()?;
        exits += earlier["rows"]
            .as_object()?
            .keys()
            .filter(|k| !active.contains_key(k.as_str()))
            .count();
        if let Some(point) = next {
            earlier = point;
        }
    }
    (rising >= 9).then(|| {
        json!({"tag":"D2d","d2d_delta":delta,"rising_intervals":rising,
        "seconds":time(current)-time(&old),"disappeared_instances":exits,
        "file_delta":value_delta(&old["totals"]["file_np"],&current["totals"]["file_np"]),
        "iofe_delta":value_delta(&old["totals"]["iofe_np"],&current["totals"]["iofe_np"]),
        "action":"observe"})
    })
}

fn compact(s: &Value, source: &str) -> Value {
    let groups = if s["groups"].is_object() {
        &s["groups"]
    } else {
        &s["group_totals"]
    };
    json!({"schema":1,"source":source,"time":s["time"],"boot":s["boot"],"uptime":s["uptime"],
           "totals":s["totals"],"groups":groups})
}
fn usable(v: &Value) -> bool {
    v["totals"]["used"].is_u64()
        && (v["groups"].is_object() || v["group_totals"].is_object())
        && number(v, "boot") != 0
}
fn reference(dir: &Path, current: &Value) -> Value {
    let manual = read(&dir.join("baseline.json"), RAW_LIMIT);
    if usable(&manual) {
        return manual;
    }
    let first = read(&dir.join("auto-baseline.json"), SUMMARY_LIMIT);
    if usable(&first)
        && time(current).saturating_sub(time(&first)) <= 30 * DAY
        && number(&first, "for_boot").abs_diff(number(current, "boot")) <= 5
    {
        return first;
    }
    let last = read(&dir.join("summary.json"), SUMMARY_LIMIT);
    if usable(&last)
        && time(&last) < number(current, "boot")
        && time(current) - time(&last) <= 30 * DAY
    {
        return compact(&last, "previous-boot");
    }
    Value::Null
}

// Keep the previous boot's last sample, then record the actual first, +5 and +10 min observations.
// A user-requested comparison point takes precedence across boots until explicitly replaced.
fn boot_points(dir: &Path, prev: &Value, s: &Value) -> Res<()> {
    let t = time(s);
    let anchor = read(&dir.join("auto-baseline.json"), SUMMARY_LIMIT);
    if !same_boot(prev, s) || !usable(&anchor) || t.saturating_sub(time(&anchor)) > 30 * DAY {
        let mut point =
            if usable(prev) && time(prev) < number(s, "boot") && t - time(prev) <= 30 * DAY {
                compact(prev, "previous-boot")
            } else {
                compact(s, "first-observation")
            };
        point["for_boot"] = s["boot"].clone();
        save(&dir.join("auto-baseline.json"), &point)?;
    }
    let base = reference(dir, s);
    if !usable(&base) || time(&base) >= number(s, "boot") {
        return Ok(());
    }
    let path = dir.join("after-boot.json");
    let mut history = read(&path, SUMMARY_LIMIT);
    if !same_boot(&history, s)
        || history["baseline_time"] != base["time"]
        || !history["points"].is_array()
    {
        history = json!({"schema":1,"time":t,"boot":s["boot"],"uptime":s["uptime"],"first":t,
            "baseline_time":base["time"],"source":base["source"],"points":[]});
    }
    let elapsed = t.saturating_sub(number(&history, "first"));
    let points = history["points"].as_array_mut().unwrap();
    if points.len() >= 3 || points.last().is_some_and(|p| time(p) / STEP == t / STEP) {
        return Ok(());
    }
    let mut row = compare(&base, s);
    row["elapsed"] = json!(elapsed);
    points.push(row);
    history["time"] = json!(t);
    history["uptime"] = s["uptime"].clone();
    save(&path, &history)
}
fn export_hours(dir: &Path, machine: bool) -> Res<()> {
    let end = now();
    let start = end.saturating_sub(30 * DAY);
    let mut out = Vec::new();
    for slot in start / 3600..=end / 3600 {
        let archive = read(&hour(dir, slot), SUMMARY_LIMIT);
        if time(&archive) / 3600 != slot {
            continue;
        }
        let Some(parts) = archive["segments"].as_array() else {
            continue;
        };
        for part in parts {
            if number(part, "last") < start || number(part, "last") > end {
                continue;
            }
            let metrics = &part["totals"];
            let mut row = json!({"time":part["last"],"boot":part["boot"],"start":part["start"],"samples":part["count"],
                "mean":{},"peak":{},"private_by_group":{}});
            if let Some(map) = metrics.as_object() {
                for (k, v) in map {
                    row["mean"][k.as_str()] = v["mean"].clone();
                    row["peak"][k.as_str()] = v["peak"].clone();
                }
            }
            if let Some(map) = part["groups"].as_object() {
                for (k, v) in map {
                    row["private_by_group"][k.as_str()] = v["ram"]["mean"].clone();
                }
            }
            if machine {
                out.push(row)
            } else {
                let ago = end.saturating_sub(time(&row));
                println!("{}일 {}시간 전 · 표본 {}개 · 평균 {:.2} GiB · 최고 {:.2} GiB · 전용 외 {:.2} GiB",ago/DAY,(ago/3600)%24,number(&row,"samples"),
                   number(&row["mean"],"used") as f64/1_073_741_824.0, number(&row["peak"],"used") as f64/1_073_741_824.0,
                   number(&row["mean"],"outside") as f64/1_073_741_824.0);
            }
        }
    }
    if machine {
        println!("{}", json!({"schema":1,"time":end,"hours":out}))
    }
    Ok(())
}
fn record(dir: &Path, mut s: Value, interrupted: bool) -> Res<()> {
    let file = dir.join("summary.json");
    let last = read(&file, SUMMARY_LIMIT);
    let t = time(&s);
    if !interrupted && same_boot(&last, &s) && time(&last) / STEP == t / STEP {
        return Ok(());
    }
    start(&last, &mut s, interrupted);
    if time(&last) / DAY != t / DAY || interrupted || t.saturating_sub(time(&last)) > 3600 {
        prune(dir, t)
    }
    let mut suspects = candidates(dir, &s);
    let steady = periodic(dir, &s);
    for row in &steady {
        if !suspects
            .iter()
            .any(|x| x["pid"] == row["pid"] && x["start"] == row["start"])
        {
            suspects.push(row.clone());
        }
    }
    let pool = pool_signal(dir, &s);
    let count = suspects.len() + usize::from(pool.is_some());
    suspects.sort_unstable_by_key(|v| {
        std::cmp::Reverse(
            v["commit_delta_mib"]
                .as_i64()
                .unwrap_or(0)
                .max(v["handle_delta"].as_i64().unwrap_or(0) / 4),
        )
    });
    suspects.truncate(12);
    let summary = json!({"schema":1,"time":t,"boot":s["boot"],"uptime":s["uptime"],
        "start":s["start"],"sample_count":s["sample_count"],"flags":count,"periodic":steady,"candidates":suspects,"pool_alert":pool,
        "windows":windows(dir,&s),"totals":s["totals"],"group_totals":s["groups"],
        "group_units":["private_bytes","commit_bytes","handles","processes"]});
    if s.to_string().len() > RAW_LIMIT as usize
        || summary.to_string().len() > SUMMARY_LIMIT as usize
    {
        return Err("history sample too large".into());
    }
    save(&raw(dir, t / STEP), &s)?;
    hourly(dir, &s)?;
    boot_points(dir, &last, &s)?;
    save(&file, &summary)
}

pub(super) fn tick(home: &Path, ps: &[Proc], snapshot: &Value) {
    thread_local! {static LAST:Cell<(u64,bool)>=const{Cell::new((0,false))};}
    LAST.with(|state| {
        if snapshot["paused"] != false {
            state.set((0, true));
            return;
        }
        let (slot, interrupted) = state.get();
        let next = time(snapshot) / STEP;
        if next == slot {
            return;
        }
        state.set((next, false));
        let dir = home.join("history");
        if let Err(e) = fs::create_dir_all(&dir)
            .map_err(ioerr)
            .and_then(|_| record(&dir, sample(ps, snapshot), interrupted))
        {
            note(home, &format!("history unavailable: {e}"));
            state.set((next, true));
        }
    });
}

fn compare(old: &Value, new: &Value) -> Value {
    let relation = if time(new) < time(old) {
        "clock-change"
    } else if same_boot(old, new) {
        "same-boot"
    } else if number(new, "boot") > time(old) && number(new, "boot") <= time(new) {
        "new-boot"
    } else {
        "uncertain"
    };
    json!({"schema":1,"baseline_time":time(old),"time":time(new),"boot_relation":relation,"source":old["source"],
        "baseline_boot":old["boot"],"boot":new["boot"],"baseline":old["totals"],"current":new["totals"],
        "delta":deltas(&old["totals"],&new["totals"]),"groups_before":old["groups"],"groups_after":new["groups"],
        "group_delta":group_deltas(&old["groups"],&new["groups"]),
        "group_units":["private_bytes","commit_bytes","handles","processes"]})
}
fn render_diff(v: &Value) -> String {
    let mut s = String::new();
    for (k, label) in [
        ("used", "사용"),
        ("available", "가용"),
        ("private", "전용"),
        ("outside", "전용 외"),
        ("nonpaged", "비페이징"),
        ("paged_resident", "페이징 상주"),
        ("d2d_paged", "D2d"),
        ("file_np", "File"),
        ("iofe_np", "IoFE"),
    ] {
        if let Some(n) = v[k].as_i64() {
            s.push_str(&format!("  {label} {:+.1} MiB", n as f64 / MIB as f64));
        }
    }
    for (k, label) in [
        ("processes", "프로세스"),
        ("handles", "핸들"),
        ("d2d_count", "D2d 건수"),
    ] {
        if let Some(n) = v[k].as_i64() {
            s.push_str(&format!("  {label} {n:+}"))
        }
    }
    s
}
fn compare_cmd(dir: &Path, baseline: bool, machine: bool) -> Res<()> {
    let mut sample = fresh()?;
    sample.as_object_mut().unwrap().remove("rows");
    let path = dir.join("baseline.json");
    if baseline {
        fs::create_dir_all(dir).map_err(ioerr)?;
        sample["source"] = json!("manual");
        save(&path, &sample)?;
        if machine {
            println!("{sample}")
        } else {
            println!(
                "현재 기준 저장 완료 · 사용 {:.2} GiB · 이후 aw compare 로 확인하세요.",
                number(&sample["totals"], "used") as f64 / 1_073_741_824.0
            )
        }
        return Ok(());
    }
    let old = reference(dir, &sample);
    if !usable(&old) {
        if machine {
            println!(
                "{}",
                json!({"schema":1,"status":"waiting","current":sample["totals"],"time":time(&sample)})
            );
        } else {
            println!("아직 비교 기준이 없습니다. Wing의 첫 표본을 기다리거나 aw compare baseline 으로 현재 값을 저장하세요.");
        }
        return Ok(());
    }
    let mut v = compare(&old, &sample);
    let boot_report = read(&dir.join("after-boot.json"), SUMMARY_LIMIT);
    if same_boot(&boot_report, &sample) && boot_report["baseline_time"] == old["time"] {
        v["after_boot"] = boot_report["points"].clone();
    }
    if machine {
        println!("{v}");
        return Ok(());
    }
    let desc = match v["boot_relation"].as_str().unwrap_or_default() {
        "same-boot" => "같은 부팅",
        "new-boot" => "재부팅 후",
        _ => "부팅 시각 불확실",
    };
    println!(
        "기준 대비 변화 · {desc} · {}분 경과",
        time(&sample).saturating_sub(time(&old)) / 60
    );
    println!("{}", render_diff(&v["delta"]));
    if let Some(groups) = v["group_delta"].as_object() {
        for (name, g) in groups {
            let delta = g["ram"].as_i64().unwrap_or(0);
            if delta.unsigned_abs() >= MIB as u64
                || ["Wing", "Dropbox", "AMD"].contains(&name.as_str())
            {
                println!(
                    "  {name}  전용 {:+.1} MiB · 프로세스 {:+}",
                    delta as f64 / MIB as f64,
                    g["count"].as_i64().unwrap_or(0)
                );
            }
        }
    }
    println!("앱 구성과 작업량 변화가 포함됩니다. 풀과 개별 앱은 전체 RAM에 이미 포함됩니다.");
    Ok(())
}
fn show_change(row: &Value) {
    println!(
        "  {} (PID {}) · 커밋 {:+} MiB · 전용 {:+} MiB · 핸들 {:+}",
        row["name"].as_str().unwrap_or("?"),
        number(row, "pid"),
        row["commit_delta_mib"].as_i64().unwrap_or(0),
        row["ram_delta_mib"].as_i64().unwrap_or(0),
        row["handle_delta"].as_i64().unwrap_or(0)
    );
}
fn leaks(dir: &Path, machine: bool) -> Res<()> {
    let mut report = read(&dir.join("summary.json"), SUMMARY_LIMIT);
    if report.is_null() {
        if machine {
            println!(
                "{}",
                json!({"schema":1,"fresh":false,"status":"waiting","windows":[]})
            )
        } else {
            println!("첫 5분 표본 대기 중입니다. Wing 시작 상태를 확인하세요.")
        }
        return Ok(());
    }
    let at = now();
    let up = unsafe { GetTickCount64() } / 1000;
    let current = json!({"time":at,"uptime":up,"boot":at.saturating_sub(up)});
    let fresh = same_boot(&report, &current) && at.saturating_sub(time(&report)) <= STEP + 90;
    report["fresh"] = json!(fresh);
    if machine {
        println!("{report}");
        return Ok(());
    }
    if !fresh {
        println!("이전 관측입니다. 현재 상태의 판정에 사용하지 마세요.")
    }
    println!(
        "5분 표본 {}개 · 연속 관측 {}분 · 지속 증가 후보 {}개",
        number(&report, "sample_count"),
        time(&report).saturating_sub(number(&report, "start")) / 60,
        number(&report, "flags")
    );
    if number(&report, "sample_count") < 37 {
        println!("지속 증가를 판정하려면 3시간 이상 관찰해야 합니다.")
    }
    if report["pool_alert"].is_object() {
        let r = &report["pool_alert"];
        println!(
            "  D2d 할당 {}건 증가 · 같은 기간 사라진 프로세스 {}개 · 드라이버 점검 권장",
            r["d2d_delta"], r["disappeared_instances"]
        );
    }
    if let Some(candidates) = report["candidates"].as_array() {
        for row in candidates {
            show_change(row)
        }
    }
    if let Some(windows) = report["windows"].as_array() {
        for w in windows {
            let h = number(w, "hours");
            if w["ready"] == true {
                println!("{h}시간 변화 ·{}", render_diff(&w["delta"]));
                if let Some(rows) = w["changes"].as_array() {
                    for r in rows.iter().take(3) {
                        show_change(r)
                    }
                }
            } else {
                println!("{h}시간 · 연속 관측 부족")
            }
        }
    }
    println!("표본 증가만으로 누수를 확정할 수 없습니다. aw leaks --json 에서 입출력과 작업량도 확인하세요.");
    Ok(())
}
pub(super) fn command(home: &Path, a: &[String]) -> Option<Res<()>> {
    let op = a.first()?.as_str();
    if !matches!(op, "leaks" | "compare") {
        return None;
    }
    let machine = a.last().is_some_and(|s| s == "--json");
    let args = &a[1..a.len() - usize::from(machine)];
    let dir = home.join("history");
    Some(match (op, args) {
        ("leaks", []) => leaks(&dir, machine),
        ("leaks", [s]) if s == "hourly" => export_hours(&dir, machine),
        ("compare", []) => compare_cmd(&dir, false, machine),
        ("compare", [s]) if s == "baseline" => compare_cmd(&dir, true, machine),
        _ => Err("aw leaks [hourly] [--json] | aw compare [baseline] [--json]".into()),
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    struct Scratch(PathBuf);
    impl Scratch {
        fn new(name: &str) -> Self {
            let p = env::temp_dir().join(format!(
                "wing-history-test-{}-{name}-{}",
                std::process::id(),
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap()
                    .as_nanos()
            ));
            fs::create_dir(&p).unwrap();
            Self(p)
        }
    }
    impl Drop for Scratch {
        fn drop(&mut self) {
            for ent in fs::read_dir(&self.0).unwrap().flatten() {
                if ent.file_type().unwrap().is_file() {
                    let _ = fs::remove_file(ent.path());
                }
            }
            let _ = fs::remove_dir(&self.0);
        }
    }
    const BEGIN: u64 = 1_800_000_000;
    fn point(step: u64, commit: u64) -> Value {
        json!({"schema":1,"time":BEGIN+STEP*step,"boot":BEGIN-42,"uptime":42+STEP*step,
       "start":BEGIN,"sample_count":step+1,"rows":{"27:100":["worker.exe",commit,commit,150,42,5,0]},
       "totals":{"used":1000+step,"outside":500,"private":500+step,"file_np":40+step},
       "groups":{"Wing":[40,50,60,1]}})
    }
    #[test]
    fn periodic_requires_contiguous_same_process_and_cadence() {
        let d = Scratch::new("steady");
        let series = |i: u64| {
            let mut v = point(i, 42);
            v["rows"]["27:100"][3] = json!(500 + i * 25);
            v
        };
        for i in 0..12 {
            let v = series(i);
            save(&raw(&d.0, time(&v) / STEP), &v).unwrap();
        }
        let mut v = series(12);
        let list = periodic(&d.0, &v);
        assert_eq!(list.len(), 1);
        assert_eq!(list[0]["step"], 25);
        assert_eq!(list[0]["action"], "observe");
        for dlt in [0, 24, 26] {
            v["rows"]["27:100"][3] = json!(775 + dlt);
            assert!(periodic(&d.0, &v).is_empty());
        }
        v = series(12);
        v["time"] = json!(time(&v) + 6);
        assert!(periodic(&d.0, &v).is_empty());
        v = series(12);
        v["rows"]["27:100"][0] = json!("other.exe");
        assert!(periodic(&d.0, &v).is_empty());
        v = series(12);
        v["rows"] = json!({"27:101":["worker.exe",42,42,800]});
        assert!(periodic(&d.0, &v).is_empty());
        fs::remove_file(raw(&d.0, BEGIN / STEP + 3)).unwrap();
        assert!(periodic(&d.0, &series(12)).is_empty());
    }
    #[test]
    fn one_unwritable_snapshot_does_not_hide_the_live_copy() {
        let d = Scratch::new("dual");
        fs::create_dir(d.0.join("explorer-guard.json")).unwrap();
        let v = json!({"enabled":true,"time":now()});
        publish(&d.0, "explorer-guard.json", "explorer-live.json", &v);
        assert_eq!(newest(&d.0, "explorer-guard.json", "explorer-live.json"), v);
        fs::remove_dir(d.0.join("explorer-guard.json")).unwrap();
        save(
            &d.0.join("explorer-guard.json"),
            &json!({"enabled":true,"time":now()+86400}),
        )
        .unwrap();
        assert_eq!(newest(&d.0, "explorer-guard.json", "explorer-live.json"), v);
        fs::remove_file(d.0.join("history/explorer-live.json")).unwrap();
        fs::remove_dir(d.0.join("history")).unwrap();
    }
    #[test]
    fn new_boot_pause_gap_or_clock_change_breaks_continuity() {
        let old = point(0, 0);
        let mut sample = point(1, 0);
        start(&old, &mut sample, false);
        assert_eq!(sample["sample_count"], 2);
        start(&old, &mut sample, true);
        assert_eq!(sample["sample_count"], 1);
        let mut gap = point(3, 0);
        start(&old, &mut gap, false);
        assert_eq!(gap["sample_count"], 1);
        let mut reboot = point(1, 0);
        reboot["boot"] = json!(BEGIN + 200);
        reboot["uptime"] = json!(100);
        start(&old, &mut reboot, false);
        assert_eq!(reboot["sample_count"], 1);
        assert_eq!(compare(&old, &reboot)["boot_relation"], "new-boot");
        assert_eq!(compare(&reboot, &old)["boot_relation"], "clock-change");
        assert_eq!(compare(&old, &gap)["boot_relation"], "same-boot");
    }
    #[test]
    fn growth_requires_process_identity_and_monotone_checkpoints() {
        let tmp = Scratch::new("slope");
        let write = |step: u64, commit: u64, swap: bool| {
            let mut s = point(step, commit * MIB as u64);
            if swap {
                let row = s["rows"].as_object_mut().unwrap().remove("27:100").unwrap();
                s["rows"]["27:200"] = row;
            }
            save(&raw(&tmp.0, time(&s) / STEP), &s).unwrap();
        };
        let last = point(36, 360 * MIB as u64);
        assert!(candidates(&tmp.0, &last).is_empty());
        for i in 0..12 {
            write(i * 3, if i == 0 { 0 } else { 360 }, false)
        }
        assert!(
            candidates(&tmp.0, &last).is_empty(),
            "one jump is not sustained"
        );
        for i in 0..12 {
            write(i * 3, i * 30, false)
        }
        let found = candidates(&tmp.0, &last);
        assert_eq!(found.len(), 1);
        assert_eq!(found[0]["pid"], 27);
        assert_eq!(found[0]["commit_delta_mib"], 360);
        assert_eq!(found[0]["action"], "observe");
        write(15, 150, true);
        assert!(candidates(&tmp.0, &last).is_empty());
        write(0, 0, true);
        assert!(changes(&read(&raw(&tmp.0, BEGIN / STEP), RAW_LIMIT), &last).is_empty());
    }
    #[test]
    fn five_horizons_exclude_old_data_even_when_ring_wraps() {
        let tmp = Scratch::new("windows");
        let last = point(2016, 0);
        let slot = time(&last) / STEP;
        let empty = windows(&tmp.0, &last);
        assert!(empty.iter().all(|x| x["ready"] == false));
        for h in WINDOWS {
            let old = point(2016 - h * 12, 0);
            save(&raw(&tmp.0, time(&old) / STEP), &old).unwrap();
        }
        let full = windows(&tmp.0, &last);
        assert!(full.iter().all(|w| w["ready"] == true));
        assert_eq!(full[4]["delta"]["file_np"], 2016);
        assert_eq!(full[0]["delta"]["used"], 12);
        let mut old = point(0, 0);
        old["start"] = json!(BEGIN - 500);
        save(&raw(&tmp.0, slot - 2016), &old).unwrap();
        assert_eq!(windows(&tmp.0, &last)[4]["ready"], false);
        assert_eq!(raw(&tmp.0, slot), raw(&tmp.0, slot + 2017));
        assert_eq!(hour(&tmp.0, 0), hour(&tmp.0, 721));
    }
    #[test]
    fn hourly_averages_skip_duplicates_and_split_stopped_collection() {
        let tmp = Scratch::new("aggregates");
        let dir = &tmp.0;
        for i in [0, 0, 1, 2] {
            record(dir, point(i, 0), false).unwrap()
        }
        let summary = read(&dir.join("summary.json"), SUMMARY_LIMIT);
        assert_eq!(summary["sample_count"], 3);
        assert_eq!(summary["windows"][0]["ready"], false);
        assert!(summary["rows"].is_null());
        record(dir, point(3, 0), true).unwrap();
        let result = read(&hour(dir, BEGIN / 3600), SUMMARY_LIMIT);
        assert_eq!(result["segments"][0]["totals"]["used"]["mean"], 1001);
        assert_eq!(result["segments"][0]["totals"]["used"]["peak"], 1002);
        assert_eq!(result["segments"][0]["groups"]["Wing"]["ram"]["mean"], 40);
        assert_eq!(result["segments"][1]["count"], 1);
        assert_eq!(
            read(&dir.join("summary.json"), SUMMARY_LIMIT)["sample_count"],
            1
        );
    }
    #[test]
    fn malformed_requests_have_no_side_effect() {
        let dir = Scratch::new("cli");
        assert!(command(&dir.0, &["health".into()]).is_none());
        for bad in [["compare", "--bogus"], ["leaks", "baseline"]] {
            assert!(command(&dir.0, &bad.map(String::from)).unwrap().is_err());
        }
        assert!(!dir.0.join("history").exists());
    }

    #[test]
    fn driver_counter_needs_repeated_growth() {
        let tmp = Scratch::new("pool");
        let mut last = point(36, 0);
        last["totals"]["d2d_count"] = json!(130);
        for i in 0..12 {
            let mut v = point(3 * i, 0);
            v["totals"]["d2d_count"] = json!(10 + 10 * i);
            save(&raw(&tmp.0, time(&v) / STEP), &v).unwrap();
        }
        let result = pool_signal(&tmp.0, &last).unwrap();
        assert_eq!(result["d2d_delta"], 120);
        assert_eq!(result["rising_intervals"], 12);
        for i in 1..12 {
            let mut v = point(3 * i, 0);
            v["totals"]["d2d_count"] = json!(130);
            save(&raw(&tmp.0, time(&v) / STEP), &v).unwrap();
        }
        assert!(pool_signal(&tmp.0, &last).is_none());
    }

    #[test]
    fn explicit_reference_survives_restart_and_records_three_real_times() {
        let tmp = Scratch::new("manual");
        let dir = &tmp.0;
        let initial = point(0, 0);
        record(dir, initial.clone(), false).unwrap();
        assert_eq!(reference(dir, &point(1, 0))["source"], "first-observation");
        let marker = compact(&point(1, 0), "manual");
        save(&dir.join("baseline.json"), &marker).unwrap();
        for i in 2..=6 {
            let mut sample = point(i, 0);
            sample["boot"] = json!(BEGIN + 500);
            sample["uptime"] = json!(STEP * i - 500);
            record(dir, sample.clone(), false).unwrap();
            assert_eq!(reference(dir, &sample)["source"], "manual");
        }
        let report = read(&dir.join("after-boot.json"), SUMMARY_LIMIT);
        assert_eq!(report["points"].as_array().unwrap().len(), 3);
        assert_eq!(report["baseline_time"], BEGIN + STEP);
        assert_eq!(report["points"][2]["elapsed"], 600);
        assert_eq!(report["points"][2]["delta"]["used"], 3);
    }

    #[test]
    fn boot_without_manual_marker_uses_last_reliable_point() {
        let tmp = Scratch::new("implicit");
        for i in 0..3 {
            record(&tmp.0, point(i, 0), false).unwrap()
        }
        let mut new = point(4, 0);
        new["boot"] = json!(BEGIN + 900);
        new["uptime"] = json!(STEP);
        record(&tmp.0, new.clone(), false).unwrap();
        let base = reference(&tmp.0, &new);
        assert_eq!(base["source"], "previous-boot");
        assert_eq!(time(&base), BEGIN + 2 * STEP);
        assert!(base["rows"].is_null());
        assert_eq!(compare(&base, &new)["delta"]["used"], 2);
    }
    #[test]
    fn resumed_machine_only_expires_owned_archives() {
        let tmp = Scratch::new("expiry");
        let old = point(0, 0);
        let a = raw(&tmp.0, BEGIN / STEP);
        let b = hour(&tmp.0, BEGIN / 3600);
        let c = tmp.0.join("baseline.json");
        for f in [&a, &b, &c] {
            save(f, &old).unwrap();
            fs::OpenOptions::new()
                .write(true)
                .open(f)
                .unwrap()
                .set_modified(std::time::UNIX_EPOCH + Duration::from_secs(BEGIN))
                .unwrap();
        }
        prune(&tmp.0, BEGIN + 8 * DAY);
        assert!(!a.exists() && b.exists() && c.exists());
        prune(&tmp.0, BEGIN + 31 * DAY);
        assert!(!b.exists() && c.exists());
    }
}
