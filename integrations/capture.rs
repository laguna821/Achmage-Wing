//! Only the standalone capture path is reachable. No tray, bar, startup tasks or shell hooks.
use super::*;
use std::ffi::c_void;
type H = *mut c_void;
#[link(name="kernel32")]
unsafe extern "system" {
    fn CreateEventW(sa:H,manual:i32,set:i32,name:*const u16)->H;
    fn OpenEventW(access:u32,inherit:i32,name:*const u16)->H;
    fn SetEvent(handle:H)->i32;
    fn WaitForSingleObject(handle:H,ms:u32)->u32;
}
struct Event(H);
impl Drop for Event{fn drop(&mut self){unsafe{ CloseHandle(self.0); }}}
fn key(tag:&str)->Vec<u16>{
    format!(r"Local\AchmageWing.Capture.{}.{}",std::env::var("LEOPARDWM_PIPE_SCOPE").unwrap_or_default(),tag).encode_utf16().chain([0]).collect()
}
fn create(tag:&str)->Option<Event>{
    let e=unsafe{CreateEventW(null_mut(),1,0,key(tag).as_ptr())};
    if e.is_null(){return None}
    let other=unsafe{GetLastError()}==183;
    if other{drop(Event(e));None}else{Some(Event(e))}
}
fn stop()->i32{
    unsafe{
        let stop=OpenEventW(2,0,key("Stop").as_ptr());
        if stop.is_null(){return 2}
        let stop=Event(stop);
        let done=OpenEventW(0x100000,0,key("Saved").as_ptr());
        if done.is_null(){return 3}
        let done=Event(done);
        if SetEvent(stop.0)==0{return 4}
        if WaitForSingleObject(done.0,15000)==0{0}else{5}
    }
}
pub(super) fn run()->i32{
    let args:Vec<_>=std::env::args().skip(1).collect();
    let first=args.first().map(String::as_str);
    if first==Some("--stop"){return stop()}
    let video=args.get(1).is_some_and(|v|v=="video");
    if !matches!(first,Some("--clip"|"--shot"|"--edit")){return 2}
    unsafe{
        windows_sys::Win32::UI::HiDpi::SetProcessDpiAwarenessContext(-4isize as _);
        let _=CoInitializeEx(None,COINIT_APARTMENTTHREADED);
        winrust_common::style::load_private_fonts();
        let (mut token,mut input):(usize,GdiplusStartupInput)=(0,zeroed());
        input.GdiplusVersion=1;
        if GdiplusStartup(&mut token,&input,null_mut())!=0{return 10}
        if first==Some("--edit"){
            return if args.get(1).is_some_and(|p|shot::edit(std::path::Path::new(p))){0}else{11}
        }
        if first==Some("--shot"){return if screenshot().is_some(){0}else{12}}
        let Some(_overlay)=create("Overlay") else{return 8};
        {
            let test=OpenEventW(0x100000,0,key("Stop").as_ptr());
            if !test.is_null(){CloseHandle(test);return 8;}
        }
        clip::run(video);
        if !rec::running() && rec::DONE.lock().map_or(true,|v|v.is_none()){return 0}
        let Some(stop_event)=create("Stop") else{rec::finish();return 9};
        let Some(saved)=create("Saved") else{rec::finish();return 9};
        drop(_overlay);
        while rec::running(){
            if WaitForSingleObject(stop_event.0,80)==0 {
                rec::stop();
                while rec::running(){std::thread::sleep(std::time::Duration::from_millis(40));}
            }
        }
        if let Ok(mut guard)=rec::DONE.lock(){
            if let Some(Ok((file,why,missing_mic)))=guard.take(){
                if std::fs::metadata(&file).is_ok_and(|m|m.len()>0) {
                    SetEvent(saved.0);
                    if why.is_some() || missing_mic {return 13}
                    return 0
                }
            }
        }
        MessageBoxW(null_mut(),wide("The recording could not be finalized. Check Videos and free space.").as_ptr(),wide("Achmage Wing Capture").as_ptr(),MB_ICONERROR);
        14
    }
}
