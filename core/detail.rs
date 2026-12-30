//! Streaming reader for RAMMap v1 AMD64 exports. Paths, PIDs, kernel addresses
//! and individual frames never leave the importing process.
use super::{ioerr, now, save, Res};
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    fs::{self, File},
    io::{BufRead, BufReader, Read},
    path::Path,
    time::UNIX_EPOCH,
};

const FILE: &str = "ram-detail.json";
const PAGE: u64 = 4096;
const LIMIT: u64 = 128 * 1024;
const BAD: &str =
    "RAMMap 파일이 잘렸거나 지원되지 않는 형식입니다. AMD64 RAMMap v1 기록이 필요합니다.";
const MISMATCH: &str =
    "RAMMap 원본 합계와 물리 페이지 분류가 다릅니다. 기존 상세 기록을 유지합니다.";
const LABELS: [&str; 16] = [
    "프로세스 전용",
    "실행 이미지·매핑 파일",
    "공유 가능",
    "페이지 테이블",
    "페이징 풀",
    "비페이징 풀",
    "시스템 주소 매핑",
    "세션 전용",
    "파일 시스템 관리 자료",
    "AWE",
    "드라이버 고정",
    "커널 스택",
    "기타 12",
    "기타 13",
    "기타 14",
    "기타 15",
];

type Counts = HashMap<String, u64>;

fn add(counts: &mut Counts, key: &str, bytes: u64) {
    if let Some(value) = counts.get_mut(key) {
        *value += bytes;
    } else {
        counts.insert(key.to_owned(), bytes);
    }
}
fn top(counts: Counts) -> Vec<Value> {
    let mut pairs: Vec<_> = counts.into_iter().collect();
    pairs.sort_unstable_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    pairs
        .into_iter()
        .take(12)
        .map(|(name, bytes)| json!({"name":name,"bytes":bytes}))
        .collect()
}
fn short_name(path: &str) -> String {
    let name = path.rsplit(['\\', '/']).next().unwrap_or("");
    name.chars()
        .filter(|c| !c.is_control() && !matches!(c,'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}'))
        .take(72)
        .collect::<String>()
        .replace("&amp;", "&")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
}

fn location(s: &str) -> &'static str {
    let path = s.replace('/', "\\").to_ascii_lowercase();
    for (pattern, name) in [
        ("\\microsoft\\edgewebview", "WebView2"),
        ("\\microsoft\\edge", "Edge"),
        ("\\openai.codex", "Codex"),
        ("\\openai.chatgpt", "ChatGPT"),
        ("\\dropbox\\client\\", "Dropbox"),
        ("\\achmage wing\\", "Wing"),
        ("\\windows defender\\", "Defender"),
        ("\\microsoft\\windows defender\\", "Defender"),
        ("\\microsoft office\\", "Office"),
        ("\\nvidia", "NVIDIA"),
        ("\\amd", "AMD"),
        ("\\windows\\system32\\driverstore\\", "DriverStore"),
        ("\\windows\\system32\\drivers\\", "Windows drivers"),
        ("\\windows\\system32\\", "System32"),
        ("\\windows\\", "Windows"),
        ("\\kakao", "Kakao"),
    ] {
        if path.contains(pattern) {
            return name;
        }
    }
    "Other"
}

struct Mapped {
    name: String,
    group: &'static str,
    resident: u64,
    standby: u64,
}
struct Pool {
    start: u64,
    end: u64,
    tag: String,
    kind: usize,
}
#[derive(Default)]
struct Index {
    files: HashMap<u64, Mapped>,
    processes: HashMap<u64, String>,
    pools: Vec<Pool>,
}
fn number(v: &[u8]) -> u64 {
    u64::from_le_bytes(v[..8].try_into().unwrap())
}
fn nibble(c: u8) -> Res<u8> {
    match c {
        b'0'..=b'9' => Ok(c - b'0'),
        b'A'..=b'F' => Ok(c - b'A' + 10),
        b'a'..=b'f' => Ok(c - b'a' + 10),
        _ => Err(BAD.into()),
    }
}
fn hex<const N: usize>(r: &mut impl BufRead) -> Res<[u8; N]> {
    let mut bytes = [0u8; N];
    let mut pos = 0;
    while pos < N {
        let src = r.fill_buf().map_err(ioerr)?;
        if src.is_empty() {
            return Err(BAD.into());
        }
        if src.len() == 1 {
            let hi = nibble(src[0])?;
            r.consume(1);
            let next = *r.fill_buf().map_err(ioerr)?.first().ok_or(BAD)?;
            bytes[pos] = (hi << 4) | nibble(next)?;
            r.consume(1);
            pos += 1;
            continue;
        }
        let count = (src.len() / 2).min(N - pos);
        for (dst, pair) in bytes[pos..pos + count].iter_mut().zip(src.chunks_exact(2)) {
            *dst = nibble(pair[0])? << 4 | nibble(pair[1])?;
        }
        r.consume(count * 2);
        pos += count;
    }
    Ok(bytes)
}
fn words<const N: usize>(r: &mut impl BufRead) -> Res<[u64; N]> {
    let mut out = [0; N];
    for x in &mut out {
        *x = number(&hex::<8>(r)?);
    }
    Ok(out)
}

// RAMMap writes flat attribute records and unwrapped hexadecimal data sections.
// Ignore process PFN lists without buffering the entire snapshot.
fn tag(r: &mut impl BufRead, buf: &mut Vec<u8>) -> Res<()> {
    if r.skip_until(b'<').map_err(ioerr)? == 0 {
        return Err(BAD.into());
    }
    buf.clear();
    r.take(65537).read_until(b'>', buf).map_err(ioerr)?;
    if buf.pop() != Some(b'>') || buf.len() >= 65536 {
        return Err(BAD.into());
    }
    Ok(())
}
fn attr<'a>(tag: &'a str, name: &str) -> Res<&'a str> {
    tag.split_once(name)
        .and_then(|(_, v)| v.split_once('"'))
        .map(|(v, _)| v)
        .ok_or_else(|| BAD.into())
}
fn key(tag: &str) -> Res<u64> {
    let k = attr(tag, " Key=\"")?;
    k.parse::<u64>()
        .or_else(|_| k.parse::<i64>().map(|i| i as u64))
        .map_err(|_| BAD.into())
}
fn close(r: &mut impl BufRead, t: &[u8]) -> Res<()> {
    let mut end = vec![0; t.len()];
    r.read_exact(&mut end).map_err(|_| BAD.to_owned())?;
    if end != t {
        return Err(BAD.into());
    }
    Ok(())
}

fn read_pools(r: &mut impl BufRead) -> Res<Vec<Pool>> {
    let header = hex::<8>(r)?;
    // The other four bytes are alignment padding, not part of the count.
    let count = u32::from_le_bytes(header[..4].try_into().unwrap()) as usize;
    if count > 1_000_000 {
        return Err(BAD.into());
    }
    let mut pools = Vec::with_capacity(count.min(4096));
    for _ in 0..count {
        let record = hex::<24>(r)?;
        let addr = number(&record);
        let start = addr & !1;
        let end = start.checked_add(number(&record[8..])).ok_or(BAD)?;
        let tag = record[16..20]
            .iter()
            .map(|&x| {
                if x.is_ascii_graphic() || x == b' ' {
                    x as char
                } else {
                    '?'
                }
            })
            .collect();
        pools.push(Pool {
            start,
            end,
            tag,
            kind: 4 + (addr & 1) as usize,
        });
    }
    close(r, b"</PoolInfo>")?;
    pools.sort_unstable_by_key(|p| p.start);
    Ok(pools)
}

#[derive(Default)]
struct AppFiles {
    dll: u64,
    driver: u64,
    executable: u64,
    data: u64,
    standby: u64,
}

#[derive(Default)]
struct Totals {
    groups: Counts,
    app_files: HashMap<&'static str, AppFiles>,
    dlls: Counts,
    data: Counts,
    cached: Counts,
    drivers: Counts,
    pool_tags: Counts,
    page_tables: Counts,
    stacks: Counts,
    processes: Counts,
    image: u64,
    unmatched: u64,
    pool_match: u64,
}
impl Totals {
    fn mapped(&mut self, files: HashMap<u64, Mapped>) {
        for file in files.into_values() {
            let size = file.resident;
            if size == 0 && file.standby == 0 {
                continue;
            }
            let item = self.app_files.entry(file.group).or_default();
            let label = if file.group == "Other" {
                file.name.clone()
            } else {
                format!("{} · {}", file.group, file.name)
            };
            if file.standby > 0 {
                item.standby += file.standby;
                add(&mut self.cached, &label, file.standby);
            }
            if size == 0 {
                continue;
            }
            add(&mut self.groups, file.group, size);
            let lower = file.name.to_ascii_lowercase();
            if lower.ends_with(".dll") {
                item.dll += size;
                add(&mut self.dlls, &label, size);
            } else if lower.ends_with(".sys") {
                item.driver += size;
                add(&mut self.drivers, &label, size);
            } else if lower.ends_with(".exe") {
                item.executable += size;
            } else {
                item.data += size;
                add(&mut self.data, &label, size);
            }
        }
        if self.unmatched > 0 {
            add(&mut self.groups, "Unmatched", self.unmatched);
        }
    }
    fn count(&mut self, index: &mut Index, frame: &[u8; 24], observed: &mut [u64; 128]) {
        let bits = number(frame);
        let usage = (bits & 15) as usize;
        let list = ((bits >> 4) & 7) as usize;
        observed[usage * 8 + list] += 1;
        let address = number(&frame[16..]);
        if usage == 1 && list >= 2 {
            if let Some(f) = index.files.get_mut(&(address & !3)) {
                if list == 2 {
                    f.standby += PAGE;
                } else {
                    f.resident += PAGE;
                }
            } else if list > 2 {
                self.unmatched += PAGE;
            }
            if list > 2 && address & 1 != 0 {
                self.image += PAGE;
            }
        } else if list >= 3 && matches!(usage, 4 | 5) {
            let n = index.pools.partition_point(|p| p.start <= address);
            if n > 0 {
                let p = &index.pools[n - 1];
                if address < p.end && p.kind == usage {
                    self.pool_match += PAGE;
                    add(&mut self.pool_tags, &p.tag, PAGE);
                }
            }
        } else if list >= 3 && matches!(usage, 0 | 3 | 11) {
            let id = (bits >> 9) & ((1 << 48) - 1);
            let name = index
                .processes
                .get(&id)
                .map(String::as_str)
                .unwrap_or("Unmatched");
            let counts = match usage {
                0 => &mut self.processes,
                3 => &mut self.page_tables,
                _ => &mut self.stacks,
            };
            add(counts, name, PAGE);
        }
    }
}

fn parse(r: &mut impl BufRead, timestamp: u64) -> Res<Value> {
    let mut buf = Vec::with_capacity(384);
    let mut index = Index::default();
    let mut header = false;
    let mut list = None;
    let mut usage = None;
    let mut matrix = None;
    loop {
        tag(r, &mut buf)?;
        match buf.as_slice() {
            b"PoolInfo" => index.pools = read_pools(r)?,
            b"ListCounts" => {
                list = Some(words::<8>(r)?);
                close(r, b"</ListCounts>")?;
            }
            b"UseCounts" => {
                usage = Some(words::<16>(r)?);
                close(r, b"</UseCounts>")?;
            }
            b"PageUseCounts" => {
                matrix = Some(words::<128>(r)?);
                close(r, b"</PageUseCounts>")?;
            }
            b"PfnDatabase" => break,
            b"/root" => return Err(BAD.into()),
            t if t.starts_with(b"root ") => {
                let t = std::str::from_utf8(t).map_err(|_| BAD)?;
                header = attr(t, " Application=\"")?.eq_ignore_ascii_case("rammap")
                    && attr(t, " Architecture=\"")?.eq_ignore_ascii_case("amd64")
                    && attr(t, " Version=\"")? == "1.0";
                if !header {
                    return Err(BAD.into());
                }
            }
            t if t.starts_with(b"File ") => {
                if index.files.len() >= 750_000 {
                    return Err(BAD.into());
                }
                let s = String::from_utf8_lossy(t);
                let path = attr(&s, " Path=\"")?;
                index.files.insert(
                    key(&s)?,
                    Mapped {
                        name: short_name(path),
                        group: location(path),
                        resident: 0,
                        standby: 0,
                    },
                );
            }
            t if t.starts_with(b"Process ") => {
                if index.processes.len() >= 500_000 {
                    return Err(BAD.into());
                }
                let s = String::from_utf8_lossy(t);
                index.processes.insert(
                    key(&s)? & ((1 << 48) - 1),
                    short_name(attr(&s, " Name=\"")?),
                );
            }
            _ => {}
        }
    }
    let (list, usage, matrix) = (list.ok_or(BAD)?, usage.ok_or(BAD)?, matrix.ok_or(BAD)?);
    let section = hex::<192>(r)?;
    let pages = number(&section[8..]);
    if !header
        || number(&section) != 0x100000001
        || pages == 0
        || pages > 512 * 1024 * 1024
        || matrix.iter().try_fold(0u64, |n, v| n.checked_add(*v)) != Some(pages)
    {
        return Err(BAD.into());
    }
    let mut observed = [0u64; 128];
    let mut sums = Totals::default();
    for _ in 0..pages {
        sums.count(&mut index, &hex::<24>(r)?, &mut observed);
    }
    close(r, b"</PfnDatabase>")?;
    tag(r, &mut buf)?;
    if buf != b"/root" {
        return Err(BAD.into());
    }
    if observed != matrix
        || usage
            .iter()
            .enumerate()
            .any(|(i, n)| *n != observed[8 * i..8 * i + 8].iter().sum::<u64>())
        || list
            .iter()
            .enumerate()
            .any(|(i, n)| *n != observed.iter().skip(i).step_by(8).sum::<u64>())
    {
        return Err(MISMATCH.into());
    }
    sums.mapped(index.files);
    let mut uses = [0u64; 16];
    for (out, row) in uses.iter_mut().zip(observed.chunks_exact(8)) {
        *out = row[3..].iter().sum::<u64>() * PAGE;
    }
    let (total, used, free, standby) = (
        pages * PAGE,
        uses.iter().sum::<u64>(),
        (list[0] + list[1]) * PAGE,
        list[2] * PAGE,
    );
    if total != used + free + standby || sums.groups.values().sum::<u64>() != uses[1] {
        return Err(MISMATCH.into());
    }
    let mut groups = top(sums.groups);
    for g in &mut groups {
        if let Some(app) = g["name"].as_str().and_then(|name| sums.app_files.get(name)) {
            if g["bytes"] != app.dll + app.driver + app.executable + app.data {
                return Err(MISMATCH.into());
            }
            g["dll"] = json!(app.dll);
            g["driver"] = json!(app.driver);
            g["executable"] = json!(app.executable);
            g["data"] = json!(app.data);
            g["standby"] = json!(app.standby);
        }
    }
    Ok(json!({
        "schema":1,"time":timestamp,"imported":now(),"validated_pages":pages,
        "total":total,"used":used,"private":uses[0],"outside":used-uses[0],
        "standby":standby,"free":free,"uses":uses,"labels":LABELS,
        "image_bytes":sums.image,"unmapped_file_bytes":sums.unmatched,
        "matched_pool_bytes":sums.pool_match,"groups":groups,
        "dlls":top(sums.dlls),"cache":top(sums.data),"standby_files":top(sums.cached),
        "drivers":top(sums.drivers),"pool_tags":top(sums.pool_tags),
        "page_tables":top(sums.page_tables),"stacks":top(sums.stacks),
        "processes":top(sums.processes),
        "classification":"RAMMap AMD64 v1 · bytes · top 12 per group · shared views overlap",
        "reclaim":{"free_standby":"available","mapped":"clean pages under pressure","private":"owner dependent","kernel":"system managed","other":"investigate"}
    }))
}

fn stamp(file: &File) -> Res<u64> {
    let m = file.metadata().map_err(ioerr)?;
    if !m.is_file() || m.len() > 26 * 1024 * 1024 * 1024 {
        return Err(BAD.into());
    }
    m.modified()
        .map_err(ioerr)?
        .duration_since(UNIX_EPOCH)
        .map(|v| v.as_secs())
        .map_err(|_| BAD.into())
}
fn import(home: &Path, path: &Path) -> Res<Value> {
    if !path
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("rmp"))
    {
        return Err("RAMMap 내보내기 파일(.rmp)을 지정하세요.".into());
    }
    let file = File::open(path).map_err(ioerr)?;
    let captured = stamp(&file)?;
    if captured == 0 || captured > now() {
        return Err("RAMMap 파일 시각을 확인하세요.".into());
    }
    let mut reader = BufReader::with_capacity(128 * 1024, file);
    let value = parse(&mut reader, captured)?;
    if stamp(reader.get_ref())? != captured || value.to_string().len() as u64 > LIMIT {
        return Err(MISMATCH.into());
    }
    fs::create_dir_all(home).map_err(ioerr)?;
    save(&home.join(FILE), &value)?;
    Ok(value)
}
fn verify(value: &Value) -> bool {
    let number = |k: &str| value[k].as_u64();
    let Some(categories) = value["uses"].as_array() else {
        return false;
    };
    let Some(sum) = categories
        .iter()
        .try_fold(0u64, |a, x| a.checked_add(x.as_u64()?))
    else {
        return false;
    };
    let combined = number("free")
        .and_then(|f| sum.checked_add(f))
        .and_then(|n| n.checked_add(number("standby")?));
    value["schema"] == 1
        && number("time").is_some_and(|v| v != 0 && v <= now())
        && categories.len() == 16
        && number("used") == Some(sum)
        && combined.is_some_and(|x| x > 0)
        && number("total") == combined
        && number("private") == categories[0].as_u64()
        && number("outside") == sum.checked_sub(categories[0].as_u64().unwrap_or_default())
}
fn latest(home: &Path) -> Res<Option<Value>> {
    let file = match File::open(home.join(FILE)) {
        Ok(f) => f,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(ioerr(e)),
    };
    let mut bytes = Vec::new();
    file.take(LIMIT + 1)
        .read_to_end(&mut bytes)
        .map_err(ioerr)?;
    if bytes.len() as u64 > LIMIT {
        return Err(MISMATCH.into());
    }
    let value: Value = serde_json::from_slice(&bytes).map_err(|_| MISMATCH)?;
    if !verify(&value) {
        return Err(MISMATCH.into());
    }
    Ok(Some(value))
}
fn display(result: &Value) {
    let mib = |b: &Value| {
        format!(
            "{:.1} MiB",
            b.as_u64().unwrap_or_default() as f64 / 1048576.
        )
    };
    let age = now().saturating_sub(result["time"].as_u64().unwrap_or_default());
    println!(
        "RAMMap 별도 측정  ·  파일 수정 후 {}분 {}초  ·  검증한 페이지 {}개",
        age / 60,
        age % 60,
        result["validated_pages"]
    );
    println!(
        "물리 메모리 {}    사용 {}    전용 외 {}",
        mib(&result["total"]),
        mib(&result["used"]),
        mib(&result["outside"])
    );
    println!(
        "바로 사용 가능    대기 {}    빈 메모리 {}",
        mib(&result["standby"]),
        mib(&result["free"])
    );
    for (i, label) in LABELS.iter().enumerate() {
        if result["uses"][i] != 0 {
            println!("  {label}    {}", mib(&result["uses"][i]));
        }
    }
    println!("\n아래 순위는 분류별 일부입니다. 중복되는 항목은 다시 더하지 마세요.");
    for (k, title) in [
        ("groups", "설치 경로별 매핑 파일"),
        ("dlls", "DLL"),
        ("cache", "데이터 및 캐시 파일"),
        ("drivers", "드라이버 이미지"),
        ("pool_tags", "큰 풀 태그"),
        ("page_tables", "페이지 테이블"),
        ("stacks", "커널 스택"),
        ("processes", "프로세스 전용"),
        ("standby_files", "이미 사용 가능한 대기 파일"),
    ] {
        let Some(rows) = result[k].as_array().filter(|r| !r.is_empty()) else {
            continue;
        };
        println!("\n{title}");
        for row in rows.iter().take(12) {
            let name = short_name(row["name"].as_str().unwrap_or("—"));
            if k == "groups" && row["dll"].is_u64() {
                println!("  {name}    {}   ·   DLL {}   실행 파일 {}   데이터 {}   드라이버 {}   별도 대기 {}",
                    mib(&row["bytes"]),mib(&row["dll"]),mib(&row["executable"]),mib(&row["data"]),mib(&row["driver"]),mib(&row["standby"]));
            } else {
                println!("  {name}    {}", mib(&row["bytes"]));
            }
        }
    }
    println!("\nWindows는 필요할 때 저장된 파일의 수정되지 않은 페이지를 회수합니다. 프로세스 전용 영역은 앱의 사용과 종료에 따라 달라집니다.");
    println!("시스템 관리 영역은 자동 정리하지 않습니다. 공유 파일과 풀 태그로 단일 소유자나 누수를 확정할 수 없습니다.");
}
fn run(home: &Path, args: &[String]) -> Res<()> {
    let json = args.iter().any(|v| v == "--json");
    let paths: Vec<&String> = args.iter().filter(|s| *s != "--json").collect();
    let result = match paths.as_slice() {
        [] => latest(home)?,
        [file] => Some(import(home, Path::new(file))?),
        _ => return Err("aw ram detail [file.rmp] [--json]".into()),
    };
    match result{
        Some(v) if json=>println!("{v}"),
        Some(v)=>display(&v),
        None if json=>println!("{}",json!({"schema":1,"available":false,"reason":"no_snapshot","hint":"aw ram detail FILE.rmp"})),
        None=>println!("아직 RAMMap 측정 파일이 없습니다. aw ram detail \"파일.rmp\"로 가져오세요. 실시간 합계는 aw ram에서 확인할 수 있습니다."),
    }
    Ok(())
}
pub(super) fn command(home: &Path, a: &[String]) -> Option<Res<()>> {
    if a.first()? != "ram" || a.get(1)? != "detail" {
        return None;
    }
    Some(run(home, &a[2..]))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fmt::Write, io::Cursor};
    fn encode<const N: usize>(s: &mut String, words: &[u64; N]) {
        for w in words {
            write!(s, "{:016X}", w.swap_bytes()).unwrap();
        }
    }
    fn fixture() -> String {
        let mut xml=String::from("<?xml version=\"1.0\"?><root Application=\"RamMap\" Version=\"1.0\" Architecture=\"amd64\"><ProcessList><Process Key=\"7\" Name=\"utility.exe\" ProcessId=\"100\"><PFNs>00</PFNs></Process></ProcessList><FileList><File Key=\"120\" Path=\"C:\\Windows\\System32\\library.dll\"/><File Key=\"128\" Path=\"C:\\dir\\video.sys\"/><File Key=\"136\" Path=\"C:\\temporary\\cache.bin\"/></FileList><PoolInfo>");
        // A 32-bit length followed by nonzero alignment padding appeared in live exports.
        encode(
            &mut xml,
            &[
                (463 << 32) | 1,
                0x1001,
                4096,
                u32::from_le_bytes(*b"Demo") as u64,
            ],
        );
        xml.push_str("</PoolInfo><ListCounts>");
        let mut use_counts = [0u64; 16];
        let mut lists = [0u64; 8];
        let mut counts = [0u64; 128];
        let rows: [[u64; 3]; 9] = [
            [6 << 4 | 7 << 9, 0, 0],
            [6 << 4 | 3 | 7 << 9, 1, 0],
            [6 << 4 | 1, 2, 121],
            [6 << 4 | 1, 3, 128],
            [6 << 4 | 1, 4, 136],
            [2 << 4 | 1, 5, 120],
            [6 << 4 | 5, 6, 0x1000],
            [1 << 4, 7, 0],
            [4 << 4 | 1, 8, 300],
        ];
        for r in rows {
            let (usage, list) = ((r[0] & 15) as usize, ((r[0] >> 4) & 7) as usize);
            use_counts[usage] += 1;
            lists[list] += 1;
            counts[8 * usage + list] += 1;
        }
        encode(&mut xml, &lists);
        xml.push_str("</ListCounts><UseCounts>");
        encode(&mut xml, &use_counts);
        xml.push_str("</UseCounts><PageUseCounts>");
        encode(&mut xml, &counts);
        xml.push_str("</PageUseCounts><PfnDatabase>");
        let mut header = [0u64; 24];
        header[0] = 0x100000001;
        header[1] = rows.len() as u64;
        encode(&mut xml, &header);
        for row in rows {
            encode(&mut xml, &row);
        }
        xml.push_str("</PfnDatabase></root>\r\n");
        xml
    }
    fn fixture_value() -> Value {
        let data = fixture();
        // Odd sized reads exercise split hex byte pairs.
        parse(&mut BufReader::with_capacity(13, Cursor::new(data)), 1234).unwrap()
    }
    #[test]
    fn summary_balances_and_keeps_file_views_separate() {
        let v = fixture_value();
        assert!(verify(&v));
        assert_eq!(v["total"], 9 * PAGE);
        assert_eq!(v["used"], 7 * PAGE);
        assert_eq!(v["outside"], 6 * PAGE);
        assert_eq!(v["standby"], PAGE);
        assert_eq!(v["free"], PAGE);
        assert_eq!(v["dlls"][0]["name"], "System32 · library.dll");
        let app = v["groups"]
            .as_array()
            .unwrap()
            .iter()
            .find(|g| g["name"] == "System32")
            .unwrap();
        assert_eq!(app["dll"], PAGE);
        assert_eq!(app["bytes"], PAGE);
        assert_eq!(app["standby"], PAGE);
        assert_eq!(v["dlls"][0]["bytes"], PAGE);
        assert_eq!(v["standby_files"][0]["bytes"], PAGE);
        assert_eq!(v["drivers"][0]["name"], "video.sys");
        assert_eq!(v["page_tables"][0]["name"], "utility.exe");
        assert_eq!(v["cache"][0]["name"], "cache.bin");
        assert_eq!(v["pool_tags"][0]["name"], "Demo");
        assert_eq!(v["matched_pool_bytes"], PAGE);
        assert_eq!(v["unmapped_file_bytes"], PAGE);
        assert!(!v.to_string().contains("temporary"));
    }
    #[test]
    fn bad_counters_truncation_and_wrong_architecture_rejected() {
        let xml = fixture();
        let offset = xml.rfind("</PfnDatabase>").unwrap() - 48;
        let mut invalid = xml.clone();
        invalid.replace_range(offset..offset + 2, "61");
        assert!(parse(&mut Cursor::new(&invalid), 30).is_err());
        assert!(parse(&mut Cursor::new(&xml.as_bytes()[..offset]), 30).is_err());
        assert!(parse(&mut Cursor::new(xml.replace("amd64", "arm64")), 30).is_err());
        assert!(parse(
            &mut Cursor::new(xml.replace("<ListCounts>", "<ListCounts>ZZ")),
            30
        )
        .is_err());
        let mut v = fixture_value();
        v["uses"][0] = json!(u64::MAX);
        assert!(!verify(&v));
    }
    #[test]
    fn failed_import_never_replaces_a_previous_result() {
        let home =
            std::env::temp_dir().join(format!("wing-check-{}-{}", std::process::id(), now()));
        fs::create_dir(&home).unwrap();
        let p = home.join("파일.rmp");
        fs::write(&p, fixture()).unwrap();
        let first = import(&home, &p).unwrap();
        fs::write(&p, b"not a snapshot").unwrap();
        assert!(import(&home, &p).is_err());
        assert_eq!(latest(&home).unwrap(), Some(first));
        fs::remove_file(p).unwrap();
        fs::remove_file(home.join(FILE)).unwrap();
        fs::remove_dir(home).unwrap();
    }
}
