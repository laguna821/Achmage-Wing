//! Standalone capture only. No tray, bar, startup tasks or shell hooks.
use super::*;
use std::time::Duration;
use windows_sys::Win32::System::Threading::{
    CreateEventW, EVENT_MODIFY_STATE, OpenEventW, SYNCHRONIZATION_SYNCHRONIZE, SetEvent,
    WaitForMultipleObjects, WaitForSingleObject,
};

pub(crate) const SET_MODE: u32 = WM_APP + 33;
pub(crate) const MODE_READY: usize = 0x5747;

fn switch_result(delivered: bool, reply: usize) -> i32 {
    if delivered && reply == MODE_READY { 0 } else { 8 }
}

pub(crate) fn key(tag: &str) -> Vec<u16> {
    #[cfg(test)]
    let scope = format!("Test.{}", std::process::id());
    #[cfg(not(test))]
    let scope = std::env::var("LEOPARDWM_PIPE_SCOPE").unwrap_or_default();
    wide(&format!(r"Local\AchmageWing.Capture.{scope}.{tag}"))
}

struct Event(HANDLE);

impl Drop for Event {
    fn drop(&mut self) {
        unsafe { CloseHandle(self.0); }
    }
}

impl Event {
    fn create(tag: &str) -> Option<Self> {
        let name = key(tag);
        unsafe {
            let handle = CreateEventW(null(), 1, 0, name.as_ptr());
            if handle.is_null() { return None; }
            let event = Self(handle);
            (GetLastError() != ERROR_ALREADY_EXISTS).then_some(event)
        }
    }

    fn open(tag: &str, access: u32) -> Option<Self> {
        let handle = unsafe { OpenEventW(access, 0, key(tag).as_ptr()) };
        if handle.is_null() { None } else { Some(Self(handle)) }
    }

    fn signal(&self) -> bool {
        unsafe { SetEvent(self.0) != 0 }
    }

    fn signaled(&self) -> bool {
        unsafe { WaitForSingleObject(self.0, 0) == WAIT_OBJECT_0 }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Request { Photo, Video, RecordKey, Stop }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Action { Overlay(bool), Stop, Ignore, Busy, NotRecording }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Phase { Selecting, Recording, Saving }

fn action(request: Request, phase: Phase) -> Action {
    match (request, phase) {
        (Request::Stop, Phase::Selecting) => Action::NotRecording,
        (Request::Stop, _) | (Request::RecordKey, Phase::Recording) => Action::Stop,
        (Request::RecordKey, Phase::Saving) => Action::Ignore,
        (Request::Photo, Phase::Selecting) => Action::Overlay(false),
        (Request::Video | Request::RecordKey, Phase::Selecting) => Action::Overlay(true),
        _ => Action::Busy,
    }
}

// Only the overlay's UI thread may change the selection. A second process can
// arrive while the first is still constructing its window.
fn switch_mode(video: bool) -> i32 {
    let class = wide("WinRustClip");
    let scope = key("Overlay");
    for _ in 0..40 {
        unsafe {
            let mut hwnd = null_mut();
            loop {
                hwnd = FindWindowExW(null_mut(), hwnd, class.as_ptr(), null());
                if hwnd.is_null() { break; }
                if GetPropW(hwnd, scope.as_ptr()) == hwnd {
                    // The UI can reject a switch during a drag, annotation or scroll.
                    // A queued message alone does not mean the requested mode is active.
                    let mut reply = 0;
                    let sent = SendMessageTimeoutW(hwnd, SET_MODE, video as usize, 0,
                        SMTO_ABORTIFHUNG | SMTO_BLOCK | SMTO_ERRORONEXIT, 1_500, &mut reply);
                    return switch_result(sent != 0, reply);
                }
            }
        }
        if Event::open("Overlay", SYNCHRONIZATION_SYNCHRONIZE).is_none() { break; }
        thread::sleep(Duration::from_millis(20));
    }
    8
}

fn stop(stop: &Event) -> i32 {
    let Some(saved) = Event::open("Saved", SYNCHRONIZATION_SYNCHRONIZE) else { return 3 };
    // A recorder started by 1.5.1 only has Saved.
    let failed = Event::open("Failed", SYNCHRONIZATION_SYNCHRONIZE);
    if !stop.signal() { return 4; }
    let events = [saved.0, failed.as_ref().map_or(null_mut(), |e| e.0)];
    let count = if failed.is_some() { 2 } else { 1 };
    match unsafe { WaitForMultipleObjects(count, events.as_ptr(), 0, 15_000) } {
        WAIT_OBJECT_0 => 0,
        1 => 14,
        _ => 5,
    }
}

// Stop can also originate in the recorder's floating controls.
pub(crate) fn mark_saving() {
    if let Some(stop) = Event::open("Stop", EVENT_MODIFY_STATE) {
        stop.signal();
    }
}

fn record() -> Result<(bool, bool), i32> {
    // Publish Stop last. A caller that sees it can already open both replies.
    let Some(saved) = Event::create("Saved") else { rec::finish(); return Err(9) };
    let Some(failed) = Event::create("Failed") else { rec::finish(); return Err(9) };
    let Some(stop) = Event::create("Stop") else { rec::finish(); return Err(9) };
    while rec::running() {
        if unsafe { WaitForSingleObject(stop.0, 80) } == WAIT_OBJECT_0 {
            rec::stop();
            while rec::running() { thread::sleep(Duration::from_millis(40)); }
        }
    }
    stop.signal();
    let result = rec::DONE.lock().ok().and_then(|mut guard| guard.take());
    if let Some(Ok((file, why, missing_mic))) = result
        && std::fs::metadata(&file).is_ok_and(|m| m.is_file() && m.len() > 0)
    {
        if !saved.signal() { return Err(4); }
        return Ok((why.is_some(), missing_mic));
    }
    failed.signal();
    Err(14)
}

fn capture(request: Request) -> i32 {
    let stop_event = Event::open("Stop", EVENT_MODIFY_STATE | SYNCHRONIZATION_SYNCHRONIZE);
    let phase = match &stop_event {
        Some(e) if e.signaled() => Phase::Saving,
        Some(_) => Phase::Recording,
        None => Phase::Selecting,
    };
    let video = match action(request, phase) {
        Action::Overlay(video) => video,
        Action::Stop => return stop_event.as_ref().map_or(2, stop),
        Action::Ignore => return 0,
        Action::Busy => return 8,
        Action::NotRecording => return 2,
    };
    let Some(overlay) = Event::create("Overlay") else { return switch_mode(video) };
    // Keep ownership through finalization. A competing request must not open
    // another overlay between the recording and the Saved/Failed reply.
    if Event::open("Stop", SYNCHRONIZATION_SYNCHRONIZE).is_some() { return 8; }
    unsafe {
        if !init() { return 10; }
        clip::run(video);
    }
    if !rec::running() && rec::DONE.lock().is_ok_and(|v| v.is_none()) { return 0; }
    let result = record();
    // A notice must not keep the capture session occupied.
    drop(overlay);
    let (message, icon, code) = match result {
        Ok((false, false)) => return 0,
        Ok((true, false)) => ("The recording ended early. The available video was saved.", MB_ICONWARNING, 13),
        Ok((false, true)) => ("The recording was saved without microphone audio.", MB_ICONWARNING, 13),
        Ok((true, true)) => ("The recording ended early and was saved without microphone audio.", MB_ICONWARNING, 13),
        Err(14) => ("The recording could not be finalized. Check Videos and free space.", MB_ICONERROR, 14),
        Err(code) => return code,
    };
    unsafe { MessageBoxW(null_mut(), wide(message).as_ptr(), wide("Achmage Wing Capture").as_ptr(), icon); }
    code
}

unsafe fn init() -> bool {
    windows_sys::Win32::UI::HiDpi::SetProcessDpiAwarenessContext(-4isize as _);
    let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
    winrust_common::style::load_private_fonts();
    let (mut token, mut input): (usize, GdiplusStartupInput) = (0, zeroed());
    input.GdiplusVersion = 1;
    GdiplusStartup(&mut token, &input, null_mut()) == 0
}

pub(super) fn run() -> i32 {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let request = match args.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["--record-key"] => Request::RecordKey,
        ["--clip", "video"] => Request::Video,
        ["--clip"] => Request::Photo,
        ["--stop"] => Request::Stop,
        ["--shot"] => unsafe {
            if !init() { return 10; }
            return if screenshot().is_some() { 0 } else { 12 };
        },
        ["--edit", path] => unsafe {
            if !init() { return 10; }
            return if shot::edit(std::path::Path::new(path)) { 0 } else { 11 };
        },
        _ => return 2,
    };
    capture(request)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mode_switch_needs_a_positive_reply_from_the_overlay() {
        assert_eq!(switch_result(true, MODE_READY), 0);
        assert_eq!(switch_result(true, 0), 8);
        assert_eq!(switch_result(false, MODE_READY), 8);
    }

    #[test]
    fn stop_waits_for_the_recorder_reply_and_ignores_a_second_key() {
        let saved = Event::create("Saved").unwrap();
        let failed = Event::create("Failed").unwrap();
        let stop_event = Event::create("Stop").unwrap();
        assert_eq!(capture(Request::Video), 8);
        assert!(!stop_event.signaled());
        let recorder = thread::spawn(|| {
            let received = Event::open("Stop", SYNCHRONIZATION_SYNCHRONIZE).unwrap();
            assert_eq!(unsafe { WaitForSingleObject(received.0, 2_000) }, WAIT_OBJECT_0);
            assert_eq!(capture(Request::RecordKey), 0);
            assert!(Event::open("Failed", EVENT_MODIFY_STATE).unwrap().signal());
        });
        assert_eq!(capture(Request::RecordKey), 14);
        recorder.join().unwrap();
        drop(failed);
        assert!(saved.signal());
        assert_eq!(capture(Request::Stop), 0);
    }

    #[test]
    fn shortcuts_choose_a_mode_without_starting_or_stopping_an_overlay() {
        assert_eq!(action(Request::Photo, Phase::Selecting), Action::Overlay(false));
        for request in [Request::Video, Request::RecordKey] {
            assert_eq!(action(request, Phase::Selecting), Action::Overlay(true));
        }
        assert_eq!(action(Request::Stop, Phase::Selecting), Action::NotRecording);
    }

    #[test]
    fn only_the_record_key_toggles_and_repeats_during_save_are_ignored() {
        assert_eq!(action(Request::RecordKey, Phase::Recording), Action::Stop);
        assert_eq!(action(Request::RecordKey, Phase::Saving), Action::Ignore);
        for phase in [Phase::Recording, Phase::Saving] {
            assert_eq!(action(Request::Stop, phase), Action::Stop);
            for request in [Request::Photo, Request::Video] {
                assert_eq!(action(request, phase), Action::Busy);
            }
        }
    }
}
