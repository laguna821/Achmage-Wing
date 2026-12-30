//! All amounts are physical bytes. The Windows commitment limit and a process's
//! shared working set are deliberately not components of this partition.
use super::*;
use serde_json::Value;

#[derive(Default)]
struct Resident {
    nonpaged: u64,
    paged: u64,
    system: u64,
    modified: u64,
}

fn query<const N: usize>(kind: u32, min: usize) -> Option<[u64; N]> {
    let mut buf = [0u64; N];
    let mut n = 0;
    let nt_status =
        unsafe { NtQuerySystemInformation(kind, buf.as_mut_ptr().cast(), (N * 8) as u32, &mut n) };
    (nt_status == 0 && (min..=N * 8).contains(&(n as usize))).then_some(buf)
}

fn resident() -> Option<Resident> {
    // The fixed prefix of SYSTEM_PERFORMANCE_INFORMATION (Windows x64).
    // PoolPagedBytes / GetPerformanceInfo.KernelPaged include non-resident bytes.
    let perf = query::<128>(2, 176)?;
    let lists = query::<22>(80, 176)?;
    let pages = |offset: usize| (perf[offset / 8] >> ((offset % 8) * 8)) & 0xffff_ffff;
    let mut info = SYSTEM_INFO::default();
    unsafe { GetSystemInfo(&mut info) };
    let unit = u64::from(info.dwPageSize);
    if unit != 4096 {
        return None;
    }
    Some(Resident {
        nonpaged: pages(116) * unit,
        paged: pages(168) * unit,
        system: (pages(164) + pages(140) + pages(172)) * unit,
        modified: lists[2].checked_add(lists[3])?.checked_mul(unit)?,
    })
}

fn ledger(
    total: u64,
    available: u64,
    private: u64,
    n: usize,
    parts: Option<Resident>,
) -> Res<Value> {
    let used = total
        .checked_sub(available)
        .ok_or("invalid physical totals")?;
    let outside = used
        .checked_sub(private)
        .ok_or("inconsistent process sample")?;
    let mut m = json!({"total":total,"available":available,"used":used,"processes":n,
        "private":private,"outside":outside,"other":outside,"detailed":false});
    if let Some(r) = parts {
        let sum = [r.nonpaged, r.paged, r.system, r.modified]
            .into_iter()
            .try_fold(0u64, u64::checked_add);
        if let Some(other) = sum.and_then(|s| outside.checked_sub(s)) {
            m["nonpaged"] = json!(r.nonpaged);
            m["paged_resident"] = json!(r.paged);
            m["system"] = json!(r.system);
            m["modified"] = json!(r.modified);
            m["other"] = json!(other);
            m["detailed"] = json!(true);
        }
    }
    Ok(m)
}

pub(in crate::health) fn capture(ps: &[Proc]) -> Res<Value> {
    let mut m = MEMORYSTATUSEX {
        dwLength: size_of::<MEMORYSTATUSEX>() as u32,
        ..Default::default()
    };
    if unsafe { GlobalMemoryStatusEx(&mut m) } == 0 {
        return Err(last());
    }
    let entries = ps.iter().filter(|p| p.pid != 0);
    let private = entries
        .clone()
        .try_fold(0u64, |v, p| v.checked_add(p.private_ws))
        .ok_or("invalid private sum")?;
    if private == 0 {
        return Err("process sample unavailable".into());
    }
    ledger(
        m.ullTotalPhys,
        m.ullAvailPhys,
        private,
        entries.count(),
        resident(),
    )
}

// Pool tags are a drill-down within nonpaged, never an additional row of RAM.
// Bound this auxiliary read even if a driver creates an extreme number of tags.
pub(in crate::health) fn tags() -> Option<Value> {
    let mut tags = vec![0u64; 65536];
    let mut n = 0;
    if unsafe {
        NtQuerySystemInformation(
            22,
            tags.as_mut_ptr().cast(),
            (tags.len() * 8) as u32,
            &mut n,
        )
    } != 0
        || n < 8
        || n as usize > tags.len() * 8
    {
        return None;
    }
    let count = tags[0] as u32 as usize;
    if count == 0 || count > (n as usize - 8) / 40 {
        return None;
    }
    let mut top = Vec::new();
    let mut wait = None;
    let mut d2d = None;
    let mut d2d_count = None;
    let mut file_np = None;
    let mut iofe_np = None;
    for item in tags[1..1 + count * 5].chunks_exact(5) {
        let key = (item[0] as u32).to_le_bytes();
        if !key.iter().all(|c| c.is_ascii_graphic() || *c == b' ') {
            continue;
        }
        if &key == b"D2d " {
            d2d = Some(item[2]);
            d2d_count = Some(((item[0] >> 32) as u32).wrapping_sub(item[1] as u32));
        } else if &key == b"File" {
            file_np = Some(item[4]);
        } else if &key == b"IoFE" {
            iofe_np = Some(item[4]);
        }
        if &key == b"Wait" {
            wait = Some(item[4]);
        }
        top.push((item[4], key));
    }
    top.sort_unstable_by(|a, b| b.cmp(a));
    let top = top
        .iter()
        .take(5)
        .map(|(bytes, key)| json!({"tag":String::from_utf8_lossy(key),"bytes":bytes}))
        .collect::<Vec<_>>();
    Some(json!({"time":now(),"wait":wait,"d2d_paged":d2d,"d2d_count":d2d_count,"file_np":file_np,"iofe_np":iofe_np,"top":top}))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn partitions_no_standby_or_double_count() {
        let v = ledger(
            16000,
            1800,
            7000,
            440,
            Some(Resident {
                nonpaged: 2000,
                paged: 1000,
                system: 500,
                modified: 40,
            }),
        )
        .unwrap();
        assert_eq!(v["outside"], 7200);
        assert_eq!(v["other"], 3660);
        assert_eq!(v["used"], 14200);
    }
    #[test]
    fn unavailable_is_not_zero() {
        for p in [
            None,
            Some(Resident {
                nonpaged: 9,
                ..Default::default()
            }),
        ] {
            let v = ledger(10, 4, 3, 1, p).unwrap();
            assert_eq!(v["detailed"], false);
            assert!(v.get("paged_resident").is_none());
            assert_eq!(v["other"], 3);
        }
        assert!(ledger(10, 9, 3, 1, None).is_err());
    }
    #[test]
    fn live_counters_are_bounded() {
        let v = capture(&processes().unwrap()).unwrap();
        assert_eq!(v["detailed"], true);
        let bytes = |k: &str| v[k].as_u64().unwrap();
        assert!(bytes("nonpaged") > 0 && bytes("paged_resident") > 0);
        assert_eq!(
            bytes("total"),
            [
                "private",
                "available",
                "nonpaged",
                "paged_resident",
                "system",
                "modified",
                "other"
            ]
            .iter()
            .map(|k| bytes(k))
            .sum::<u64>()
        );
    }
}
