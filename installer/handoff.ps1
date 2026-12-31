# New external file-browser windows only. Never act on a desktop or a pre-existing tab.
param([long]$Handle,[int]$Owner,[switch]$Load)
$ErrorActionPreference='Stop'
# Explorer starts on Quick access (Windows 10) or Home (Windows 11). Neither has a path, so
# they go by the names RustyFiles takes. Anything else without a local path stays in Explorer.
function Get-WingPlace([string]$path){
  switch($path){
    '::{679F85CB-0220-4080-B29B-5540CC05AAB6}' {return 'shell:HomeFolder'}
    '::{F874310E-B6B7-47DC-BC84-B9E6B38F5903}' {return 'shell:HomeFolder'}
    '::{20D04FE0-3AEA-1069-A2D8-08002B30309D}' {return 'shell:MyComputerFolder'}
    '::{645FF040-5081-101B-9F08-00AA002F954E}' {return 'shell:RecycleBinFolder'}
  }
  if($path -match '^[A-Za-z]:\\' -and [IO.Directory]::Exists($path)){return $path}
}
# The answer has the state, the open folder and the only selected item, one per line.
function Test-WingArrived($want,$reply){
  if(!$reply -or $reply[0] -cne 'ready' -or ![string]$reply[1]){return $false}
  $reply[1] -ieq $want.dir -and ($want.target -ieq $want.dir -or $reply[2] -ieq $want.target)
}
function Test-WingWindowPair($expectedWindow){
  [WingWindow]::Safe($hw,$Owner) -and [WingWindow]::GetForegroundWindow() -eq $expectedWindow
}
function Complete-WingHandoff($before,$expectedWindow){
  $w=$before.win
  if($w.Busy -or !$w.Document){return}
  $items=$w.Document.SelectedItems()
  if($items.Count -gt 1){return}
  $target=if($items.Count -eq 1){$items.Item(0).Path}else{$before.dir}
  if($target -ine $before.target -or (Get-WingPlace $w.Document.Folder.Self.Path) -ine $before.dir){return}
  # Waiting for the reply can give the user time to open another tab or switch windows.
  if(!$w.Busy -and (Test-WingWindowPair $expectedWindow)){$w.Quit()}
}
if($Load){return}
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$aw=Join-Path $PSScriptRoot 'aw.exe'
$rf=Join-Path $PSScriptRoot 'files\rustyfiles.exe'
if((Get-Process -Id $Owner).Path -ine "$env:windir\explorer.exe"){return}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class WingWindow {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out int id);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int pid);
 [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent,IntPtr child,string cls,string title);
 public static int Owner(IntPtr h){int pid;GetWindowThreadProcessId(h,out pid);return pid;}
 public static bool Safe(IntPtr h,int pid){
   if(h==GetShellWindow() || !IsWindowVisible(h) || Owner(h)!=pid || FindWindow("OperationStatusWindow",null)!=IntPtr.Zero)return false;
   var tab=FindWindowEx(h,IntPtr.Zero,"ShellTabWindowClass",null);
   return tab==IntPtr.Zero || FindWindowEx(h,tab,"ShellTabWindowClass",null)==IntPtr.Zero;
 }
 // Windows keeps a program started from the background behind the current window. A key with
 // no meaning, tagged as Wing's own, gives this process the right to bring one forward.
 public static void Lead(){
   var tag=new UIntPtr(0x41574b59);
   keybd_event(0xE8,0,0,tag);keybd_event(0xE8,0,2,tag);
   AllowSetForegroundWindow(-1);
 }
}
'@
$hw=[IntPtr]$Handle
$shell=New-Object -ComObject Shell.Application
# Nothing while the window is still loading. A place without a name here has no dir.
function Read-WingWindow {
  if(![WingWindow]::Safe($hw,$Owner) -or [WingWindow]::GetForegroundWindow() -ne $hw){return}
  $found=@($shell.Windows()|Where-Object {$_.HWND -eq $Handle})
  if($found.Count -ne 1 -or $found[0].Busy -or !$found[0].Document){return}
  $w=$found[0]
  $dir=Get-WingPlace $w.Document.Folder.Self.Path
  $items=$w.Document.SelectedItems()
  $target=if($items.Count -eq 1){$items.Item(0).Path}else{$dir}
  if($items.Count -gt 1 -or ($target -ne $dir -and ($dir -like 'shell:*' -or ![IO.File]::Exists($target)))){$dir=$null}
  [pscustomobject]@{dir=$dir;target=$target;win=$w}
}
try{
  # A slow PC shows the window, or the file to select in it, after this script starts.
  $before=$null
  for($i=0;$i -lt 20;$i++){
    if([WingWindow]::Owner($hw) -ne $Owner){return}
    $now=Read-WingWindow
    if($now -and $before -and $now.dir -ieq $before.dir -and $now.target -ieq $before.target){break}
    $before=$now
    Start-Sleep -Milliseconds 250
  }
  if(!$now -or !$before -or !$before.dir){return}
  $null=& $aw search '::wing-arm-view'
  if($LASTEXITCODE -or !(Test-Path "$env:LOCALAPPDATA\Achmage\Wing\folder-owner.json")){return}
  $again=Read-WingWindow
  if(!$again -or $again.target -ine $before.target -or $again.dir -ine $before.dir){return}
  [WingWindow]::Lead()
  & $aw files $before.target
  if($LASTEXITCODE){return}
  for($i=0;$i -lt 40;$i++){
    Start-Sleep -Milliseconds 180
    if(![WingWindow]::Safe($hw,$Owner)){return}
    $frontWindow=[WingWindow]::GetForegroundWindow()
    $front=[WingWindow]::Owner($frontWindow)
    if(!$front -or (Get-Process -Id $front -ErrorAction SilentlyContinue).Path -ine $rf){continue}
    if(!(Test-WingArrived $before @(& $aw search '::wing-current-view'))){continue}
    Complete-WingHandoff $before $frontWindow
    return
  }
}finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}
