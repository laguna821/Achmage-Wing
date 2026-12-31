using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;

internal static partial class WingCheck {
    // The list is compiled into this utility from the files of its own package, never loaded from a writable Wing folder.
    [DllImport("kernel32.dll",EntryPoint="LoadLibraryExW",ExactSpelling=true,CharSet=CharSet.Unicode)]
    static extern IntPtr ModuleFromSystem32(string path,IntPtr file,uint flags);
    [DllImport("kernel32.dll",EntryPoint="GetProcAddress",ExactSpelling=true,CharSet=CharSet.Ansi)]
    static extern IntPtr Entry(IntPtr module,string name);
    [DllImport("kernel32.dll",EntryPoint="GetProcAddress",ExactSpelling=true)]
    static extern IntPtr Number(IntPtr module,IntPtr ordinal);
    [DllImport("kernel32.dll",ExactSpelling=true)]
    static extern bool FreeLibrary(IntPtr module);
    static void Platform() {
        Dictionary<string,Dictionary<string,string[]>> manifest;
        using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("WingImports"))
        using(var reader=new StreamReader(stream,Encoding.ASCII)){
            manifest=Json.Deserialize<Dictionary<string,Dictionary<string,string[]>>>(reader.ReadToEnd());
        }
        var handles=new Dictionary<string,IntPtr>(StringComparer.OrdinalIgnoreCase);
        var funcs=new HashSet<string>();
        Line("제품에 선언된 의존성을 현재 Windows와 대조합니다. 앱은 열지 않습니다.");
        try{
            foreach(var exe in manifest) {
                if(exe.Key=="wing-setup.exe") {
                    Line("wing-setup.exe    .NET Framework 기반 · 현재 점검기도 같은 런타임 사용");
                    continue;
                }
                int total=0,blocked=0,deferred=0;
                var sample=new List<string>();
                foreach(var dep in exe.Value) {
                    bool delay=dep.Key.StartsWith("delay:",StringComparison.Ordinal);
                    string dll=delay?dep.Key.Substring(6):dep.Key;
                    if(!System.Text.RegularExpressions.Regex.IsMatch(dll,@"^[a-z0-9_-]+\.dll$"))throw new InvalidDataException();
                    IntPtr mod;
                    if(!handles.TryGetValue(dll,out mod)){
                        mod=ModuleFromSystem32(dll,IntPtr.Zero,0x800); // LOAD_LIBRARY_SEARCH_SYSTEM32
                        handles.Add(dll,mod);
                    }
                    foreach(string sym in dep.Value) {
                        funcs.Add(dll+"!"+sym);
                        total++;
                        bool ok=mod!=IntPtr.Zero && (sym.StartsWith("#",StringComparison.Ordinal)?
                            Number(mod,new IntPtr(Int32.Parse(sym.Substring(1)))):Entry(mod,sym))!=IntPtr.Zero;
                        if(ok)continue;
                        if(delay)deferred++;else blocked++;
                        string what=(delay?"지연 ":"필수 ")+dll+(mod==IntPtr.Zero?"":"!"+sym);
                        if(sample.Count<4 && !sample.Contains(what))sample.Add(what);
                    }
                }
                Line(exe.Key+"    "+(total-blocked-deferred)+"/"+total+(blocked+deferred==0?"":"    필수 누락 "+blocked+" · 지연 호출 누락 "+deferred));
                if(sample.Count>0)Line("    "+String.Join(", ",sample));
            }
            Line("중복 제외    "+handles.Count+"개 DLL 이름 · "+funcs.Count+"개 함수");
            Line("지연 호출은 특정 기능에서만 필요할 수 있습니다. 이 확인만으로 앱 실행 성공을 판정하지 않습니다.");
        }finally{foreach(IntPtr h in handles.Values)if(h!=IntPtr.Zero)FreeLibrary(h);}
    }
    static void OptionsReport(){
        var names=new[]{"bar","menu","switcher","wm","horizontal","vertical","wheel","overview","key_rescue","files","key_files","name_index","note","calc","photo","media","shot","key_shot","record","key_record","argus","key_monitor","associations","login"};
        var captions=new[]{"작업표시줄","시작 메뉴","Alt+Tab","창 관리","좌우 전환","상하 교환","Win+휠","전체 보기와 일시정지","긴급 복구","탐색기","Win+E","내장 검색","메모장","계산기","사진","미디어","캡처","Win+Shift+S","녹화","Win+Shift+R","Argus","Ctrl+Shift+Esc","앱 연결","로그인 실행"};
        var on=new List<string>();var off=new List<string>();var missing=new List<string>();
        for(int i=0;i<names.Length;i++){
            string bit;
            if(!Options.TryGetValue(names[i],out bit)||(bit!="1"&&bit!="0"))missing.Add(captions[i]);
            else if(bit=="1")on.Add(captions[i]);else off.Add(captions[i]);
        }
        Line("선택됨 "+on.Count+"/24    "+String.Join(", ",on));
        if(off.Count>0)Line("꺼짐    "+String.Join(", ",off));
        if(missing.Count>0)Line("설정 없음 또는 손상    "+String.Join(", ",missing));
        Line("상하 교환과 Win+휠은 위아래 듀얼 모니터 구성에서만 켜집니다.");
        Line("긴급 복구 Win+Ctrl+Esc    "+Yes(On("key_rescue")&&On("wm")));
        Line("Smooth의 Win 단독·Win+숫자·Win+S 등은 시작 메뉴 설정과 실제 입력 처리를 별도로 확인해야 합니다.");
    }
    static void KeyMatrix(Dictionary<string,object> k,string profile,string layout) {
        var map=new Dictionary<string,string>{
            {"Win+F","toggle_fullscreen"},{"Ctrl+Alt+P","toggle_pause"},{"Ctrl+Alt+Space","toggle_overview"},
            {"Win+Left","focus_left"},{"Win+Right","focus_right"},{"Ctrl+Alt+Left","focus_left"},{"Ctrl+Alt+Right","focus_right"},
            {"Win+Shift+Left","move_column_left"},{"Win+Shift+Right","move_column_right"},
            {"Win+Up","swap_vertical_workspaces"},{"Win+Down","swap_vertical_workspaces"},
            {"Ctrl+Alt+Up","swap_vertical_workspaces"},{"Ctrl+Alt+Down","swap_vertical_workspaces"},
            {"Win+Shift+Up","move_to_monitor_up"},{"Win+Shift+Down","move_to_monitor_down"}
        };
        int expected=0,ok=0;
        var fileMissing=new List<string>();var daemonMissing=new List<string>();
        foreach(var pair in map) {
            bool y=pair.Key.EndsWith("Up")||pair.Key.EndsWith("Down");
            bool x=pair.Key.EndsWith("Left")||pair.Key.EndsWith("Right");
            bool active=On("wm") && (x ? On("horizontal") : y ? (On("vertical")&&layout=="stacked") : pair.Key=="Win+F"||On("overview"));
            if(!active)continue;
            expected++;
            bool file=profile.Contains("\""+pair.Key+"\" = \""+pair.Value+"\"");
            bool bound=HasBinding(k,pair.Value,pair.Key);
            if(!file)fileMissing.Add(pair.Key);
            if(!bound)daemonMissing.Add(pair.Key);
            if(file&&bound)ok++;
        }
        Line("LeopardWM 단축키 파일과 실행 중인 설정 일치    "+ok+"/"+expected);
        if(fileMissing.Count>0)Line("배치 설정 누락    "+String.Join(", ",fileMissing));
        if(daemonMissing.Count>0)Line("창 관리기 응답에서 누락    "+String.Join(", ",daemonMissing));
        if(On("wheel") && layout=="stacked")Line("휠 두 방향 설정 있음    "+Yes(profile.Contains("scroll_down = \"swap_vertical_workspaces\"")&&profile.Contains("scroll_up = \"swap_vertical_workspaces\"")));
    }
}
