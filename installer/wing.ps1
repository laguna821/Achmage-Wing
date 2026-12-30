# Uses the Windows configuration fallback. Nothing in status/doctor changes the desktop.
[CmdletBinding()]
param([ValidateSet('settings','defaults','start','off','rescue','status','doctor','unregister','features','configure','apply','stage','upgrade','finish','finish-pca','retire','verify-package','recover','dashboard')][string]$Action='status',[switch]$Objects,[string]$Selection)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath=Join-Path $PSHOME 'Modules'}
function Get-WingSha256([string]$Path){
  $sha=[Security.Cryptography.SHA256]::Create()
  $stream=$null
  try{
    $stream=[IO.File]::OpenRead($Path)
    return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')
  }finally{if($stream){$stream.Dispose()};$sha.Dispose()}
}
$Root=$PSScriptRoot
if($Action -eq 'stage'){
  $oldDir=Join-Path $env:LOCALAPPDATA 'Programs\Achmage Wing'
  if($Root -ine ($oldDir+'.wing-next') -or ![IO.File]::Exists("$oldDir\inventory.json")){throw 'Invalid upgrade stage'}
  if((Get-Item -LiteralPath $oldDir).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Redirected upgrade path'}
  $Root=$oldDir
}
if($Action -in 'stage','configure','upgrade','verify-package'){
  $inventory=[IO.File]::ReadAllText("$PSScriptRoot\inventory.json")|ConvertFrom-Json
  foreach($prop in $inventory.psobject.Properties){
    $name=$prop.Name
    if($name -match '(^[\\/]|:|(^|[\\/])\.\.([\\/]|$))' -or (Get-WingSha256 (Join-Path $PSScriptRoot $name)) -ine $prop.Value){throw 'Candidate integrity check failed'}
  }
}
if($Action -eq 'verify-package'){return}
$HomeDir=Join-Path $env:LOCALAPPDATA 'Achmage\Wing'
$SettingsFile=Join-Path $HomeDir 'wing.ini'
$OriginalFile=Join-Path $HomeDir 'original.json'
$RunKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$Aw=Join-Path $Root 'aw.exe'
$Bar=Join-Path $Root 'bar\smooth.exe'
$Lwm=Join-Path $Root 'wm\lwm.exe'
$Desktop=Join-Path $Root 'wm\leopardwm.exe'
$Features=[IO.File]::ReadAllText((Join-Path $Root 'features.json'))|ConvertFrom-Json
$Labels=[ordered]@{}
$Needs=@{}
foreach($feature in $Features){
  $Labels.Add($feature.key,$feature.label)
  if($feature.needs){$Needs[$feature.key]=$feature.needs}
}
$KO=[Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'ko'
function Local-Label([string]$Text){$v=$Text.Split('|'); if($KO -and $v.Length -gt 1){$v[1]}else{$v[0]}}
function Read-Options {
  $c=@{}
  if(Test-Path -LiteralPath $SettingsFile){
    foreach($line in [IO.File]::ReadAllLines($SettingsFile)){if($line -match '^([a-z_]+)=(.+)$'){$c[$Matches[1]]=$Matches[2]}}
  }
  return $c
}
function Write-WingText([string]$Target,[string]$Text){
  [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
  $temp=$Target+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
  [IO.File]::WriteAllText($temp,$Text,[Text.UTF8Encoding]::new($false))
  if([IO.File]::Exists($Target)){[IO.File]::Replace($temp,$Target,[NullString]::Value)}else{[IO.File]::Move($temp,$Target)}
}
function Get-Layout {
  Add-Type -AssemblyName System.Windows.Forms
  $screens=@([Windows.Forms.Screen]::AllScreens)
  if($screens.Count -eq 1){return 'single'}
  if($screens.Count -eq 2){
    $a=$screens[0].Bounds;$b=$screens[1].Bounds
    if(($a.Bottom -le $b.Top -or $b.Bottom -le $a.Top) -and [Math]::Min($a.Right,$b.Right) -gt [Math]::Max($a.Left,$b.Left)){return 'stacked'}
  }
  return 'side'
}
function Get-Scope { 'wing-'+[Security.Principal.WindowsIdentity]::GetCurrent().User.Value.ToLowerInvariant() }
function Own-Process([string]$Path) {
  $name=[IO.Path]::GetFileNameWithoutExtension($Path)
  @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object {try{$_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId -and $_.Path -eq $Path -and !$_.HasExited}catch{$false}}).Count -gt 0
}
function Get-RunValue([string]$Name){(Get-ItemProperty -LiteralPath $RunKey -Name $Name -ErrorAction SilentlyContinue).$Name}
function Set-RunValue([string]$Name,[string]$Value){
  if($Value){[void](New-ItemProperty -LiteralPath $RunKey -Name $Name -PropertyType String -Value $Value -Force)}
  elseif(Get-RunValue $Name){Remove-ItemProperty -LiteralPath $RunKey -Name $Name}
}
function Use-Environment($c){
  $env:WING_DATA=$HomeDir
  $env:WING_LAYOUT=$c.layout
  $env:WING_START=$c.menu
  $env:WING_SWITCH=$c.switcher
  $env:WING_WM=$c.wm
  $env:WING_PROFILE=Join-Path $HomeDir ('profile-'+$c.layout+'.toml')
  $env:SMOOTH_HOME=Join-Path $HomeDir 'smooth'
  $env:LEOPARDWM_PIPE_SCOPE=Get-Scope
}
function Profile-Text($c){
  if($c.layout -notin 'single','side','stacked'){throw 'Invalid layout'}
  $profile=[IO.File]::ReadAllLines((Join-Path $Root ('profiles\'+$c.layout+'.toml')))
  $lines=foreach($line in $profile){
    if($c.horizontal -ne '1' -and $line -match '^".*(Left|Right)"'){continue}
    if($c.vertical -ne '1' -and $line -match '^".*(Up|Down)"'){continue}
    if($c.overview -ne '1' -and $line -match '^"Ctrl\+Alt\+(P|Space)"'){continue}
    if($c.wheel -ne '1' -and $line -match '^scroll_(up|down) ='){$line.Split('=')[0]+'= ""';continue}
    if($c.wheel -ne '1' -and $line -eq 'enabled = true'){'enabled = false';continue}
    $line
  }
  $lines -join [Environment]::NewLine
}
function Read-Original {
  if(Test-Path -LiteralPath $OriginalFile){return ([IO.File]::ReadAllText($OriginalFile)|ConvertFrom-Json)}
}
function Save-Original {
  if(Test-Path -LiteralPath $OriginalFile){return}
  $old=@(Get-Process -Name smooth -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId -and $_.Path -and $_.Path -ne $Bar} | Select-Object -ExpandProperty Path -Unique)
  if($old.Count -gt 1){throw 'Multiple Smooth installations are running. Close duplicates first.'}
  if( Get-RunValue 'AchmageWing' ){throw 'An existing Wing registration has no matching recovery file.'}
  $before=@{Smooth=(Get-RunValue 'Smooth');Running=($old|Select-Object -First 1);Created=(Get-Date).ToUniversalTime().ToString('o')}
  Write-WingText $OriginalFile ($before|ConvertTo-Json -Compress)
  if(!(Test-Path $env:SMOOTH_HOME)){
    [void][IO.Directory]::CreateDirectory($env:SMOOTH_HOME)
    foreach($item in 'config.toml','screen.json','taskbar.txt'){
      $file=Join-Path $env:LOCALAPPDATA ('Smooth\'+$item)
      if(Test-Path -LiteralPath $file){Copy-Item -LiteralPath $file -Destination $env:SMOOTH_HOME}
    }
  }
}
function Stop-Bar([string]$File){
  if(!$File -or !(Test-Path -LiteralPath $File) -or !(Own-Process $File)){return}
  if([IO.Path]::GetFileName($File) -ine 'smooth.exe'){throw 'Unexpected Smooth name'}
  $homeBefore=$env:SMOOTH_HOME
  try{
    if($File -ne $Bar){$env:SMOOTH_HOME=$null}
    Start-Process -FilePath $File -ArgumentList '--quit' -Wait
  }finally{$env:SMOOTH_HOME=$homeBefore}
  for($i=0;$i -lt 60 -and (Own-Process $File);$i++){Start-Sleep -Milliseconds 100}
  if(Own-Process $File){throw 'Smooth is still running. No forced stop attempted.'}
}
function Restore-Previous($old){
  if(!$old){return}
  if($old.Smooth -and !(Get-RunValue 'Smooth')){Set-RunValue 'Smooth' $old.Smooth}
  if($old.Running -and [IO.Path]::GetFileName($old.Running) -ieq 'smooth.exe' -and (Test-Path -LiteralPath $old.Running) -and !(Own-Process $old.Running)){
    $save=$env:SMOOTH_HOME
    try{$env:SMOOTH_HOME=$null;Start-Process -FilePath $old.Running}finally{$env:SMOOTH_HOME=$save}
  }
}
function Stop-Session([bool]$Rescue,[bool]$Restore){
  $old=Read-Original
  if($Restore -or $Rescue){
    Restore-WingMaintenance
    Sync-WingShellRoutes $false
    Undo-WingFolders
    Sync-WingVicinae @{}
  }
  if((Get-RunValue 'AchmageWing') -in @(('"'+$Aw+'" start'),('"'+$Bar+'" --wing start'))){Set-RunValue 'AchmageWing' ''}
  if((Test-Path -LiteralPath $SettingsFile) -and (Test-Path -LiteralPath $Aw)){
    & $Aw __stopkeys
    if($LASTEXITCODE -ne 0){throw 'Unable to release Wing shortcuts'}
  }
  if(Own-Process $Desktop){
    if($Rescue){& $Lwm panic-revert}
    & $Lwm stop
  }
  if($Rescue -and (Test-Path -LiteralPath $Lwm) -and $old){& $Lwm emergency-uncloak}
  Stop-Bar $Bar
  Wait-WingExit
  if($Rescue -and $old){
    if($old.Running){Stop-Bar $old.Running}
    if(Test-Path -LiteralPath $Bar){Start-Process -FilePath $Bar -ArgumentList '--restore' -Wait}
  }elseif($Restore){Restore-Previous $old}
  if($Restore -and !$Rescue -and $old){
    [IO.File]::Delete($OriginalFile)
  }
}
function Start-Session($c){
  if(!$c.layout){throw 'Use aw settings before starting Wing.'}
  if((Get-Layout) -ne $c.layout){$c.layout=Get-Layout;Write-Options $c}
  Use-Environment $c
  $required=@{bar='bar\smooth.exe';wm='wm\leopardwm.exe';files='files\rustyfiles.exe';note='apps\wintools.exe';calc='apps\wintools.exe';photo='apps\photoview.exe';media='apps\wintools.exe';shot='capture\wing-capture.exe';record='capture\wing-capture.exe';argus='apps\Argus.exe'}
  foreach($k in $required.Keys){if($c[$k] -eq '1' -and !(Test-Path -LiteralPath (Join-Path $Root $required[$k]))){throw ("Missing component "+$k)}}
  if($c.wm -eq '1' -and !(Own-Process $Desktop) -and (Get-Process leopardwm -ErrorAction SilentlyContinue)){throw 'Another LeopardWM is running. No changes made.'}
  Save-Original
  $old=Read-Original
  try{
    if($c.wm -eq '1' -and !(Own-Process $Desktop)){
      Write-WingText $env:WING_PROFILE (Profile-Text $c)
      & $Lwm run
      if($LASTEXITCODE -ne 0 -or !(Own-Process $Desktop)){throw 'LeopardWM failed readiness check.'}
    }
    if($c.bar -eq '1'){
      if($c.login -eq '1' -and $old.Smooth -and (Get-RunValue 'Smooth') -eq $old.Smooth){Set-RunValue 'Smooth' ''}
      if($old.Running){Stop-Bar $old.Running}
      if(!(Own-Process $Bar)){
        Start-Process -FilePath $Bar
        Start-Sleep -Milliseconds 1500
        if(!(Own-Process $Bar)){throw 'Smooth did not start.'}
      }
    }else{Restore-Previous $old}
    if(@('key_files','key_shot','key_record','key_monitor','key_rescue')|Where-Object {$c[$_] -eq '1'}){
      Start-Process -FilePath $Aw -ArgumentList '__keys' -WindowStyle Hidden
    }
    Set-WingFolders $c
    Sync-WingShellRoutes ($c.associations -eq '1' -and $c.files -eq '1')
    try{Sync-WingVicinae $c}catch{Write-Warning ("Vicinae: "+$_.Exception.Message)}
    if($c.login -eq '1'){Set-RunValue 'AchmageWing' ('"'+$Bar+'" --wing start')}
  }catch{Stop-Session $false $true;throw}
}
function Write-Options($c){
  $c.scope=Get-Scope
  $lines=foreach($key in ($c.Keys|Sort-Object)){$key+'='+$c[$key]}
  Write-WingText $SettingsFile ($lines -join [Environment]::NewLine)
}
function Get-Inventory {
  # Current process state is authoritative. Never restore a slot or live row from a history log.
  $sid=[Diagnostics.Process]::GetCurrentProcess().SessionId
  $prefix=$Root.TrimEnd('\')+'\'
  Get-Process | ForEach-Object {
    $p=$_
    try{
      if($p.SessionId -eq $sid -and $p.Path -and $p.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and !$p.HasExited -and $p.Id -ne $PID -and $p.ProcessName -notin 'aw','Uninstall'){
        [PSCustomObject]@{Name=$p.ProcessName;Pid=$p.Id;StartUTC=$p.StartTime.ToUniversalTime();Handles=$p.HandleCount;PrivateMiB=[Math]::Round($p.PrivateMemorySize64/1MB,1)}
      }
    }catch{}finally{$p.Dispose()}
  }
}
function Get-WingEffectiveApp([string]$ext) {
  # Query the effective shell handler. A registered option or stale UserChoice
  # does not prove what Windows will launch.
  if(!('Wing.FileHandler' -as [type])){
    Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Runtime.InteropServices;
namespace Wing {
  public static class FileHandler {
    [DllImport("shlwapi.dll",CharSet=CharSet.Unicode)]
    static extern int AssocQueryStringW(uint flags,int kind,string ext,string verb,StringBuilder result,ref uint size);
    public static string Executable(string ext) {
      uint size=4096;
      var value=new StringBuilder((int)size);
      return AssocQueryStringW(0,2,ext,null,value,ref size)==0 ? value.ToString() : "";
    }
  }
}
"@
  }
  [Wing.FileHandler]::Executable($ext)
}
function Get-WingPreferredTypes($cfg) {
  $seen=@{}
  foreach($tool in 'ieum','note','photo','media'){
    if(!(Test-WingFileTool $cfg $tool)){continue}
    $expected=if($tool -eq 'ieum'){$IeumExe}else{Join-Path $Root ('launchers\'+(Get-WingAppTitle $tool)+'.exe')}
    $exts=@(foreach($ext in $FileTypes[$tool]){
      if($tool -eq 'ieum' -and $ext -eq '.txt' -and (Test-WingFileTool $cfg 'note')){continue}
      if(!$seen.ContainsKey($ext)){$seen[$ext]=$true;$ext}
    })
    if($exts.Count){[pscustomobject]@{Tool=$tool;Extensions=$exts;Executable=$expected}}
  }
}
function Get-WingDefaultState($cfg) {
  foreach($row in Get-WingPreferredTypes $cfg){
    $pending=@($row.Extensions|Where-Object {(Get-WingEffectiveApp $_) -ine $row.Executable})
    [pscustomobject]@{Tool=$row.Tool;Count=$row.Extensions.Count;Pending=$pending}
  }
}
function Show-Diagnostics {
  $items=@(Get-Inventory)
  "Windows Task Manager -> $((Get-WingTaskManagerState).Label)"
  [PSCustomObject]@{Layout=(Get-Layout);WingProcesses=$items.Count;Startup=[bool](Get-RunValue 'AchmageWing');Recovery=[bool](Read-Original);BuiltInNameIndex=($cfg.name_index -eq '1')} | Format-List
  $items | Format-Table -AutoSize
  foreach($cls in 'Directory','Drive'){
    $handler=Get-Item -LiteralPath "$(Get-FolderBase)\$cls\shell\open\command" -ErrorAction SilentlyContinue
    $enabled=$handler -and $handler.GetValue('') -ceq (Get-FolderCommand)
    "$cls -> Wing: $enabled"
  }
  foreach($row in Get-WingDefaultState $cfg){
    "$($row.Tool) defaults: $($row.Count - $row.Pending.Count)/$($row.Count)"
    if($row.Pending.Count){"  Windows selection pending: $($row.Pending -join ' ')"}
  }
  $v=Get-VicinaeFiles
  if($v.installed){
    $receipt=if(Test-Path -LiteralPath $v.receipt){[IO.File]::ReadAllText($v.receipt)|ConvertFrom-WingJson}
    "Vicinae: $($receipt.links.Count) launchers, $($receipt.aliases.Count) voice aliases"
  }
  if($Action -eq 'doctor' -and (Own-Process $Desktop)){& $Lwm query hotkeys}
  if($Objects){
    Add-Type -Path (Join-Path $Root 'Objects.cs')
    $s=[Wing.Objects]::Inspect()
    $s | Select-Object ActiveBefore,ActiveAfter,ProcessHandles,VisibleTargets,HiddenIdentities | Format-List
    $services=Get-CimInstance Win32_Service | Where-Object ProcessId -GT 0
    $s.Holders | Select-Object -First 20 | ForEach-Object {
      $entry=$_
      $svc=($services | Where-Object ProcessId -eq $entry.Pid | ForEach-Object Name) -join ','
      [PSCustomObject]@{Owner=$entry.Name;PID=$entry.Pid;Handles=$entry.ProcessHandles;Targets=$entry.UniqueTargets;Repeated=$entry.DuplicateReferences;Exclusive=$entry.ExclusiveTargets;Pattern=$entry.Pattern;Services=$svc}
    } | Format-Table -AutoSize -Wrap
    'Counts describe references. They do not prove exit, a leak, or reclaimable memory.'
    'Repeated references: finish saves/copies first, then close the owning app normally and compare again.'
    'Retained targets: inspect the service host and its trend. Never close foreign handles.'
  }
}
. (Join-Path $PSScriptRoot 'maintenance.ps1')
. (Join-Path $PSScriptRoot 'ownership.ps1')
. (Join-Path $PSScriptRoot 'restore.ps1')
. (Join-Path $PSScriptRoot 'settings.ps1')
. (Join-Path $PSScriptRoot 'defaults-ui.ps1')
. (Join-Path $PSScriptRoot 'vicinae.ps1')
$cfg=Read-Options
Use-Environment $cfg
$mutex=$null
if($Action -notin 'status','doctor','features','defaults','dashboard'){
  $mutex=[Threading.Mutex]::new($false,('Local\AchmageWing.Config.'+(Get-Scope)))
  try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true}
  if(!$owned){$mutex.Dispose();throw 'Another Wing configuration change is in progress.'}
}
try{
switch($Action){
  'features' {$Labels.Keys;return}
  'status' {Show-Diagnostics;return}
  'defaults' {Show-WingDefaultReview $cfg;return}
  'doctor' {Show-Diagnostics;return}
  'settings' {
    if(Own-Process $Bar){Start-Process -FilePath $Bar}
    else{Show-Settings $cfg}
    return
  }
  'apply' {
    try{
      $next=Convert-WingSelection $Selection (Get-Layout)
      if($next.name_index -ne '1' -or $next.files -ne '1' -or $next.menu -ne '1' -or $next.bar -ne '1'){Restore-WingMaintenance}
      Apply-Choices $next
      if($next.argus -ne $cfg.argus){Sync-WingMachine $false ($next.argus -eq '1')}
    }catch{
      Add-Type -AssemblyName System.Windows.Forms
      [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Achmage Wing','OK','Error')
      throw
    }
    return
  }
  'dashboard' {Show-WingDashboard;return}
  'stage' {
    if(!$cfg.layout -or $cfg.scope -ne (Get-Scope)){throw 'Existing user profile is missing'}
    Assert-AppsClosed
    try{Stop-Session $false $false}catch{Start-Session $cfg;throw}
    return
  }
  'recover' {Sync-WingShellRoutes $false;Restore-WingMaintenance;Stop-Session $false $false;return}
  'upgrade' {Initialize-WingCloudNames;Start-Session $cfg;Repair-WingOpenCommands $cfg;return}
  'finish' {Enable-WingMaintenance;Complete-WingUpgrade;return}
  'finish-pca' {Install-WingKeeper;return}
  'retire' {Complete-WingUpgrade;return}
  'configure' {Show-Settings $cfg;return}
  'start' {Start-Session $cfg;return}
  'off' {Stop-Session $false $true;return}
  'rescue' {Stop-Session $true $false;return}
  'unregister' {Remove-Integrations;Complete-WingUpgrade;return}
}
 }finally{
  if($mutex){$mutex.ReleaseMutex();$mutex.Dispose()}
}
