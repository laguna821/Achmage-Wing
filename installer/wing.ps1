# Uses the Windows configuration fallback. Nothing in status/doctor changes the desktop.
[CmdletBinding()]
param([ValidateSet('settings','defaults','start','check','repair','heal','off','rescue','status','doctor','unregister','features','install','configure','apply','stage','finish','finish-pca','retire','verify-package','recover','dashboard')][string]$Action='status',[switch]$Objects,[switch]$All,[string]$Selection)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath=Join-Path $PSHOME 'Modules'}
# /S sets this. The taskbar, the window manager and every app opened from them would inherit it.
$Silent=[bool]$env:WING_SILENT
$env:WING_SILENT=$null
$SetupWindow=0L
if($Action -eq 'finish'){[void][long]::TryParse($env:WING_SETUP_WINDOW,[ref]$SetupWindow)}
$env:WING_SETUP_WINDOW=$null
$ReviewRemoval=$Action -eq 'unregister' -and !$Silent -and $env:WING_INTERACTIVE_REMOVE -eq '1'
$env:WING_INTERACTIVE_REMOVE=$null
$KO=[Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'ko'
function Local-Label([string]$Text){$v=$Text.Split('|'); if($KO -and $v.Length -gt 1){$v[1]}else{$v[0]}}
$HomeDir=Join-Path $env:LOCALAPPDATA 'Achmage\Wing'
# One line for the setup window and for setup.log, which stays when setup fails.
function Write-WingStep([string]$Text){
  $Text=Local-Label $Text
  Write-Host $Text
  try{
    $log=Join-Path $HomeDir 'setup.log'
    [void][IO.Directory]::CreateDirectory($HomeDir)
    if([IO.File]::Exists($log) -and [IO.FileInfo]::new($log).Length -gt 256KB){[IO.File]::Delete($log)}
    [IO.File]::AppendAllText($log,((Get-Date -Format 'yyyy-MM-dd HH:mm:ss ')+$Action+'  '+$Text+[Environment]::NewLine))
  }catch{}
}
# The installer shows this line when a step fails. Every way to stop leaves one, also a damaged file
# or another Wing task that does not end.
$Reason=Join-Path $HomeDir 'setup-error.txt'
trap{
  if($Action -in 'stage','install','configure','recover','finish','unregister'){
    $text=$_.Exception.Message
    try{Write-WingStep $text;[IO.File]::WriteAllText($Reason,$text.Replace("`r",' ').Replace("`n",' '),[Text.UnicodeEncoding]::new($false,$false))}catch{}
  }
  break
}
function Get-WingSha256([string]$Path){
  $sha=[Security.Cryptography.SHA256]::Create()
  $stream=$null
  try{
    $stream=[IO.File]::OpenRead($Path)
    return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')
  }finally{if($stream){$stream.Dispose()};$sha.Dispose()}
}
$Root=$PSScriptRoot
# stage prepares the version that is installed now, if there is one.
if($Action -eq 'stage'){
  $oldDir=Join-Path $env:LOCALAPPDATA 'Programs\Achmage Wing'
  if($Root -ine ($oldDir+'.wing-next')){throw 'Invalid upgrade stage'}
  if([IO.Directory]::Exists($oldDir)){
    if([IO.File]::GetAttributes($oldDir) -band [IO.FileAttributes]::ReparsePoint){throw 'Redirected upgrade path'}
    $Root=$oldDir
  }
}
if($Action -in 'stage','install','configure','verify-package'){
  $inventory=[IO.File]::ReadAllText("$PSScriptRoot\inventory.json")|ConvertFrom-Json
  foreach($prop in $inventory.psobject.Properties){
    $name=$prop.Name
    if($name -match '(^[\\/]|:|(^|[\\/])\.\.([\\/]|$))' -or (Get-WingSha256 (Join-Path $PSScriptRoot $name)) -ine $prop.Value){
      throw (Local-Label "The setup files are damaged. Download the installer again. ($name)|설치 파일이 손상됐습니다. 설치 파일을 다시 내려받으세요. ($name)")
    }
  }
}
if($Action -eq 'verify-package'){return}
$SettingsFile=Join-Path $HomeDir 'wing.ini'
$OriginalFile=Join-Path $HomeDir 'original.json'
$RunKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$Aw=Join-Path $Root 'aw.exe'
$Bar=Join-Path $Root 'bar\smooth.exe'
$Lwm=Join-Path $Root 'wm\lwm.exe'
$Desktop=Join-Path $Root 'wm\leopardwm.exe'
$Features=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'features.json'))|ConvertFrom-Json
$Labels=[ordered]@{}
$Needs=@{}
foreach($feature in $Features){
  $Labels.Add($feature.key,$feature.label)
  if($feature.needs){$Needs[$feature.key]=$feature.needs}
}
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
  # On the disk before it replaces the last one. Otherwise a power cut leaves zeros in its place.
  $bytes=[Text.UTF8Encoding]::new($false).GetBytes($Text)
  $stream=[IO.File]::Create($temp)
  try{$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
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
function Read-Original {Read-WingRecord $OriginalFile}
# Our own entries under Run, from this version and from earlier ones.
function Test-WingStartup([string]$command){$command -in @((Get-WingLoginCommand),('"'+$Aw+'" start'),('"'+$Bar+'" --wing start'))}
function Save-Original {
  if(Read-Original){return}
  $old=@(Get-Process -Name smooth -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId -and $_.Path -and $_.Path -ne $Bar} | Select-Object -ExpandProperty Path -Unique)
  if($old.Count -gt 1){throw (Local-Label 'More than one Smooth is running. Close them and try again.|Smooth가 여러 개 실행 중입니다. 종료한 뒤 다시 시도하세요.')}
  # An entry of our own without this file is what an interrupted setup or removal left.
  $entry=Get-RunValue 'AchmageWing'
  if($entry -and !(Test-WingStartup $entry)){throw 'An existing Wing registration has no matching recovery file.'}
  $before=@{Smooth=(Get-RunValue 'Smooth');Running=$old[0];Created=(Get-Date).ToUniversalTime().ToString('o')}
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
  if(Own-Process $File){throw (Local-Label 'The taskbar (Smooth) is still running. Try again.|작업 표시줄(Smooth)이 아직 실행 중입니다. 다시 시도하세요.')}
}
function Restore-Previous($old){
  if(!$old){return}
  if($old.Smooth -and !(Get-RunValue 'Smooth')){Set-RunValue 'Smooth' $old.Smooth}
  if($old.Running -and [IO.Path]::GetFileName($old.Running) -ieq 'smooth.exe' -and (Test-Path -LiteralPath $old.Running) -and !(Own-Process $old.Running)){
    $save=$env:SMOOTH_HOME
    try{$env:SMOOTH_HOME=$null;Start-Process -FilePath $old.Running}finally{$env:SMOOTH_HOME=$save}
  }
}
# Switching off puts many parts back, each on its own. A record that cannot be read must not keep
# the taskbar, the windows or the other settings from coming back. What failed is reported at the
# end, and its record stays for the next try. Only an upgrade stops at the first failure.
function Stop-Session([bool]$Rescue,[bool]$Restore){
  if($Rescue){Request-WingRescue}
  $failed=New-Object Collections.ArrayList
  $part={param([scriptblock]$work)
    if(!$Rescue -and !$Restore){. $work;return}
    try{. $work}catch{[void]$failed.Add($_.Exception.Message)}
  }
  & $part {Stop-WingGuard}
  $known=Test-Path -LiteralPath $OriginalFile
  $old=& $part {Read-Original}
  & $part {if(Test-WingStartup (Get-RunValue 'AchmageWing')){Set-RunValue 'AchmageWing' ''}}
  & $part {
    if((Test-Path -LiteralPath $SettingsFile) -and (Test-Path -LiteralPath $Aw)){
      & $Aw __stopkeys
      if($LASTEXITCODE -ne 0){throw (Local-Label 'The Wing shortcuts are still on. Try again.|Wing 단축키가 아직 켜져 있습니다. 다시 시도하세요.')}
    }
  }
  & $part {
    if(Own-Process $Desktop){
      if($Rescue){& $Lwm panic-revert}
      & $Lwm stop
    }
    if($Rescue -and (Test-Path -LiteralPath $Lwm) -and $known){& $Lwm emergency-uncloak}
  }
  if($Rescue){
    & $part {Stop-Bar $Bar;Wait-WingExit}
    if($known){
      & $part {if($old.Running){Stop-Bar $old.Running}}
      & $part {if(Test-Path -LiteralPath $Bar){Start-Process -FilePath $Bar -ArgumentList '--restore' -Wait}}
    }
  }else{
    & $part {
      Stop-Bar $Bar
      Wait-WingExit
      if($Restore){Restore-Previous $old}
    }
  }
  if($Rescue -or $Restore){
    & $part {Sync-WingVicinae @{}}
    & $part {Undo-WingFolders}
    & $part {Sync-WingShellRoutes $false}
    & $part {
      $search=@('search-owner.json','search-pending'|Where-Object {[IO.File]::Exists((Join-Path $HomeDir $_))})
      Restore-WingMaintenance
      # The next start replaces Windows Search again.
      if($search.Count){[IO.File]::WriteAllText((Join-Path $HomeDir 'search-pending'),'1')}
    }
    $report=Join-Path $HomeDir 'session-report.json'
    if([IO.File]::Exists($report)){[IO.File]::Delete($report)}
  }
  if($failed.Count){throw ($failed -join [Environment]::NewLine)}
  if($Restore -and !$Rescue -and $known){[IO.File]::Delete($OriginalFile)}
}
# The new version could not be set up, and the one before it comes back. Only the last step of setup
# changes the search. So whatever replaced Windows Search before the upgrade still does.
function Undo-WingUpgrade {
  Sync-WingShellRoutes $false
  Stop-Session $false $false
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
# Ask Windows what it really does with a type or a program id. A registered option or a stale
# UserChoice does not prove what Windows will launch.
function Get-WingAssociation([string]$name,[int]$kind) {
  if(!('Wing.FileHandler' -as [type])){
    Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Runtime.InteropServices;
namespace Wing {
  public static class FileHandler {
    [DllImport("shlwapi.dll",CharSet=CharSet.Unicode)]
    static extern int AssocQueryStringW(uint flags,int kind,string name,string verb,StringBuilder result,ref uint size);
    public static string Query(string name,int kind) {
      uint size=4096;
      var value=new StringBuilder((int)size);
      return AssocQueryStringW(0,kind,name,null,value,ref size)==0 ? value.ToString() : "";
    }
  }
}
"@
  }
  [Wing.FileHandler]::Query($name,$kind)
}
function Get-WingEffectiveApp([string]$ext) {Get-WingAssociation $ext 2}
function Get-WingEffectiveId([string]$ext) {
  $id=Get-WingAssociation $ext 20
  if($id -and $id -ne 'Unknown'){$id}
}
# The name that Windows shows for the app of a program id, also for Store apps.
function Get-WingAppName([string]$id) {Get-WingAssociation $id 4}
function Get-WingPreferredTypes($cfg) {
  $seen=@{}
  foreach($tool in 'ieum','note','photo','media'){
    if(!(Test-WingFileTool $cfg $tool)){continue}
    $expected=if($tool -eq 'ieum'){$IeumExe}else{Join-Path $Root ('launchers\'+(Get-WingAppTitle $tool)+'.exe')}
    $offered=if($tool -eq 'ieum'){Get-WingOfficeTypes}else{$FileTypes[$tool]}
    $exts=@(foreach($ext in $offered){
      if($tool -eq 'ieum' -and $ext -eq '.txt' -and (Test-WingFileTool $cfg 'note')){continue}
      if(!$seen.ContainsKey($ext)){$seen[$ext]=$true;$ext}
    })
    if($exts.Count){[pscustomobject]@{Tool=$tool;Extensions=$exts;Executable=$expected}}
  }
}
# Another Achmage app that the user picked for a type, such as PDFCraft for PDF, stays.
function Test-WingOtherAchmageApp([string]$ext) {(Get-Choice $ext) -match '^Achmage(?!Wing\.)'}
function Get-WingDefaultState($cfg,$include=$null) {
  foreach($row in Get-WingPreferredTypes $cfg){
    $wanted=@($row.Extensions|Where-Object {($null -eq $include -or $_ -in $include) -and !(Test-WingOtherAchmageApp $_)})
    $pending=@($wanted|Where-Object {(Get-WingEffectiveApp $_) -ine $row.Executable})
    [pscustomobject]@{Tool=$row.Tool;Count=$wanted.Count;Pending=$pending}
  }
}
function Show-Diagnostics {
  $items=@(Get-Inventory)
  $keyId=Get-WingKeysPid
  "Wing input ready: $([bool]$keyId)"
  $reportFile=Join-Path $HomeDir 'session-report.json'
  Read-WingRecord $reportFile|Format-List
  "Windows Task Manager -> $((Get-WingTaskManagerState).Label)"
  [PSCustomObject]@{Layout=(Get-Layout);WingProcesses=$items.Count;Startup=[bool](Get-RunValue 'AchmageWing');Recovery=[bool](Read-Original);BuiltInNameIndex=($cfg.name_index -eq '1')} | Format-List
  $items | Format-Table -AutoSize
  "Search: $(if([IO.File]::Exists("$HomeDir\search-owner.json")){'Wing'}elseif([IO.File]::Exists("$HomeDir\search-pending")){'Windows, until the Wing index is ready'}else{'Windows'})"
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
    $receipt=Read-WingRecord $v.receipt -Map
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
. (Join-Path $PSScriptRoot 'session.ps1')
. (Join-Path $PSScriptRoot 'maintenance.ps1')
. (Join-Path $PSScriptRoot 'ownership.ps1')
. (Join-Path $PSScriptRoot 'restore.ps1')
. (Join-Path $PSScriptRoot 'settings.ps1')
. (Join-Path $PSScriptRoot 'defaults-ui.ps1')
. (Join-Path $PSScriptRoot 'vicinae.ps1')
$cfg=Read-Options
Use-Environment $cfg
# One task at a time. After signing in, the start alone can take half a minute, and setup may well
# come at the same moment. Up to 1.5.0, that start could also wait for as long as its window manager
# ran, so nothing else ever got its turn. The steps that close the window manager anyway do it early.
function Enter-WingTurn([Threading.Mutex]$turn,[double]$seconds,[double]$patience){
  $clock=[Diagnostics.Stopwatch]::StartNew()
  $told=$false;$asked=$Action -notin 'stage','unregister'
  for(;;){
    $left=$seconds-$clock.Elapsed.TotalSeconds
    try{if($turn.WaitOne([int](1000*[Math]::Max(0,[Math]::Min(0.5,$left))))){return $true}}
    catch [Threading.AbandonedMutexException]{return $true}
    if($left -le 0){return $false}
    if(!$told){$told=$true;Write-WingStep 'Waiting for another Wing task to end.|다른 Wing 작업이 끝나기를 기다립니다.'}
    if(!$asked -and $clock.Elapsed.TotalSeconds -ge $patience){
      $asked=$true
      if(Own-Process $Desktop){& $Lwm stop|Out-Null}
    }
  }
}
$mutex=$null
if($Action -notin 'status','doctor','features','defaults','dashboard','check'){
  $mutex=[Threading.Mutex]::new($false,('Local\AchmageWing.Config.'+(Get-Scope)))
  # The emergency way back works even while a setup hangs. A second settings window or automatic
  # repair is not worth a wait.
  $wait=if($Action -eq 'rescue'){3}elseif($Action -in 'settings','heal'){0}else{60}
  $owned=Enter-WingTurn $mutex $wait 15
  if(!$owned){$mutex.Dispose();$mutex=$null}
  if(!$owned -and $Action -ne 'rescue'){throw (Local-Label 'Another Wing task is still running. Close open Wing windows and approval prompts, then try again.|다른 Wing 작업이 아직 끝나지 않았습니다. 열려 있는 Wing 설정 창이나 승인 창을 닫고 다시 시도하세요.')}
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
      if($next.argus -ne $cfg.argus){
        $left=Sync-WingMachine $false ($next.argus -eq '1')
        if($left){throw (Get-WingSetupProblem $left)}
      }
    }catch{
      Add-Type -AssemblyName System.Windows.Forms
      [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Achmage Wing','OK','Error')
      throw
    }
    return
  }
  'dashboard' {Show-WingDashboard;return}
  'stage' {
    if($Root -ieq $oldDir){
      if($cfg.layout -and $cfg.scope -ne (Get-Scope)){throw (Local-Label 'This Wing profile belongs to another Windows account.|다른 Windows 계정의 Wing 설정입니다.')}
      Assert-AppsClosed
      # If this fails, setup starts the installed version again with its own scripts.
      Stop-Session $false $false
    }
    Clear-WingWay $oldDir
    Clear-WingStage $PSScriptRoot
    return
  }
  'recover' {Undo-WingUpgrade;return}
  'install' {Install-Wing;return}
  'finish' {Complete-WingInstall;Complete-WingUpgrade;return}
  'check' {Start-Process -FilePath (Join-Path $Root 'WingCheck.exe');return}
  'repair' {Repair-WingSession;return}
  'heal' {Invoke-WingHeal;return}
  'finish-pca' {Install-WingKeeper;return}
  'retire' {Complete-WingUpgrade;return}
  'configure' {Show-Settings $cfg;return}
  'start' {Repair-WingSession;return}
  'off' {Stop-Session $false $true;return}
  'rescue' {Stop-Session $true $false;return}
  'unregister' {Remove-Integrations;Complete-WingUpgrade;Clear-WingHome $All;return}
}
}finally{
  if($mutex){$mutex.ReleaseMutex();$mutex.Dispose()}
}
