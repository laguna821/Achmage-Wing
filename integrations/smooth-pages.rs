// In the Smooth settings view, reuse its native rows, keyboard focus and scroll container.
fn wing_rows(l: &mut List, group: u64) {
    use crate::wing_options::{catalog, draft, label};
    let d = draft();
    if d.changed() {
        l.choose(label("Unsaved changes|변경 사항"), label("Applies to all four pages|네 메뉴의 변경 사항을 함께 적용합니다."), &[
            (label("Discard|취소").into(), false, Act::Wing("undo", 0)),
            (label("Apply|적용").into(), false, Act::Wing("apply", 0)),
        ]);
    } else {
        l.note(label("Change any option, then apply once. The bar may restart.|항목을 바꾼 뒤 한 번에 적용하세요. 적용 중 작업표시줄이 다시 시작될 수 있습니다."));
    }
    for (i, f) in catalog().iter().enumerate() {
        if f["group"].as_u64() != Some(group) { continue; }
        let heading = match f["key"].as_str().unwrap() {
            "bar" => "Smooth", "wm" => "LeopardWM", "files" => "RustyFiles",
            "note" => "WinRust", "shot" => "Wing Capture", "argus" => "Argus",
            "associations" => "Windows", "login" => "Achmage Wing", _ => "",
        };
        if !heading.is_empty() { l.section(heading); }
        let title = label(f["label"].as_str().unwrap());
        if d.enabled(i) {
            l.switch(title, label(f["detail"].as_str().unwrap()), d.selected[i], Act::Wing("toggle", i));
        } else {
            let reason = if !d.stacked && f["stacked"] == true {
                label("Requires vertically stacked monitors|상하 모니터에서 사용할 수 있습니다.").to_string()
            } else {
                let parent = label(catalog()[d.parent(i).unwrap()]["label"].as_str().unwrap());
                format!("{}  ·  {}", parent, label("Enable first|먼저 켜세요"))
            };
            let _ = l.row(title, &reason, 0.0);
        }
    }
    if group == 1 {
        if d.original[9] {
            l.button("RustyFiles",label("Search from the folder or Home|현재 폴더 또는 홈에서 검색합니다."),label("Open|열기"),Act::Wing("files",0));
        }
        if d.original[22] {
            l.section(label("Windows file associations|Windows 파일 연결"));
            // Installed for every user of this PC, or for this user only.
            let ieum = [("ProgramFiles", "", "Machine"), ("LOCALAPPDATA", "Programs", "User")].into_iter()
                .find(|(base, dir, _)| std::env::var_os(base).is_some_and(|base|
                    std::path::PathBuf::from(base).join(dir).join(r"IeumOffice\IeumOffice.exe").is_file()));
            l.button(label("Check Windows defaults|Windows 기본 앱 확인"),
                label("Review remaining types and recheck after changes|남은 확장자만 모아서 확인하고 설정을 바꾸면 다시 검사합니다."),
                label("Review|확인하기"), Act::Wing("defaults",0));
            if let Some((_, _, scope)) = ieum {
                l.button(label("IeumOffice|이음오피스"),
                    label("Documents, Markdown, PDF, spreadsheets and slides|한글 · 문서 · MD · PDF · 표 · 발표"),
                    label("Choose defaults|기본값 선택"),
                    Act::Url(format!("ms-settings:defaultapps?registeredApp{scope}=IeumOffice")));
            }
            for (index, tool, title) in [
                (12, "Wing%20Notepad", "Notepad|메모장"),
                (14, "Wing%20PhotoView", "PhotoView|사진 뷰어"),
                (15, "Wing%20Media%20Player", "Media player|미디어 플레이어"),
            ] {
                if d.original[index] {
                    let types: Vec<_> = catalog()[index]["extensions"].as_array().into_iter().flatten()
                        .filter_map(|e| e.as_str()).map(str::to_uppercase).collect();
                    l.button(label(title), &types.join(" · "), label("Choose defaults|기본값 선택"),
                        Act::Url(format!("ms-settings:defaultapps?registeredAppUser={tool}")));
                }
            }
        }
        l.button(label("All default apps|기본 앱 전체"),"",label("Windows settings|Windows 설정"),Act::Url("ms-settings:defaultapps".into()));
    }
    if group == 2 {
        l.section(label("Wing resources|Wing 자원 관리"));
        l.button(label("System diet|시스템 다이어트"),label("Review startup, usage and restore changes|자동 시작 · 90일 사용 기록 · 선택 적용과 복원"),label("Review|검토"),Act::Wing("diet",0));
        l.button(label("Memory and trends|메모리와 장기 추세"),label("RAMMap, memory growth and comparisons|RAMMap 상세 · 누수 후보 · 전후 비교"),label("Open|열기"),Act::Wing("insights",0));
        l.button(label("Resource usage and history|자원 사용량과 정리 기록"),label("CPU, memory, search and recovery|CPU · 메모리 · 색인 · 자동 복구"),label("Open|열기"),Act::Wing("dashboard",0));
        l.button(label("Check and optimize|안전 정리"),label("Keep open files and transfers|열린 파일과 진행 중인 작업을 보호합니다"),label("Check|검사"),Act::Wing("optimize",0));
        l.button(label("Restore Windows Search|Windows 검색 복원"),label("Use the previous indexing settings|설치 전 검색 서비스와 자동 시작을 복원합니다"),label("Restore|복원"),Act::Wing("restore-search",0));
        if d.original[18] { l.button(label("Save recording|녹화 저장"),"",label("Stop|녹화 중지"),Act::Wing("stop",0)); }
        if d.original[20] { l.button("Argus",label("Processes and resources|실행 중인 앱과 자원 사용량"),label("Open|열기"),Act::Wing("monitor",0)); }
    }
    if group == 3 {
        l.section(label("Recovery|복구"));
        l.button(label("Return to the previous desktop|이전 데스크톱으로 복원"),label("Stop Wing and restore the previous taskbar.|Wing을 중지하고 이전 작업표시줄을 되살립니다."),label("Restore|복원"),Act::Wing("off",0));
        l.button(label("Emergency recovery|긴급 복구"),label("Show Windows taskbar and recover hidden windows.|Windows 작업표시줄과 숨겨진 창을 복원합니다."),label("Recover|복구"),Act::Wing("rescue",0));
        l.button(label("Remove Achmage Wing|Achmage Wing 제거"),label("Close files and finish recording first.|먼저 문서를 저장하고 녹화를 마치세요."),label("Installed apps|설치된 앱"),Act::Url("ms-settings:appsfeatures".into()));
        l.note(label("If the taskbar is unavailable, run aw settings or aw rescue.|작업표시줄이 보이지 않으면 aw settings 또는 aw rescue를 실행하세요."));
    }
}
