# Run only after the installation checkbox or the explicit review button.
# Coordinates and translated display labels alone never identify a target.
function Initialize-WingDefaultAutomation {
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
if('WingSettingsHost' -as [type]){return}
Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Threading;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class WingDefaultUia {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h,out int p);
 [StructLayout(LayoutKind.Sequential)] struct LastInput { public uint Size, Time; }
 [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInput input);
 public static uint LastInputTime() {
  var input=new LastInput { Size=(uint)Marshal.SizeOf(typeof(LastInput)) };
  if(!GetLastInputInfo(ref input))throw new InvalidOperationException("Cannot verify the last input");
  return input.Time;
 }
}
public static class WingSettingsHost {
 public delegate bool Enumerate(IntPtr h, IntPtr p);
 [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, Enumerate e, IntPtr p);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s,int n);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h,uint message,IntPtr w,IntPtr l);
 public static void Close(IntPtr h) {PostMessageW(h,0x10,IntPtr.Zero,IntPtr.Zero);}
 public static string ClassName(IntPtr h) {var c=new StringBuilder(256); GetClassName(h,c,256);return c.ToString();}
 public static IntPtr[] Children(IntPtr h){var a=new List<IntPtr>();EnumChildWindows(h, (k,p)=>{a.Add(k);return true;},IntPtr.Zero);return a.ToArray();}
}
[ComImport,Guid("6A283FE2-ECFA-4599-91C4-E80957137B26"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IOpenWithLauncher {[PreserveSig] int Launch(IntPtr owner,[MarshalAs(UnmanagedType.LPWStr)] string name,int flags);}
// The app chooser of Windows 10, the only place there that accepts a default app for one type.
public static class WingChooser {
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowExW(IntPtr parent,IntPtr after,string name,string title);
 [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h,uint message,IntPtr w,IntPtr l);
 static Thread worker;
 static int result;
 public static bool Busy {get {return worker!=null && worker.IsAlive;}}
 public static string Result {get {return "0x"+result.ToString("x8");}}
 // The name of a type without a file: Windows notes the choice and has nothing to open.
 // The call returns when the window closes, so it gets a thread of its own.
 public static void Open(string type) {
  result=-1;
  worker=new Thread(()=>{
   try {
    var chooser=Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("e44e9428-bdbc-4987-a099-40dc8fd255e7")));
    result=((IOpenWithLauncher)chooser).Launch(IntPtr.Zero,type,5);
    Marshal.FinalReleaseComObject(chooser);
   } catch(Exception e) {result=Marshal.GetHRForException(e);}
  });
  worker.SetApartmentState(ApartmentState.STA);worker.IsBackground=true;worker.Start();
 }
 public static IntPtr Window {get {return FindWindowExW(IntPtr.Zero,IntPtr.Zero,"Shell_Flyout",null);}}
 public static IntPtr View {get {return FindWindowExW(Window,IntPtr.Zero,"DirectUIHWND",null);}}
 public static void Close() {if(Window!=IntPtr.Zero)PostMessageW(Window,0x10,IntPtr.Zero,IntPtr.Zero);}
}
namespace Wing {
  [ComImport, Guid("71e806fb-8dee-46fc-bf8c-7748a8a1ae13"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IObjectWithProgID {
    [PreserveSig] int ReservedSetProgID([MarshalAs(UnmanagedType.LPWStr)] string value);
    [PreserveSig] int GetProgID([MarshalAs(UnmanagedType.LPWStr)] out string value);
  }
  [ComImport, Guid("F04061AC-1659-4a3f-A954-775AA57FC083"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IAssocHandler {
    [PreserveSig] int GetName([MarshalAs(UnmanagedType.LPWStr)] out string text);
    [PreserveSig] int GetUIName([MarshalAs(UnmanagedType.LPWStr)] out string text);
  }
  [ComImport, Guid("973810ae-9599-4b88-9e4d-6ee98c9552da"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IEnumAssocHandlers {
    [PreserveSig] int Next(uint count, [MarshalAs(UnmanagedType.Interface)] out IAssocHandler handler, out uint fetched);
  }
  public sealed class RegisteredApp {
    [DllImport("shell32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern int SHAssocEnumHandlers(string ext, uint filter, out IEnumAssocHandlers apps);
    public string Id, Name;
    public static RegisteredApp[] ForType(string ext) {
      IEnumAssocHandlers apps;
      if(SHAssocEnumHandlers(ext,0,out apps)!=0 || apps==null)return new RegisteredApp[0];
      var result=new List<RegisteredApp>();
      try{
        IAssocHandler app;
        uint found;
        while(apps.Next(1,out app,out found)==0 && found==1 && app!=null){
          try{
            string name,id;
            if(app.GetUIName(out name)!=0 || String.IsNullOrWhiteSpace(name))continue;
            var prog=app as IObjectWithProgID;
            if(prog==null || prog.GetProgID(out id)!=0)id=null;
            result.Add(new RegisteredApp{Id=id,Name=name});
          }finally{Marshal.ReleaseComObject(app);}
        }
      }finally{Marshal.ReleaseComObject(apps);}
      return result.ToArray();
    }
  }
}
"@
}
function Test-WingPickerCaption([string]$caption,[string]$ext){
  $ext -cmatch '^\.[a-z0-9]{1,20}$' -and $caption -in @(
    "$ext 파일의 기본 앱 선택","Select a default app for $ext files","Choose a default app for $ext files")
}
function Test-WingPickerName([string]$name,[string]$title){
  $name -in @($title,"$title, 신규","$title, New")
}
function Get-WingPickerTitle([string]$tool,[string]$ext){
  if($tool -notin 'ieum','media','note','photo' -or $ext -notin $FileTypes[$tool]){throw 'Unsupported file type'}
  $id=Get-WingTypeId $tool $ext
  if($tool -eq 'ieum' -and $id -match '^IeumOffice\.[a-z0-9]+$'){return 'IeumOffice'}
  if($id -ne "AchmageWing.$tool"){throw 'Unexpected app registration'}
  $key=Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$id\shell\open\command" -ErrorAction SilentlyContinue
  if(!$key -or $key.GetValue('') -ine (Get-WingOpenCommand $tool)){throw "Application command changed ($tool)"}
  Get-WingAppTitle $tool
}
function Get-WingControl($parent,$id) {
  $parent.FindFirst($ts::Descendants,[System.Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty,$id))
}
function Get-WingControls($parent,$type){
  $parent.FindAll($ts::Descendants,[System.Windows.Automation.PropertyCondition]::new($ae::ControlTypeProperty,[System.Windows.Automation.ControlType]::$type))
}
function Get-WingForegroundHost([string]$processName,[string]$windowClass) {
  $top=[WingDefaultUia]::GetForegroundWindow()
  [int]$ownerId=0
  $null=[WingDefaultUia]::GetWindowThreadProcessId($top,[ref]$ownerId)
  $process=Get-Process -Id $ownerId -ErrorAction SilentlyContinue
  if(!$process -or $process.Name -ne $processName -or [WingSettingsHost]::ClassName($top) -cne $windowClass){return}
  $winPath=Join-Path $env:windir ("System32\"+$processName+".exe")
  if($process.Path -ne $winPath){return}
  $top
}
function Get-WingPicker($top) {
  if(!$top){return}
  foreach($k in [WingSettingsHost]::Children($top)){
    if([WingSettingsHost]::ClassName($k) -notin 'Windows.UI.Input.InputSite.WindowClass','InputSiteWindowClass'){continue}
    [int]$childId=0;[int]$parentId=0
    $null=[WingDefaultUia]::GetWindowThreadProcessId($k,[ref]$childId)
    $null=[WingDefaultUia]::GetWindowThreadProcessId($top,[ref]$parentId)
    if($parentId -ne $childId){continue}
    $surface=$ae::FromHandle($k)
    if((Get-WingControl $surface 'OpenWith_GroupedAppList')){return $surface}
  }
}
function Set-WingPickerSelection([string]$ext,[string]$title,$opened,$setup=$null){
  $top=Get-WingForegroundHost 'OpenWith' 'Open With'
  if(!$opened -or $top -ne $opened){throw "Windows chooser changed ($ext)"}
  $surface=Get-WingPicker $top
  if(!$surface){throw "Windows chooser not in front ($ext)"}
  $caption=(Get-WingControl $surface 'HeaderTextBlock').Current.Name
  if(!(Test-WingPickerCaption $caption $ext)){throw "Wrong chooser ($ext): $caption"}
  $list=Get-WingControl $surface 'OpenWith_GroupedAppList'
  $items=@(Get-WingControls $list 'ListItem'|Where-Object {Test-WingPickerName $_.Current.Name $title})
  if($items.Count -ne 1){throw "Cannot uniquely identify $title for $ext"}
  $item=$items[0]
  if($item.Current.IsOffscreen){$item.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView();Start-Sleep -Milliseconds 120}
  $selected=$item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
  if($setup){Assert-WingSetupChoice $setup $ext}
  if($top -ne (Get-WingForegroundHost 'OpenWith' 'Open With')){throw "Windows chooser lost focus ($ext)"}
  $selected.Select()
  Start-Sleep -Milliseconds 140
  $button=Get-WingControl $surface 'OpenWith_SingleButton'
  if($setup){Assert-WingSetupChoice $setup $ext}
  if(!$selected.Current.IsSelected -or !(Test-WingPickerName $item.Current.Name $title) -or !$button.Current.IsEnabled -or $button.Current.Name -notin '기본값 설정','Set default' -or
    (Get-WingControl $surface 'HeaderTextBlock').Current.Name -ne $caption -or $top -ne [WingDefaultUia]::GetForegroundWindow()){throw "Choice changed, cancelled ($ext)"}
  $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Get-WingSettingsPage {
  $top=Get-WingForegroundHost 'ApplicationFrameHost' 'ApplicationFrameWindow'
  if(!$top){return}
  foreach($k in [WingSettingsHost]::Children($top)){
    if([WingSettingsHost]::ClassName($k) -ne 'Windows.UI.Core.CoreWindow' -or ![WingSettingsHost]::IsWindowVisible($k)){continue}
    [int]$ownerId=0;$null=[WingDefaultUia]::GetWindowThreadProcessId($k,[ref]$ownerId)
    if((Get-Process -Id $ownerId -ErrorAction SilentlyContinue).Path -ne "$env:windir\ImmersiveControlPanel\SystemSettings.exe"){continue}
    return $ae::FromHandle($k)
  }
}
function Test-WingTypeButton($group,$button,[string]$ext){
  if(!$group -or !$button -or !$button.Current.IsEnabled -or $button.Current.AutomationId -cne 'EntityItemButton'){return $false}
  $row=$group.Current.Name
  if($ext -cnotmatch '^\.[a-z0-9]{1,20}$' -or ($row -split ',')[0].Trim() -ne $ext){return $false}
  # A file type with an existing handler may repeat the entire row as the button name.
  $name=$button.Current.Name
  $name -in '기본 앱 선택','기본값 선택','Choose a default','Choose a default app' -or $name -ceq $row
}
function Invoke-WingChooserButton($group,$ext,$setup=$null){
  $button=Get-WingControl $group 'EntityItemButton'
  if(!(Test-WingTypeButton $group $button $ext)){throw 'Default app button not found'}
  if($button.Current.IsOffscreen -or $button.Current.BoundingRectangle.IsEmpty){
    $button.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
    Start-Sleep -Milliseconds 190
  }
  if($setup){Assert-WingSetupChoice $setup $ext}
  if(!(Get-WingSettingsPage) -or !(Test-WingTypeButton $group $button $ext)){throw 'Windows Settings or file type changed'}
  # OpenWith can take several seconds to start on its first invocation. Stop waiting
  # if another app takes focus or a chooser that we have seen is dismissed.
  $settings=[WingDefaultUia]::GetForegroundWindow()
  $seen=$null
  $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  for($i=0;$i -lt 150;$i++){
    Start-Sleep -Milliseconds 100
    if($setup){Assert-WingSetupChoice $setup $ext}
    $top=Get-WingForegroundHost 'OpenWith' 'Open With'
    if(!$top){
      if($seen -or [WingDefaultUia]::GetForegroundWindow() -ne $settings){throw 'Windows chooser lost focus'}
      continue
    }
    if($seen -and $seen -ne $top){throw 'Windows chooser changed'}
    $seen=$top
    $pick=Get-WingPicker $top
    if($pick -and (Get-WingControl $pick 'OpenWith_SingleButton')){Start-Sleep -Milliseconds 160;return $top}
  }
  throw 'Windows did not display a default app chooser'
}
function Confirm-WingSelection($entry,$opened=$null,$setup=$null){
 for($i=0;$i -lt 34;$i++){
   Start-Sleep -Milliseconds 110
   if($setup){
     Assert-WingSetupChoice $setup $entry.Extension
     if(!(Get-WingSettingsPage)){
       if($opened -and $opened -eq (Get-WingForegroundHost 'OpenWith' 'Open With')){continue}
       $setup.Issue='focus'
       throw 'Windows Settings lost focus'
     }
     if(Test-WingDefault $entry){return}
   }elseif((Test-WingDefault $entry) -and (Get-WingSettingsPage)){return}
 }
 if($setup -and (Get-WingExtensionEntry (Get-WingSettingsPage))){$setup.Issue='handler'}
 throw "No verified Windows association for $($entry.Extension)"
}
function Get-WingDefaultTypeGroup($page){
 $group=Get-WingControl $page 'SystemSettings_DefaultApps_SetAnyDefaultDefaultAssociation_ButtonEntityItem'
 if(!$group){$group=Get-WingControl $page 'SystemSettings_DefaultApps_SetAnyDefaultChooseDefault_ButtonEntityItem'}
 $group
}
function Get-WingExtensionEntry($page){
 # Some Windows 11 builds expose the file-type row but no separate heading.
 if(!$page){return}
 if(!(Get-WingControl $page 'SettingsGroupDefaultAppsSetAny_GroupTitleTextBlock') -and !(Get-WingDefaultTypeGroup $page)){return}
 $box=@(Get-WingControls $page 'Edit'|Where-Object {$_.Current.Name -in '파일 형식 또는 링크 형식 입력','Enter a file type or link type'})
 if($box.Count -eq 1){return $box[0]}
}
function Enter-WingExtension($ext,$setup=$null){
 $box=Get-WingExtensionEntry (Get-WingSettingsPage)
 if(!$box){throw 'Open the Default apps settings page'}
 if($setup){Assert-WingSetupChoice $setup $ext}
 $box.SetFocus()
 $value=$box.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
 $value.SetValue('')
 $value.SetValue($ext)
 Start-Sleep -Milliseconds 380
}
function Open-WingSearchedType($ext,$setup=$null){
 Enter-WingExtension $ext $setup
 for($t=0;$t -lt 16;$t++){
   $page=Get-WingSettingsPage
   if(!$page){
     if($setup){$setup.Issue='focus'}
     throw 'Settings lost focus during file type search'
   }
   if($setup){Assert-WingSetupChoice $setup $ext}
   $group=Get-WingDefaultTypeGroup $page
   if($group -and ($group.Current.Name -split ',')[0].Trim() -eq $ext){
     Invoke-WingChooserButton $group $ext $setup
     return
   }
   Start-Sleep -Milliseconds 125
 }
 if($setup){$setup.Issue='search'}
 throw "No exact match found for $ext"
}
function Get-WingInputTime {[WingDefaultUia]::LastInputTime()}
function Test-WingSetupWindow($setup){
  $setup.Window -gt 0 -and [WingDefaultUia]::GetForegroundWindow().ToInt64() -eq $setup.Window
}
# Windows can publish the new ProgID before its effective executable changes.
# Once observed, a return to the earlier ID is a separate choice.
function Test-WingSetupChoice($setup,$ext){
  $now=Get-Choice $ext
  if($setup.Submitted[$ext] -and $now -eq $setup.Submitted[$ext]){$setup.Choices[$ext]=$now}
  $now -eq $setup.Choices[$ext]
}
# A click can dismiss a picker and put Settings back in front between polls.
function Assert-WingSetupChoice($setup,$ext=$null){
  if((Get-WingInputTime) -ne $setup.Input){
    $setup.Issue='input'
    throw 'Input during default app selection'
  }
  if($ext -and !(Test-WingSetupChoice $setup $ext)){
    $setup.Issue='changed'
    throw "Default app changed ($ext)"
  }
}
function Open-WingDefaultPage($setup=$null){
  $seen=$false
  if($setup){
    Assert-WingSetupChoice $setup
    $page=Get-WingSettingsPage
    if(Get-WingExtensionEntry $page){return}
    $seen=[bool]$page
    if(!$seen -and !(Test-WingSetupWindow $setup)){throw 'Wing setup is not in front'}
  }
  Start-Process -FilePath 'ms-settings:defaultapps'
  for($i=0;$i -lt 65;$i++){
    Start-Sleep -Milliseconds 130
    if($setup){Assert-WingSetupChoice $setup}
    try{
      $page=Get-WingSettingsPage
      if(Get-WingExtensionEntry $page){return}
      if($setup){
        if($page){$seen=$true}
        elseif($seen -or !(Test-WingSetupWindow $setup)){throw 'Settings lost focus while opening'}
      }
    }catch [System.Windows.Automation.ElementNotAvailableException]{}
  }
  if($setup){
    Assert-WingSetupChoice $setup
    if((Get-WingSettingsPage) -or (!$seen -and (Test-WingSetupWindow $setup))){$setup.Issue='page'}
  }
  throw 'Windows Default apps did not open in the foreground'
}

# After a type that failed: closes the chooser of that type and waits for the list of types. If
# anything else is in front, the user has gone on, and nothing here may click any more.
function Reset-WingDefaultPage([string]$ext,$opened){
  $closing=$false
  for($i=0;$i -lt 20;$i++){
    try{
      $top=Get-WingForegroundHost 'OpenWith' 'Open With'
      if($top){
        if(!$opened -or $opened -ne $top){return $false}
        if(!$closing){
          $surface=Get-WingPicker $top
          if(!$surface -or !(Test-WingPickerCaption (Get-WingControl $surface 'HeaderTextBlock').Current.Name $ext)){return $false}
          if($top -ne (Get-WingForegroundHost 'OpenWith' 'Open With')){return $false}
          [WingSettingsHost]::Close($top)
          $closing=$true
        }
      }elseif(Get-WingExtensionEntry (Get-WingSettingsPage)){return $true}
    }catch [System.Windows.Automation.ElementNotAvailableException]{}
    Start-Sleep -Milliseconds 100
  }
  $false
}

# Any other window of this class belongs to someone else.
function Get-WingChooserView {
  $top=[WingChooser]::Window
  if($top -eq [IntPtr]::Zero){return}
  [int]$ownerId=0
  $null=[WingDefaultUia]::GetWindowThreadProcessId($top,[ref]$ownerId)
  if((Get-Process -Id $ownerId -ErrorAction SilentlyContinue).Path -ine "$env:windir\System32\OpenWith.exe"){return}
  $view=[WingChooser]::View
  if($view -ne [IntPtr]::Zero){$ae::FromHandle($view)}
}
function Test-WingChooserCaption([string]$caption,[string]$ext){
  $caption -match ('(?<![a-z0-9.])'+[regex]::Escape($ext)+'(?![a-z0-9])')
}
# The type is read back from the window before the choice, and the result from Windows after it.
# Two installed copies of one app have the same name there, so each try takes the next one.
function Select-WingChooserApp([string]$ext,[string]$title,[int]$try){
  if([WingChooser]::Window -ne [IntPtr]::Zero){throw 'Another app chooser is open'}
  [WingChooser]::Open($ext)
  try{
    $button=$null
    for($i=0;$i -lt 400 -and !$button;$i++){
      if(![WingChooser]::Busy){throw "No app chooser ($([WingChooser]::Result))"}
      Start-Sleep -Milliseconds 20
      # The window fills in steps. Look from its root each time.
      try{$view=Get-WingChooserView;if($view){$button=Get-WingControl $view 'ConfirmButton'}}
      catch [System.Windows.Automation.ElementNotAvailableException]{}
    }
    if(!$button){throw 'The app chooser stayed empty'}
    $always=Get-WingControl $view 'checkbox'
    if(!$always -or !(Test-WingChooserCaption $always.Current.Name $ext)){throw 'The app chooser is for another type'}
    # Every app that is registered for the type is in the first list.
    $apps=@($view.FindAll($ts::Descendants,[System.Windows.Automation.PropertyCondition]::new($ae::NameProperty,$title))|
      Where-Object {$_.Current.ClassName -eq 'AppListTileElement'})
    if(!$apps.Count){throw "$title is not in the list"}
    $apps[$try % $apps.Count].GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
    $toggle=$always.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
    if($toggle.Current.ToggleState -ne 'On'){$toggle.Toggle()}
    $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    for($i=0;$i -lt 200 -and [WingChooser]::Busy;$i++){Start-Sleep -Milliseconds 20}
    if([WingChooser]::Busy){throw 'The app chooser did not close'}
  }finally{
    if([WingChooser]::Busy){
      [WingChooser]::Close()
      for($i=0;$i -lt 100 -and [WingChooser]::Busy;$i++){Start-Sleep -Milliseconds 20}
    }
  }
}
# An entry has the program that should open the type, or the earlier program id to return to.
function Test-WingDefault($entry){
  if($entry.Expected){return (Get-WingEffectiveApp $entry.Extension) -ieq $entry.Expected}
  $now=Get-WingEffectiveId $entry.Extension
  if($now -and $now -ieq $entry.Id){return $true}
  if(!$now -or !$entry.Id){return $false}
  # Two installs can share a display name. Accept an alias only for the same program.
  $name=Get-WingAppName $now
  if(!$name -or $name -ine (Get-WingAppName $entry.Id)){return $false}
  $exe=Get-WingAssociation $now 2
  $exe -and $exe -ieq (Get-WingAssociation $entry.Id 2)
}
# The shell may list a packaged app for this extension without a separate ProgID key.
# Only an exact, unique id and an unambiguous picker name can stand in for that key.
function Get-WingRegisteredTitle([string]$ext,[string]$id){
  if($ext -cnotmatch '^\.[a-z0-9]{1,20}$' -or $id -notmatch '^AppX[a-z0-9]{32}$'){return}
  $handlers=@(Get-WingRegisteredApps $ext)
  $prior=@($handlers|Where-Object {$_.Id -ieq $id})
  if($prior.Count -ne 1 -or [string]::IsNullOrWhiteSpace($prior[0].Name)){return}
  $name=$prior[0].Name
  if(@($handlers|Where-Object {$_.Name -ieq $name}).Count -eq 1){return $name}
}
function Get-WingRegisteredApps([string]$ext){[Wing.RegisteredApp]::ForType($ext)}
function Get-WingEntryTitle($entry){
  $ext=$entry.Extension
  if($entry.Expected){
    if(!(Test-Path -LiteralPath $entry.Expected -PathType Leaf)){throw "Application missing ($ext)"}
    return Get-WingPickerTitle $entry.Tool $ext
  }
  $title=Get-WingAppName $entry.Id
  if(!$title -and (Get-WingDefaultMethod) -eq 'settings'){$title=Get-WingRegisteredTitle $ext $entry.Id}
  if(!$title){throw "Earlier app is gone ($ext)"}
  $title
}
function Write-WingSetupDefaultResult($entries,$pass){
  $left=@($entries|Where-Object {!(Test-WingDefault $_)})
  $connected=$entries.Count-$left.Count
  $types=if($left.Count){$left.Extension -join ', '}else{'-'}
  Write-WingStep "Default apps pass $pass. Connected $connected/$($entries.Count). Remaining $($left.Count) ($types).|기본 앱 $($pass)차 결과. $connected/$($entries.Count)개 연결, $($left.Count)개 남음 ($types)."
}
# Both passes share one mutex. Only the timeouts explicitly marked by the page,
# search or handler checks can be retried. Picker failures never reset the UI.
function Set-WingSetupDefaults($entries,$setup){
  $setup.Input=Get-WingInputTime
  $pending=$entries
  foreach($pass in 1,2){
    $pending=@($pending|Where-Object {!(Test-WingDefault $_)})
    if(!$pending.Count){return}
    foreach($entry in $pending){Assert-WingSetupChoice $setup $entry.Extension}
    if($pass -eq 2){
      Write-WingSetupDefaultResult $entries 1
      $setup.Pass=2
      $message=Local-Label 'Retrying the remaining types once.|남은 형식을 한 번 더 연결합니다.'
      Write-WingStep ((Get-WingDefaultIssue $setup.Issue)+' '+$message+' '+($pending.Extension -join ', '))
    }
    $setup.Issue='focus'
    try{Open-WingDefaultPage $setup}
    catch{if($setup.Issue -eq 'page' -and $pass -eq 1){continue};throw}
    $missed=@()
    foreach($entry in $pending){
      $ext=$entry.Extension
      if(Test-WingDefault $entry){continue}
      $setup.Issue='focus'
      Assert-WingSetupChoice $setup $ext
      if(!(Get-WingExtensionEntry (Get-WingSettingsPage))){throw 'Settings lost focus'}
      $setup.Issue='chooser'
      $title=Get-WingEntryTitle $entry
      $target=Get-WingTypeId $entry.Tool $ext
      try{
        $opened=Open-WingSearchedType $ext $setup
        Set-WingPickerSelection $ext $title $opened $setup
        $setup.Submitted[$ext]=$target
        Confirm-WingSelection $entry $opened $setup
      }catch{
        if($setup.Issue -notin 'search','handler'){throw}
        if(!(Get-WingExtensionEntry (Get-WingSettingsPage))){$setup.Issue='focus';throw}
        if(!(Test-WingDefault $entry)){
          Assert-WingSetupChoice $setup $ext
          $missed+=$entry
          $reason=$setup.Issue
          continue
        }
      }
      Write-WingStep "  $ext  ->  $title"
    }
    if(!$missed.Count){return}
    $setup.Issue=$reason
    $pending=$missed
  }
  throw 'Some file types are still pending'
}
function Set-WingDefaults($entries,$setup=$null){
  $method=Get-WingDefaultMethod
  $todo=@($entries|Where-Object {!(Test-WingDefault $_)})
  if(!$method -or !$todo.Count){return}
  $gate=[Threading.Mutex]::new($false,('Local\AchmageWing.DefaultApps.'+(Get-Scope)))
  try{$owned=$gate.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true}
  if(!$owned){$gate.Dispose();throw 'Another file association check is running'}
  $done=@();$missed=@()
  try{
    Initialize-WingDefaultAutomation
    $ae=[System.Windows.Automation.AutomationElement]
    $ts=[System.Windows.Automation.TreeScope]
    if($method -eq 'settings' -and $setup){Set-WingSetupDefaults $todo $setup;return}
    if($method -eq 'settings'){Open-WingDefaultPage}
    foreach($entry in $todo){
      $ext=$entry.Extension
      if(Test-WingDefault $entry){continue}
      if($method -eq 'settings'){
        # Settings acts on the window in front, and every step checks its target first. A type that
        # fails says nothing about the next one. Without Settings in front, this stops.
        $opened=$null
        try{
          $title=Get-WingEntryTitle $entry
          $opened=Open-WingSearchedType $ext
          Set-WingPickerSelection $ext $title $opened
          Confirm-WingSelection $entry
        }catch{
          $missed+="$ext ($($_.Exception.Message))"
          if(Reset-WingDefaultPage $ext $opened){continue}
          break
        }
      }else{
        # Every type has a window of its own here. One that fails says nothing about the next, and
        # a click elsewhere only closes it, so another try is worth it.
        $why=$null
        foreach($try in 0..2){
          $why=$null
          try{
            $title=Get-WingEntryTitle $entry
            Select-WingChooserApp $ext $title $try
            for($i=0;$i -lt 40 -and !(Test-WingDefault $entry);$i++){Start-Sleep -Milliseconds 50}
            if(!(Test-WingDefault $entry)){throw 'Windows kept another app'}
            break
          }catch{$why=$_.Exception.Message}
        }
        if($why){$missed+="$ext ($why)";continue}
      }
      $done+=$ext
      Write-WingStep "  $ext  ->  $title"
    }
    if($missed.Count){throw ($missed -join ', ')}
  }finally{
    try{
      if($setup){
        Write-WingSetupDefaultResult $todo $setup.Pass
        $done=@($todo|Where-Object {
          $setup.Submitted[$_.Extension] -and (Test-WingDefault $_) -and (Test-WingSetupChoice $setup $_.Extension)
        }|ForEach-Object {$_.Extension})
      }
      if($done.Count){Save-WingChoices $done}
    }finally{$gate.ReleaseMutex();$gate.Dispose()}
  }
}
# The plan comes from the installed catalog and the user's enabled options only.
function Get-WingDefaultPlan($options){
  foreach($row in (Get-WingPreferredTypes $options)){
    foreach($ext in $row.Extensions){
      if(!(Test-WingOtherAchmageApp $ext)){
        [pscustomobject]@{Tool=$row.Tool;Extension=$ext;Expected=$row.Executable}
      }
    }
  }
}
function Invoke-WingDefaultAutomation($options,$include=$null,$submitted=$null){
  if($null -eq $include){Set-WingDefaults @(Get-WingDefaultPlan $options)}
  else{Set-WingDefaults @(Get-WingPendingSetupDefaults $options $null $submitted|Where-Object {$_.Extension -in $include})}
}
# Earlier versions kept no answer. On Windows 10 they could not set the types, so nothing shows what
# the user wanted. On Windows 11 a type that opens in Wing shows that the answer was yes. IeumOffice
# shows nothing: it opens its own types without Wing, too.
function Test-WingAutoDefaults($options){
  if($options.associations -ne '1'){return $false}
  if($options.defaults){return $options.defaults -eq 'auto'}
  (Get-WingDefaultMethod) -eq 'chooser' -or @(Get-WingDefaultState $options|Where-Object {$_.Tool -ne 'ieum' -and $_.Pending.Count -lt $_.Count}).Count -gt 0
}
# For setup and upgrades: only types whose app is still the one from before Wing. A later choice of
# the user stays, and a type that cannot be set never fails the installation.
function Get-WingPendingSetupDefaults($options,$choices=$null,$submitted=$null){
  $before=Read-WingReceipt $TypeReceipt
  $made=Read-WingReceipt $ChoiceReceipt
  Get-WingDefaultPlan $options|Where-Object {
    $now=Get-Choice $_.Extension
    # Returning to the original app after Wing set a type is also a user's choice.
    $last=$made[$_.Extension]
    $untouched=if($last){$now -eq $last}else{!$now -or $now -eq $before[$_.Extension] -or $now -like 'AchmageWing.*'}
    if($_.Extension -in $submitted){$untouched=$now -eq (Get-WingTypeId $_.Tool $_.Extension)}
    if($null -ne $choices){$choices[$_.Extension]=$now}
    $untouched -and !(Test-WingDefault $_)
  }
}
function Connect-WingDefaults($options){
  $choices=@{}
  $todo=@(Get-WingPendingSetupDefaults $options $choices)
  if(!$todo.Count){return}
  # The choice happens in windows of Windows itself, and a silent setup shows none.
  if($Silent){Write-WingStep "Run aw defaults to connect $($todo.Count) file types.|aw defaults를 실행하면 파일 형식 $($todo.Count)개를 연결합니다.";return}
  Write-WingStep "Setting $($todo.Count) default apps. App chooser windows open for a moment each. Please leave the mouse and keyboard alone until this ends.|기본 앱 $($todo.Count)개를 연결합니다. 앱 선택 창이 잠깐씩 열립니다. 끝날 때까지 마우스와 키보드를 쓰지 마세요."
  $setup=if($SetupWindow -gt 0 -and (Get-WingDefaultMethod) -eq 'settings'){
    @{Window=$SetupWindow;Choices=$choices;Submitted=@{};Issue='stopped';Pass=1}
  }
  try{Set-WingDefaults $todo $setup}
  catch{
    if($setup){
      $left=@($todo|Where-Object {!(Test-WingDefault $_) -and (Test-WingSetupChoice $setup $_.Extension)})
      Write-WingStep ((Get-WingDefaultIssue $setup.Issue)+' '+($left.Extension -join ', '))
      if(!$left.Count){return}
      # Pass only the issue code and eligible extensions to this one review.
      $env:WING_DEFAULTS_REVIEW=$setup.Issue+'|'+($left.Extension -join ',')
      $submitted=@($left|Where-Object {
        $setup.Submitted[$_.Extension] -and $choices[$_.Extension] -eq $setup.Submitted[$_.Extension]
      })
      if($submitted.Count){$env:WING_DEFAULTS_REVIEW+='|'+($submitted.Extension -join ',')}
      try{Start-Process -FilePath $Aw -ArgumentList 'defaults' -WindowStyle Hidden}
      finally{$env:WING_DEFAULTS_REVIEW=$null}
      return
    }
    Write-WingStep ((Local-Label 'These types are left. Run aw defaults to connect them|남은 형식이 있습니다. aw defaults로 이어서 연결하세요')+': '+$_.Exception.Message)
    Start-Process -FilePath $Aw -ArgumentList 'defaults' -WindowStyle Hidden
  }
}
