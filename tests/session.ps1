# Exercise the production coordinator with no access to the desktop or user registry.
$ErrorActionPreference='Stop'
$null=. (Join-Path $PSScriptRoot '../installer/wing.ps1') features
$HomeDir=Join-Path $env:TEMP ('WingSessionTest-'+[guid]::NewGuid().ToString('N'))
$Root=Join-Path $HomeDir 'fixture'
$OriginalFile=Join-Path $HomeDir 'original.json'
$script:cases=0
function Assert-Session($condition,$message){
  if(!$condition){throw $message}
  $script:cases++
}
# LeopardWM stays in the background and keeps every handle that it inherits. Waiting for the end of
# its output would mean waiting for the user to sign out. The stand-in starts such a program, too.
& {
  $Lwm=Join-Path $HomeDir 'lwm.cmd'
  $marker=Join-Path $HomeDir 'running'
  $env:WING_PROFILE=Join-Path $HomeDir 'profile.toml'
  Write-WingText $Lwm "@echo off`r`nif `"%1`"==`"run`" (`r`necho 1 >`"%~dp0running`"`r`nstart `"`" /d `"%SystemRoot%`" /b `"%SystemRoot%\System32\ping.exe`" -n 13 127.0.0.1`r`nexit /b 0`r`n)`r`necho Win+F`r`n"
  function Own-Process($path){[IO.File]::Exists($marker)}
  function Profile-Text($c){"`"Win+F`" = `"toggle_fullscreen`"`n"}
  function Get-Process {}
  function Write-Warning($text){$script:said=$text}
  $report=@{};$watch=[Diagnostics.Stopwatch]::StartNew()
  Invoke-WingPart $report wm {Start-WingDesktop @{}}
  $seconds=$watch.Elapsed.TotalSeconds
  foreach($file in $Lwm,$marker,$env:WING_PROFILE){[IO.File]::Delete($file)}
  $env:WING_PROFILE=$null
  Assert-Session ($report.wm -eq 'ready') "the window manager did not start: $script:said"
  Assert-Session ($seconds -lt 8) ("setup waits for the window manager to end: {0:N1} s" -f $seconds)
}
function Get-Scope {'wing-fixture'}
function Get-Layout {'single'}
function Get-RunValue($key){$script:run}
function Set-RunValue($key,$value){$script:run=$value}
function Save-Original {}
function Read-Original {@{}}
function Stop-Session {throw 'A feature failure must not undo the entire desktop'}
function Stop-WingGuard {}
function Use-Environment($c){}
function Start-Process($FilePath){if($FilePath -notlike '*WingCheck.exe'){throw 'Unexpected process'};$script:opened++}
function Start-WingDesktop($c){if($fail -eq 'wm'){throw 'wm failed'}}
function Start-WingBar($c,$old){if($fail -eq 'bar'){throw 'bar failed'}}
function Start-WingKeys {if($fail -eq 'keys'){throw 'keys failed'}}
function Set-WingFolders($c){if($fail -eq 'folders'){throw 'folders failed'}}
function Sync-WingShellRoutes($on){if($fail -eq 'shell'){throw 'shell failed'}}
function Sync-WingVicinae($c){if($fail -eq 'shortcuts'){throw 'shortcuts failed'}}
function Start-WingGuard($c,$report){if($fail -eq 'monitor'){throw 'monitor failed'}}
function Enable-WingMaintenance {$script:steps+='admin';if($deny){throw 'user declined'}}
function Get-WingDefaultReport($c){@{Pending=0}}
function Test-WingAutoDefaults($c){$auto}
function Connect-WingDefaults($c){$script:steps+='defaults'}
function Register-Apps($c){$script:registered++}
function Save-Choices {}
function Assert-RegistrationFree($c){}
function Add-WingPath {}
function Get-WingTaskManagerState {@{Ready=$true}}
$cfg=Convert-WingSelection ('1'*24) 'single'
$cfg.scope=Get-Scope
$run=''
$Action='start'
try{
  foreach($fail in 'wm','bar','keys','folders','shell','shortcuts','monitor','none'){
    Start-Session $cfg
    foreach($name in 'wm','bar','keys','folders','shell','shortcuts','monitor','login'){
      $want=if($fail -eq $name){'failed'}else{'ready'}
      Assert-Session ($script:SessionResult[$name] -eq $want) "$fail affected $name"
    }
    Assert-Session ($script:run -eq (Get-WingLoginCommand)) 'login not kept'
  }
  $script:run='another app'
  Start-Session $cfg
  Assert-Session ($script:SessionResult.login -eq 'failed' -and $script:run -eq 'another app') 'unowned login changed'
  $script:run=''
  $Action='repair'
  $script:registered=0;$script:opened=0
  Repair-WingSession
  Assert-Session ($script:registered -eq 1 -and $script:opened -eq 1) 'repair not completed'
  $Action='finish'
  foreach($deny in $false,$true){
    $script:steps=@();$auto=$true
    Complete-WingInstall
    Assert-Session (($script:steps -join ',') -eq 'admin,defaults') 'first approval, then default apps'
    $r=[IO.File]::ReadAllText((Join-Path $HomeDir 'session-report.json'))|ConvertFrom-Json
    Assert-Session (($r.machine -eq 'failed') -eq $deny) 'machine result'
    Assert-Session ($r.keys -eq 'ready') 'UAC failure stopped shortcuts'
  }
  $script:steps=@();$deny=$false;$auto=$false
  Complete-WingInstall
  Assert-Session (($script:steps -join ',') -eq 'admin') 'no choice of the user, no change of default apps'
  $Action='heal'
  $script:SessionResult=$null
  Invoke-WingHeal
  Assert-Session ($null -eq $script:SessionResult) 'monitor restarted after explicit stop'
  $Action='start'
  & {
    $scope='wing-rescue-'+[guid]::NewGuid().ToString('N')
    function Get-Scope {$scope}
    $options=$cfg.Clone()
    $options.scope=$scope
    $script:afterRescue=@()
    $interrupt=$true
    function Start-WingDesktop($c){if($interrupt){Request-WingRescue}}
    function Start-WingBar($c,$old){$script:afterRescue+='bar'}
    function Start-WingKeys {$script:afterRescue+='keys'}
    function Start-WingGuard($c,$report){$script:afterRescue+='monitor'}
    function Set-WingFolders($c){$script:afterRescue+='folders'}
    $cancelled=$false
    try{Start-Session $options}catch [OperationCanceledException]{$cancelled=$true}
    Assert-Session ($cancelled -and !$script:afterRescue.Count) ('startup continued after rescue: '+($script:afterRescue -join ', '))
    $interrupt=$false
    Start-Session $options
    Assert-Session ($script:afterRescue -contains 'keys') 'rescue blocked a later start'
  }
  $cfg.scope='another-user'
  $blocked=$false
  try{Start-Session $cfg}catch{$blocked=$true}
  Assert-Session $blocked 'cross-user profile not rejected'
  "PASS $script:cases isolated session, repair, approval and cancellation checks"
}finally{
  [IO.File]::Delete((Join-Path $HomeDir 'session-report.json'))
  if([IO.Directory]::Exists($HomeDir)){[IO.Directory]::Delete($HomeDir)}
}
