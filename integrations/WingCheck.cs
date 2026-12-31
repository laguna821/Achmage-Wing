// Achmage Wing @VERSION@ install auditor. Read-only, never elevated. Outputs fixed labels/counts only.
using System;
using System.IO;
using System.IO.Pipes;
using System.Diagnostics;
using System.Drawing;
using System.Security.Principal;
using System.Security.Cryptography;
using System.Security.AccessControl;
using System.Collections.Generic;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

internal static partial class WingCheck {
    static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string Root = Path.Combine(Local, @"Programs\Achmage Wing");
    static readonly string Home = Path.Combine(Local, @"Achmage\Wing");
    static readonly string ProgramDir = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
    static readonly string Scope = "wing-" + WindowsIdentity.GetCurrent().User.Value.ToLowerInvariant();
    static readonly int Session = Process.GetCurrentProcess().SessionId;
    static readonly string InventoryHash = "@INVENTORY@";
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength=1048576, RecursionLimit=30 };
    static readonly Dictionary<string,string> Options = new Dictionary<string,string>();
    static readonly StringBuilder Log = new StringBuilder();
    static readonly List<int> WmOwners = new List<int>();
    static readonly List<int> KeyOwners = new List<int>(), BarOwners = new List<int>();
    static bool Signal(string name) {
        try{using(var e=EventWaitHandle.OpenExisting(@"Local\AchmageWing."+name,EventWaitHandleRights.Synchronize))return e.WaitOne(0);}
        catch{return false;}
    }
    static bool Hook(List<int> owners,string key){return owners.Exists(id=>Signal(key+id));}
    static bool Eq(string a,string b) {return string.Equals(a,b,StringComparison.OrdinalIgnoreCase);}
    static bool On(string option) {return Options.ContainsKey(option) && Options[option]=="1";}
    static string Yes(bool ok) {return ok ? "예" : "아니요";}
    static void Line(string text) { Log.AppendLine(text); }
    static void Stage(string section,Action check) {
        Line(""); Line("■ "+section);
        try {check();} catch(Exception e) {Line("일부 확인 불가 ("+e.GetType().Name+")");}
    }
    static string Read(RegistryKey key,string path,string name) {
        using(var k=key.OpenSubKey(path,false)) return k==null ? "" : (k.GetValue(name) as string ?? "");
    }
    static string Hex(string file) {
        using(var s=new FileStream(file,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete))
        using(var hash=SHA256.Create()) return BitConverter.ToString(hash.ComputeHash(s)).Replace("-","");
    }
    static string Tiny(string file) {
        if(!File.Exists(file)) return "";
        using(var s=new FileStream(file,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)){
            if(s.Length>1048576) throw new InvalidDataException();
            using(var r=new StreamReader(s,Encoding.UTF8,true)) return r.ReadToEnd();
        }
    }
    static int Owned(string rel) {
        int count=0,other=0,unknown=0;
        string target=Path.Combine(Root,rel);
        foreach(var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(rel))) using(p) {
            try {
                if(p.SessionId!=Session || p.HasExited) continue;
                if(!Eq(p.MainModule.FileName,target)){other++;continue;}
                count++;
                if(Eq(rel,"aw.exe"))KeyOwners.Add(p.Id);
                if(Eq(rel,@"bar\smooth.exe"))BarOwners.Add(p.Id);
                if(Eq(rel,@"wm\leopardwm.exe")) WmOwners.Add(p.Id);
            } catch {unknown++;}
        }
        Line(Path.GetFileName(rel)+"    Wing "+count+"개 · 다른 경로 "+other+"개 · 확인 불가 "+unknown+"개");
        return count;
    }
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]
    static extern int GetCurrentPackageFullName(ref uint length,IntPtr buffer);
    static void Host() {
        uint length=0;
        if(GetCurrentPackageFullName(ref length,IntPtr.Zero)!=15700)
            Line("패키지 실행 환경입니다. 일반 데스크톱 계정의 연결 결과와 다를 수 있습니다.");
        if(new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))
            Line("관리자 계정으로 실행 중입니다. 일반 실행 결과와 다를 수 있습니다.");
        int build;
        if(!Int32.TryParse(Read(Registry.LocalMachine,@"SOFTWARE\Microsoft\Windows NT\CurrentVersion","CurrentBuildNumber"),out build)) build=0;
        Line("Windows 빌드 "+build+" · "+(Environment.Is64BitOperatingSystem?"64비트":"32비트")+" · 모니터 "+Screen.AllScreens.Length+"대");
        if(build>0 && build<17763)Line("Wing이 지원하는 가장 낮은 빌드(17763)보다 낮습니다.");
        if(build>0 && build<22000)Line("Windows 10용 파일 형식별 연결 검사 · 현재 선택한 앱은 아래에서 확인하세요.");
        if(build>0 && build<19045)Line("내장 Argus 원본의 지원 하한(19045)보다 낮습니다.");
        string sub=@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\AchmageWing";
        string version=Read(Registry.CurrentUser,sub,"DisplayVersion");
        Line("앱 제거 등록    "+(version==""?"없음":System.Text.RegularExpressions.Regex.IsMatch(version,@"^\d+\.\d+\.\d+$")?version:"다른 버전"));
        var ver=System.Text.RegularExpressions.Regex.Match(Tiny(Path.Combine(Root,"wing.lock.json")),@"""version""\s*:\s*""(\d+\.\d+\.\d+)""");
        Line("설치 폴더의 패키지 버전    "+(ver.Success?ver.Groups[1].Value:"확인 불가"));
        if(ver.Success && version!="" && !Eq(version,ver.Groups[1].Value))Line("주의    앱 제거에 표시된 버전과 설치된 파일의 버전이 다릅니다.");
        Line("현재 계정 설치 경로 일치    "+Yes(Eq(Read(Registry.CurrentUser,sub,"InstallLocation"),Root)));
        Line("설정 파일 있음    "+Yes(File.Exists(Path.Combine(Home,"wing.ini"))));
        Line("업데이트 보류 폴더 있음    "+Yes(Directory.Exists(Root+".wing-next")||Directory.Exists(Root+".wing-backup")));
        foreach(string line in Tiny(Path.Combine(Home,"wing.ini")).Split('\n')){
            int i=line.IndexOf('=');if(i>0) Options[line.Substring(0,i)]=line.Substring(i+1).Trim();
        }
        Line("설정의 사용자 범위 일치    "+Yes(Options.ContainsKey("scope") && Eq(Options["scope"],Scope)));
        string run=Read(Registry.CurrentUser,@"Software\Microsoft\Windows\CurrentVersion\Run","AchmageWing");
        Line("로그인 실행 설정    "+Yes(On("login"))+" · 실행 명령 일치 "+Yes(Eq(run,"\""+Root+"\\wing-session.exe\" start")));
        using(var k=Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run")){
            byte[] flag=k==null?null:k.GetValue("AchmageWing") as byte[];
            if(flag!=null && flag.Length>0) Line("Windows 시작 앱 상태 코드    "+flag[0]);
        }
    }
    static void Inventory() { CheckFiles(Root); }
    static void CheckFiles(string directory) {
        string path=Path.Combine(directory,"inventory.json");
        if(!File.Exists(path)){Line("설치 파일 목록이 없습니다.");return;}
        if(new FileInfo(path).Length>1048576){Line("설치 파일 목록의 크기가 올바르지 않습니다.");return;}
        byte[] data=File.ReadAllBytes(path);
        using(var sha=SHA256.Create()) {
            if(!Eq(BitConverter.ToString(sha.ComputeHash(data)).Replace("-",""),InventoryHash)) {
                Line("이 점검기(@VERSION@)와 함께 나온 목록이 아닙니다. 다른 버전 또는 변경된 목록이므로 개별 비교를 건너뜁니다.");return;
            }
        }
        var manifest=Json.Deserialize<Dictionary<string,string>>(Encoding.UTF8.GetString(data));
        int count=0;
        foreach(var kv in manifest){
            try{
                string f=Path.Combine(directory,kv.Key.Replace('/','\\'));
                if(!File.Exists(f))Line("누락    "+kv.Key);
                else if(!Eq(Hex(f),kv.Value))Line("해시 불일치    "+kv.Key);
                else count++;
            } catch {Line("읽기 실패    "+kv.Key);}
        }
        Line("공개 설치본과 일치    "+count+"/"+manifest.Count);
    }
    [DllImport("kernel32.dll",SetLastError=true)]
    static extern bool GetNamedPipeServerProcessId(Microsoft.Win32.SafeHandles.SafePipeHandle pipe,out uint pid);
    static Dictionary<string,object> Query(bool keys) {
        string pipeName="leopardwm_"+Scope.Substring(0,Math.Min(64,Scope.Length));
        using(var p=new NamedPipeClientStream(".",pipeName,PipeDirection.InOut,PipeOptions.Asynchronous,TokenImpersonationLevel.Identification)){
            p.Connect(900);
            uint pid;
            if(!GetNamedPipeServerProcessId(p.SafePipeHandle,out pid)||!WmOwners.Contains((int)pid))throw new InvalidDataException();
            byte[] msg=Encoding.ASCII.GetBytes(keys?"{\"type\":\"query_hotkeys\"}\n":"{\"type\":\"health_check\"}\n");
            if(!p.WriteAsync(msg,0,msg.Length).Wait(750)) throw new TimeoutException();
            var sw=Stopwatch.StartNew();
            byte[] reply=new byte[524288];
            int off=0;
            while(off<reply.Length && sw.ElapsedMilliseconds<2000){
                var t=p.ReadAsync(reply,off,reply.Length-off);
                if(!t.Wait(1500))throw new TimeoutException();
                if(t.Result<=0)break;
                int nl=Array.IndexOf<byte>(reply,10,off,t.Result);
                if(nl>=0){off=nl;break;}
                off+=t.Result;
            }
            if(off==0||off>=reply.Length) throw new InvalidDataException();
            var result=Json.Deserialize<Dictionary<string,object>>(Encoding.UTF8.GetString(reply,0,off));
            if((string)result["status"]!=(keys?"hotkey_list":"health_info")) throw new InvalidDataException();
            return result;
        }
    }
    static bool HasBinding(Dictionary<string,object> r,string action,string chord) {
        foreach(Dictionary<string,object> row in (System.Collections.IEnumerable)r["hotkeys"])
            if(Eq((string)row["action_id"],action)) foreach(string key in (System.Collections.IEnumerable)row["bindings"])if(Eq(key,chord))return true;
        return false;
    }
    static void Keys() {
        int count=Owned("aw.exe");
        Owned(@"bar\smooth.exe");Owned(@"wm\leopardwm.exe");Owned(@"wm\leopardwm-watchdog.exe");
        Line("Wing 단축키 등록 확인    "+Yes(Hook(KeyOwners,"Keys.Ready.")));
        Line("Smooth 입력 등록 확인    "+Yes(Hook(BarOwners,"Smooth.Keys.")));
        bool guard=false;
        try{using(var e=EventWaitHandle.OpenExisting(@"Local\AchmageWing.Guard.Stop.v1",EventWaitHandleRights.Synchronize))guard=!e.WaitOne(0);}catch{}
        Line("자동 복구 감시    "+Yes(guard));
        bool marker=false;
        try{using(var e=EventWaitHandle.OpenExisting(@"Local\AchmageWing.Keys.Stop.v1",EventWaitHandleRights.Synchronize)){marker=true;}}
        catch(WaitHandleCannotBeOpenedException){}
        Line("Wing 단축키 세션 표시    "+Yes(marker)+" · aw 프로세스 있음 "+Yes(count>0));
        Line("Win+Shift+S    설정 "+Yes(On("shot")&&On("key_shot"))+" · 캡처 파일 있음 "+Yes(File.Exists(Path.Combine(Root,@"capture\wing-capture.exe"))));
        Line("Win+E    "+Yes(On("files")&&On("key_files"))+"    Win+Shift+R    "+Yes(On("record")&&On("key_record"))+"    Ctrl+Shift+Esc    "+Yes(On("argus")&&On("key_monitor")));
        string layout=Options.ContainsKey("layout")?Options["layout"]:"";
        if(layout!="single" && layout!="stacked" && layout!="side")layout="unknown";
        string profile=Tiny(Path.Combine(Home,"profile-"+layout+".toml"));
        Line("Win+F    창 관리 설정 "+Yes(On("wm"))+" · "+layout+" 프로필에 연결 있음 "+Yes(profile.Contains("\"Win+F\" = \"toggle_fullscreen\"")));
        if(WmOwners.Count==0){Line("현재 계정의 Wing 창 관리 프로세스를 찾지 못했습니다.");return;}
        try{
            var k=Query(true);
            Line("창 관리기 응답    Win+F 연결 "+Yes(HasBinding(k,"toggle_fullscreen","Win+F"))+" · 왼쪽 "+Yes(HasBinding(k,"focus_left","Win+Left"))+" · 오른쪽 "+Yes(HasBinding(k,"focus_right","Win+Right")));
            Line("키 구성 경고    "+((System.Collections.ICollection)k["issues"]).Count+"건");
            KeyMatrix(k,profile,layout);
        } catch(Exception e){Line("창 관리기 단축키 응답 확인 불가 ("+e.GetType().Name+")");}
        try{
            var h=Query(false);
            Line("창 관리기 정상 응답    "+Yes((bool)h["healthy"])+" · 일시정지 "+Yes((bool)h["paused"])+" · 권한 차이로 제외된 창 "+((System.Collections.ICollection)h["elevation_blocked_windows"]).Count+"개");
        }catch(Exception e){Line("창 관리기 상태 확인 불가 ("+e.GetType().Name+")");}
    }
    [DllImport("shlwapi.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]
    static extern int AssocQueryStringW(uint flags,int kind,string ext,string verb,StringBuilder result,ref uint size);
    static string Resolve(string ext){
        uint length=4096;
        var buf=new StringBuilder((int)length);
        return AssocQueryStringW(0,2,ext,null,buf,ref length)==0?buf.ToString():"";
    }
    // IeumOffice installs for every user of the PC, or for one.
    static string Office(){
        string shared=Path.Combine(ProgramDir,@"IeumOffice\IeumOffice.exe"),own=Path.Combine(Local,@"Programs\IeumOffice\IeumOffice.exe");
        return !File.Exists(shared)&&File.Exists(own)?own:shared;
    }
    // From 0.14.4 on, IeumOffice opens the whole list. An older one opens only what it registered.
    static ICollection<string> OfficeTypes(string office,ICollection<string> all){
        var v=FileVersionInfo.GetVersionInfo(office);
        if(new Version(v.FileMajorPart,v.FileMinorPart,v.FileBuildPart)>=new Version(0,14,4))return all;
        var own=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(var hive in new[]{Registry.LocalMachine,Registry.CurrentUser})
            using(var k=hive.OpenSubKey(@"SOFTWARE\IeumOffice\Capabilities\FileAssociations",false))
                if(k!=null)foreach(string name in k.GetValueNames())own.Add(name.TrimStart('.'));
        own.IntersectWith(all);
        return own;
    }
    // The list that setup connects is compiled in, like the imports. A writable folder has no say.
    static Dictionary<string,List<string>> Types(){
        var result=new Dictionary<string,List<string>>();
        using(var stream=System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("WingFeatures"))
        using(var reader=new StreamReader(stream,Encoding.UTF8))
            foreach(var row in Json.Deserialize<List<Dictionary<string,object>>>(reader.ReadToEnd())){
                string key=(string)row["key"];
                var source=row;
                if(row.ContainsKey("ieumOffice")){key="ieum";source=(Dictionary<string,object>)row["ieumOffice"];}
                if(!source.ContainsKey("extensions"))continue;
                result[key]=new List<string>();
                foreach(string ext in (System.Collections.IEnumerable)source["extensions"])result[key].Add(ext);
            }
        return result;
    }
    static string Chosen(string ext){
        string path=@"Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\."+ext;
        string latest=Read(Registry.CurrentUser,path+@"\UserChoiceLatest\ProgId","ProgId");
        return latest!=""?latest:Read(Registry.CurrentUser,path+@"\UserChoice","ProgId");
    }
    static void Defaults() {
        var expected=new Dictionary<string,string>();
        string office=Office();
        bool officeFound=File.Exists(office);
        Line("파일 연결 설정    "+Yes(On("associations"))+" · 이음오피스 설치됨 "+Yes(officeFound));
        if(!On("associations"))return;
        var types=Types();
        // One app for each type, in the order that setup uses.
        if(officeFound)foreach(string ext in OfficeTypes(office,types["ieum"]))if(ext!="txt"||!On("note"))expected[ext]="Wing IeumOffice";
        var apps=new[]{new[]{"note","Wing Notepad"},new[]{"photo","Wing PhotoView"},new[]{"media","Wing Media Player"}};
        foreach(var app in apps)if(On(app[0]))foreach(string ext in types[app[0]])if(!expected.ContainsKey(ext))expected[ext]=app[1];
        var pending=new List<string>();var unknown=new List<string>();var missing=new List<string>();var others=new List<string>();
        int match=0;
        foreach(var pair in expected) {
            string id=Chosen(pair.Key);
            if(id.StartsWith("Achmage",StringComparison.OrdinalIgnoreCase)&&!id.StartsWith("AchmageWing.",StringComparison.OrdinalIgnoreCase)){others.Add("."+pair.Key);continue;}
            string file=pair.Value=="Wing IeumOffice"?office:Path.Combine(Root,@"launchers\"+pair.Value+".exe");
            string selected=Resolve("."+pair.Key);
            if(!File.Exists(file))missing.Add("."+pair.Key);
            if(selected=="")unknown.Add("."+pair.Key);
            else if(Eq(selected,file)&&File.Exists(file))match++;
            else pending.Add("."+pair.Key);
        }
        Line("Windows에서 연결 대상 확인    "+match+"/"+(expected.Count-others.Count));
        if(others.Count>0)Line("사용자가 고른 다른 Achmage 앱 유지    "+String.Join(" ",others));
        if(pending.Count>0)Line("다른 대상 또는 실행 파일 누락    "+String.Join(" ",pending));
        if(unknown.Count>0)Line("결정할 수 없음    "+String.Join(" ",unknown));
        if(missing.Count>0)Line("대상 파일 없음    "+String.Join(" ",missing));
        if(!officeFound)Line("이음오피스가 없어 PDF·오피스 문서 등은 연결 대상에서 빠집니다.");
    }
    static void Routes() {
        string cmd="\""+Root+"\\launchers\\Wing Files.exe\" \"%1\\.\"";
        string entry="\""+Root+"\\launchers\\Wing Files.exe\" ";
        foreach(string cls in new[]{"Directory","Drive","Folder","CLSID\\{20D04FE0-3AEA-1069-A2D8-08002B30309D}","CLSID\\{645FF040-5081-101B-9F08-00AA002F954E}"}){
            string expected=cmd,label=cls;
            if(cls=="Folder")expected=entry+"\"%1\"";
            else if(cls.StartsWith("CLSID")){bool pc=cls.Contains("20D04FE0");expected=entry+(pc?"shell:MyComputerFolder":"shell:RecycleBinFolder");label=pc?"내 PC":"휴지통";}
            string actual=Read(Registry.ClassesRoot,cls+@"\shell\open\command",null);
            bool verb=expected!=cmd || Eq(Read(Registry.ClassesRoot,cls+@"\shell",null),"open");
            Line(label+"    "+(Eq(actual,expected)&&verb?"Wing 열기 명령 일치":actual==""?"Wing 명령 없음 또는 조회 불가":"명령 또는 기본 동작 다름"));
        }
        string explore=Read(Registry.ClassesRoot,@"Folder\shell\explore\command",null);
        Line("Folder 탐색 명령    "+(Eq(explore,entry+"\"%1\"")?"Wing 일치":"Wing과 다름 또는 조회 불가"));
        Line("폴더 적용 기록    "+Yes(File.Exists(Path.Combine(Home,"folder-owner.json")))+" · 추가 경로 기록 "+Yes(File.Exists(Path.Combine(Home,"wing-shell-11.json"))));
        if(Tiny(Path.Combine(Home,"wing-shell-11.json")).Contains(@"Folder\\shell\\open\\command") && !Eq(Read(Registry.ClassesRoot,@"Folder\shell\open\command",null),entry+"\"%1\""))
            Line("주의    Folder 열기 기록이 남아 있지만 Windows에서 확인한 실제 명령은 다릅니다.");
        string task=Read(Registry.LocalMachine,@"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\taskmgr.exe","Debugger");
        string folder=Path.Combine(ProgramDir,"Argus Privileged");
        string launch=Path.Combine(folder,"argus-taskmgr-launcher.exe");
        Line("작업 관리자 경로    "+(task==""?"Windows 기본 또는 미등록":Eq(task,"\""+launch+"\" --task-manager")?"Argus 등록":"기타"));
        Line("Argus 실행 파일 두 개 있음    "+Yes(File.Exists(launch)&&File.Exists(Path.Combine(folder,"argus-taskmgr-ui.exe"))));
        foreach(string name in new[]{"AchmageWingMaintenance","ArgusPrivileged"}){
            using(var service=new System.ServiceProcess.ServiceController(name)){
                try{
                    string mode="";
                    using(var k=Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\"+name))
                        if(k!=null && (int)k.GetValue("Start",0)==3)mode=" · 필요할 때 실행";
                    Line(name+"    "+service.Status+mode);
                }catch{Line(name+"    미등록 또는 상태 조회 불가");}
            }
        }
        string start=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs),"Achmage Wing");
        int seen=0;
        foreach(string name in new[]{"파일 탐색기 · RustyFiles","파일 검색 · Wing Search","메모장 · Wing Notepad","계산기 · Wing Calculator","사진 · Wing PhotoView","미디어 플레이어 · Wing Media Player","캡처 도구 · Wing Capture","작업 관리자 · Argus"})
            if(File.Exists(Path.Combine(start,name+".lnk"))) seen++;
        Line("시작 메뉴의 Wing 앱 바로가기 파일    "+seen+"/8");
        Line("Vicinae 설치 경로 확인    "+Yes(File.Exists(Path.Combine(Local,@"Programs\Vicinae\bin\vicinae-server.exe")))+" · 연동 기록 있음 "+Yes(File.Exists(Path.Combine(Home,"vicinae-owner.json"))));
    }
    // Work with structured fields only. Never export event text, paths, usernames, or dumps.
    static string OwnedBinary(string value,IEnumerable<string> paths) {
        if(String.IsNullOrEmpty(value) || value.Length>1024)return null;
        foreach(string path in paths) if(Eq(value,path))return Path.GetFileName(path);
        return null;
    }
    static void Failures() {
        var paths=new List<string>();
        using(var stream=System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("WingImports"))
        using(var reader=new StreamReader(stream,Encoding.ASCII))
            foreach(string key in Json.Deserialize<Dictionary<string,Dictionary<string,string[]>>>(reader.ReadToEnd()).Keys)
                paths.Add(Path.Combine(Root,key.Replace('/','\\')));
        paths.Add(Path.Combine(ProgramDir,@"Argus Privileged\argus-taskmgr-ui.exe"));
        paths.Add(Path.Combine(ProgramDir,@"Argus Privileged\argus-taskmgr-launcher.exe"));
        var q=new System.Diagnostics.Eventing.Reader.EventLogQuery("Application",
            System.Diagnostics.Eventing.Reader.PathType.LogName,
            "*[System[TimeCreated[timediff(@SystemTime) <= 604800000] and ((Provider[@Name='Application Error'] and EventID=1000) or (Provider[@Name='Application Hang'] and EventID=1002) or (Provider[@Name='SideBySide'] and EventID=33))]]");
        q.ReverseDirection=true;
        var counts=new SortedDictionary<string,int>();
        var times=new Dictionary<string,string>();
        int scanned=0;
        using(var reader=new System.Diagnostics.Eventing.Reader.EventLogReader(q)) {
            while(scanned<512){
                using(var row=reader.ReadEvent()){
                    if(row==null)break;
                    scanned++;
                    foreach(var field in row.Properties) {
                        string name=OwnedBinary(field.Value as string,paths);
                        if(name==null)continue;
                        string key=name+(row.Id==1000?" · 비정상 종료":row.Id==1002?" · 응답 없음":" · 구성 요소 오류");
                        if(!counts.ContainsKey(key)){
                            counts[key]=0;
                            times[key]=row.TimeCreated.HasValue?row.TimeCreated.Value.ToLocalTime().ToString("yyyy-MM-dd HH:mm"):"시각 미상";
                        }
                        counts[key]++;
                        break;
                    }
                }
            }
        }
        Line("최근 7일간 Windows 응용 프로그램 오류 중 설치 경로가 일치하는 항목만 집계합니다.");
        foreach(var item in counts)Line(item.Key+"    "+item.Value+"건 · 최근 "+times[item.Key]);
        if(counts.Count==0)Line("일치하는 기록이 없습니다. 실행 성공 여부는 별도 확인이 필요합니다.");
        if(scanned==512)Line("대상 이벤트가 많아 가장 최근 512건까지 확인했습니다.");
    }
    static void LastReport(){
        string raw=Tiny(Path.Combine(Home,"session-report.json"));
        if(raw.Length==0){Line("저장된 결과가 없습니다.");return;}
        var rows=Json.Deserialize<Dictionary<string,string>>(raw);
        var labels=new Dictionary<string,string>{{"recovery","복원 기록"},{"login","로그인"},{"keys","Wing 단축키"},{"bar","Smooth"},{"wm","창 관리"},{"monitor","자동 복구"},{"folders","폴더와 드라이브"},{"shell","내 PC와 휴지통"},{"shortcuts","바로가기와 Vicinae"},{"apps","앱 등록"},{"machine","관리자 통합"},{"selection","자동 선택"},{"defaults","기본 앱"},{"search","검색"},{"path","명령 경로"}};
        bool failed=false;
        foreach(var row in labels)if(rows.ContainsKey(row.Key)){
            string state=rows[row.Key];
            failed|=state!="ready"&&state!="pending";
            Line(row.Value+"    "+(state=="ready"?"완료":state!="pending"?"실패":row.Key=="search"?"파일 이름 색인 준비 중 (끝나면 자동으로 전환)":"추가 확인 필요"));
        }
        if(failed)Line(@"실패한 이유는 %LOCALAPPDATA%\Achmage\Wing\setup.log 파일에 시각과 함께 남아 있습니다.");
        Line("복구는 사용자 세션과 Wing 소유 연결을 다시 확인합니다. 관리자 통합이 빠졌다면 자동 복구를 누르고 승인 창에서 \"예\"를 선택하세요.");
    }
    static void Launch(string action,Form f){
        try{
            string local=Path.GetDirectoryName(Application.ExecutablePath);
            if(!Eq(local,Root)||!Eq(Hex(Path.Combine(Root,"inventory.json")),InventoryHash))throw new InvalidDataException();
            var m=Json.Deserialize<Dictionary<string,string>>(Tiny(Path.Combine(Root,"inventory.json")));
            foreach(var row in m)if(!Eq(Hex(Path.Combine(Root,row.Key)),row.Value))throw new InvalidDataException();
            using(var p=Process.Start(new ProcessStartInfo(Path.Combine(Root,"wing-session.exe"),action){UseShellExecute=false,WorkingDirectory=Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)})){
                if(p==null)throw new InvalidOperationException();
            }
            f.Close();
        }catch{MessageBox.Show(f,"설치 파일을 확인할 수 없습니다. 공식 설치 파일로 다시 설치해 주세요.");}
    }
    static string Inspect() {
        Log.Clear();Options.Clear();WmOwners.Clear();KeyOwners.Clear();BarOwners.Clear();
        Line("Achmage Wing @VERSION@    설치 상태 점검");
        Line("입력과 실행 결과는 별도 확인이 필요합니다. 이 도구는 단축키를 누르거나 설정을 변경하지 않습니다.");
        Stage("운영체제와 현재 계정",Host);
        Stage("최근 시작 및 설치 결과",LastReport);
        Stage("설치 파일",Inventory);
        Stage("24개 기능의 선택 상태",OptionsReport);
        Stage("단축키와 실행 상태",Keys);
        Stage("Wing 구성품의 최근 종료·응답 오류",Failures);
        Stage("파일 형식별 연결",Defaults);
        Stage("폴더·작업 관리자·시작 메뉴",Routes);
        Stage("구성품별 Windows 필수 함수",Platform);
        return Log.ToString();
    }
    [STAThread] static void Main(string[] args){
        if(args.Length==1 && args[0]=="--stdout"){
            using(var output=new StreamWriter(Console.OpenStandardOutput(),new UTF8Encoding(false)))output.Write(Inspect());
            return;
        }
        Application.EnableVisualStyles();
        using(var f=new Form()){
            f.Text="Wing 설치 상태 점검";f.StartPosition=FormStartPosition.CenterScreen;f.AutoScaleMode=AutoScaleMode.Dpi;
            f.Font=new Font("Malgun Gothic",10);f.ClientSize=new Size(760,630);f.MinimumSize=new Size(580,340);
            var body=new TextBox{Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical,Dock=DockStyle.Fill,BackColor=SystemColors.Window,Text="설치 파일과 현재 계정의 연결 상태를 읽고 있습니다."};
            var bar=new FlowLayoutPanel{Dock=DockStyle.Bottom,Height=52,Padding=new Padding(6),FlowDirection=FlowDirection.RightToLeft};
            var save=new Button{Text="결과 저장",Width=119,Height=34,Enabled=false};
            var again=new Button{Text="다시 확인",Width=119,Height=34,Enabled=false};
            var repair=new Button{Text="자동 복구",Width=115,Height=34,Enabled=false};
            var defaults=new Button{Text="기본 앱 연결",Width=133,Height=34,Enabled=false};
            repair.Click+=delegate{Launch("repair",f);};
            defaults.Click+=delegate{Launch("defaults",f);};
            bar.Controls.Add(save);bar.Controls.Add(again);bar.Controls.Add(repair);bar.Controls.Add(defaults);
            f.Controls.Add(body);f.Controls.Add(bar);
            EventHandler refresh=async delegate{
                save.Enabled=again.Enabled=repair.Enabled=defaults.Enabled=false;
                try{string result=await Task.Run(new Func<string>(Inspect));if(!f.IsDisposed){body.Text=result;body.Select(0,0);}}
                catch{if(!f.IsDisposed)body.Text="점검을 마치지 못했습니다.";}
                finally{if(!f.IsDisposed)save.Enabled=again.Enabled=repair.Enabled=defaults.Enabled=true;}
            };
            f.Shown+=refresh;again.Click+=refresh;
            save.Click+=delegate{
                using(var dialog=new SaveFileDialog{FileName="Wing-check.txt",Filter="텍스트 파일|*.txt",OverwritePrompt=true}){
                    if(dialog.ShowDialog(f)==DialogResult.OK)try{File.WriteAllText(dialog.FileName,body.Text,Encoding.UTF8);}
                    catch {MessageBox.Show(f,"선택한 위치에 저장할 수 없습니다. 다른 위치를 선택해 주세요.");}
                }
            };
            Application.Run(f);
        }
    }
}
