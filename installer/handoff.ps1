# New external file-browser windows only. Never act on a desktop or a pre-existing tab.
param([long]$Handle,[int]$Owner)
$ErrorActionPreference='Stop'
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
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent,IntPtr child,string cls,string title);
 public static int Owner(IntPtr h){int pid;GetWindowThreadProcessId(h,out pid);return pid;}
 public static bool Safe(IntPtr h,int pid){
   if(h==GetShellWindow() || !IsWindowVisible(h) || Owner(h)!=pid || FindWindow("OperationStatusWindow",null)!=IntPtr.Zero)return false;
   var tab=FindWindowEx(h,IntPtr.Zero,"ShellTabWindowClass",null);
   return tab==IntPtr.Zero || FindWindowEx(h,tab,"ShellTabWindowClass",null)==IntPtr.Zero;
 }
}
'@
$hw=[IntPtr]$Handle
if(![WingWindow]::Safe($hw,$Owner) -or [WingWindow]::GetForegroundWindow() -ne $hw){return}
$shell=New-Object -ComObject Shell.Application
function Read-WingWindow {
  $found=@($shell.Windows()|Where-Object {$_.HWND -eq $Handle})
  if($found.Count -ne 1 -or $found[0].Busy){return}
  $w=$found[0]
  $dir=$w.Document.Folder.Self.Path
  if($dir -notmatch '^[A-Za-z]:\\' -or ![IO.Directory]::Exists($dir)){return}
  $items=$w.Document.SelectedItems()
  if($items.Count -gt 1){return}
  $target=if($items.Count -eq 1){$items.Item(0).Path}else{$dir}
  if($target -ne $dir -and ![IO.File]::Exists($target)){return}
  [pscustomobject]@{dir=$dir;target=$target;win=$w}
}
try{
  Start-Sleep -Milliseconds 300
  $before=Read-WingWindow
  if(!$before){return}
  $null=& $aw search '::wing-arm-view'
  if($LASTEXITCODE -or [WingWindow]::GetForegroundWindow() -ne $hw -or !(Test-Path "$env:LOCALAPPDATA\Achmage\Wing\folder-owner.json")){return}
  $again=Read-WingWindow
  if($again.target -ine $before.target -or $again.dir -ine $before.dir){return}
  & $aw files $before.target
  if($LASTEXITCODE){return}
  for($i=0;$i -lt 12;$i++){
    Start-Sleep -Milliseconds 180
    if(![WingWindow]::Safe($hw,$Owner)){return}
    $front=[WingWindow]::Owner([WingWindow]::GetForegroundWindow())
    if(!$front -or (Get-Process -Id $front -ErrorAction SilentlyContinue).Path -ine $rf){continue}
    $ack=@(& $aw search '::wing-current-view')
    if($ack[1] -ine $before.dir -or ($before.target -ne $before.dir -and $ack[2] -ine $before.target)){continue}
    $last=Read-WingWindow
    if($last.dir -ieq $before.dir -and $last.target -ieq $before.target -and [WingWindow]::Safe($hw,$Owner)){$last.win.Quit()}
    return
  }
}finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}
