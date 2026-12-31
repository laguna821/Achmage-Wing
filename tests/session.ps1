# Exercise the production coordinator with no access to the desktop or user registry.
$ErrorActionPreference='Stop'
$env:WING_SILENT='1'
$env:WING_INTERACTIVE_REMOVE='1'
$null=. (Join-Path $PSScriptRoot '../installer/wing.ps1') features
# The taskbar and the window manager stay for the whole session, and so would the variable, in them
# and in every app that is opened from them.
if($env:WING_SILENT -or !$Silent){throw 'WING_SILENT reaches the programs that setup starts'}
if($env:WING_INTERACTIVE_REMOVE -or $ReviewRemoval){throw 'Uninstall prompt must not reach setup or children'}
$Silent=$false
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
  function Write-WingStep($text){$script:said=$text}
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
function Write-WingStep([string]$text){$script:said+=@($text)}
function Start-WingDesktop($c){if($fail -eq 'wm'){throw 'wm failed'}}
function Start-WingBar($c,$old){if($fail -eq 'bar'){throw 'bar failed'}}
function Start-WingKeys {if($fail -eq 'keys'){throw 'keys failed'}}
function Set-WingFolders($c){if($fail -eq 'folders'){throw 'folders failed'}}
function Sync-WingShellRoutes($on){if($fail -eq 'shell'){throw 'shell failed'}}
function Sync-WingVicinae($c){if($fail -eq 'shortcuts'){throw 'shortcuts failed'}}
function Start-WingGuard($c,$report){if($fail -eq 'monitor'){throw 'monitor failed'}}
function Enable-WingMaintenance {$script:steps+='admin';if($deny){throw 'user declined'}}
function Get-WingDefaultReport($c){@{Pending=$left}}
function Test-WingAutoDefaults($c){$auto}
function Connect-WingDefaults($c){$script:steps+='defaults';if($broken){throw 'defaults failed'}}
function Get-Service([string]$Name,$ErrorAction){if($Name -cne 'AchmageWingMaintenance'){throw 'Unexpected service'};if($approved){$true}}
function Enable-WingSearch {
  $script:steps+='search'
  $flag=Join-Path $HomeDir 'search-pending'
  if($indexing){Write-WingText $flag '1'}else{[IO.File]::Delete($flag)}
}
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
    $script:said=@()
    Start-Session $cfg
    Assert-Session (($script:said -join ',') -eq $(if($fail -eq 'none'){''}else{"${fail}: $fail failed"})) "no reason on record for $fail"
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
  foreach($own in ('"'+$Aw+'" start'),('"'+$Bar+'" --wing start')){
    $script:run=$own
    Start-Session $cfg
    Assert-Session ($script:SessionResult.login -eq 'ready' -and $script:run -eq (Get-WingLoginCommand)) 'startup entry of an earlier version not taken over'
  }
  # The finish step. Get-Service answers only after the approval of this or an earlier setup.
  $Action='finish'
  function Read-Result {[IO.File]::ReadAllText((Join-Path $HomeDir 'session-report.json'))|ConvertFrom-Json}
  function Invoke-Finish {
    $script:steps=@();$script:said=@();$script:opened=0;$script:problem=$null
    try{Complete-WingInstall}catch{$script:problem=$_.Exception.Message}
    ($script:steps -join ',')+'|'+$script:problem+'|'+$script:opened
  }
  $deny=$false;$approved=$true;$auto=$true;$left=0;$broken=$false;$indexing=$false
  Assert-Session ((Invoke-Finish) -eq 'admin,defaults,search||0') 'one approval first, then the rest, and nothing to report'
  $r=Read-Result
  Assert-Session ($r.machine -eq 'ready' -and $r.selection -eq 'ready' -and $r.defaults -eq 'ready' -and $r.search -eq 'ready') 'complete result'
  $deny=$true;$approved=$false
  Assert-Session ((Invoke-Finish) -eq 'admin,defaults|user declined|0') 'a refusal reaches setup after everything that needs no approval'
  $r=Read-Result
  Assert-Session ($r.machine -eq 'failed' -and $r.keys -eq 'ready' -and $r.selection -eq 'ready') 'a refusal stopped something else'
  $deny=$false;$approved=$true;$indexing=$true;$left=3
  Assert-Session ((Invoke-Finish) -eq 'admin,defaults,search||0') 'waiting is not a failure'
  $r=Read-Result
  Assert-Session ($r.machine -eq 'ready' -and $r.search -eq 'pending' -and $r.defaults -eq 'pending') 'what is left is on record'
  $auto=$false;$indexing=$false
  Assert-Session ((Invoke-Finish) -eq 'admin,search||0') 'no choice of the user, no change of default apps'
  $auto=$true;$broken=$true
  Assert-Session ((Invoke-Finish) -eq 'admin,defaults,search||1' -and $script:said -contains 'selection: defaults failed') 'a failure opens the check, with its reason on record'
  $Silent=$true
  Assert-Session ((Invoke-Finish) -eq 'admin,defaults,search||0') 'a silent setup opens nothing'
  $Silent=$false
  $broken=$false
  & {
    function Get-WingTaskManagerState {@{Ready=$false;Conflict=$true}}
    Assert-Session ((Invoke-Finish) -eq 'admin,defaults,search||0') 'another program in the place of Task Manager does not fail setup'
    Assert-Session ((Read-Result).machine -eq 'pending') 'and the result shows it'
    $cfg.argus='0'
    [void](Invoke-Finish)
    Assert-Session ((Read-Result).machine -eq 'ready') 'without Argus, Task Manager does not count'
    $cfg.argus='1'
  }
  # Nobody could answer the approval during setup, for example over a remote connection. Repair asks again.
  $Action='repair'
  function Enable-WingMaintenance {$script:steps+='admin';if($deny){throw 'user declined'};$script:approved=$true}
  function Get-WingTaskManagerState {@{Ready=($approved -and !$other);Conflict=$other}}
  function Invoke-Repair {
    $script:steps=@();$script:said=@();$script:opened=0
    Repair-WingSession
    ($script:steps -join ',')+'|'+$script:opened
  }
  $deny=$true;$approved=$false;$other=$false;$left=0
  Assert-Session ((Invoke-Repair) -eq 'admin|1') 'repair does not ask for the approval that is still open'
  $r=Read-Result
  Assert-Session ($r.machine -eq 'failed' -and $r.keys -eq 'ready' -and $script:said -contains 'machine: user declined') 'a second refusal'
  $deny=$false
  Assert-Session ((Invoke-Repair) -eq 'admin,search|1') 'repair does not complete setup'
  $r=Read-Result
  Assert-Session ($r.machine -eq 'ready' -and $r.search -eq 'ready') 'result of the later approval'
  Assert-Session ((Invoke-Repair) -eq '|1') 'a complete installation asks nothing'
  $other=$true
  Assert-Session ((Invoke-Repair) -eq '|1' -and (Read-Result).machine -eq 'pending') 'another program replaces Task Manager'
  $other=$false
  Assert-Session ((Invoke-Repair) -eq '|1' -and (Read-Result).machine -eq 'ready') 'the other program is gone again'
  # An upgrade brought a newer Argus, and its approval was declined.
  function Test-WingTaskManagerOld($state){$old}
  $old=$true
  Assert-Session ((Invoke-Repair) -eq 'admin,search|1') 'repair does not ask for the newer Argus'
  Assert-Session ((Read-Result).machine -eq 'pending') 'the old Argus is still pending after approval'
  & {
    function Get-WingTaskManagerState {@{Ready=$true;Route=$true;Service=$false;Conflict=$false}}
    function Get-Service($Name,$ErrorAction){$true}
    Assert-Session (!(Test-WingApprovalOpen $cfg)) 'repair cannot replace a separately installed service'
    Assert-Session ((Get-WingMachineResult $cfg) -eq 'pending') 'an external old service is not up to date'
  }
  $old=$false
  $approved=$false;$Action='start'
  Assert-Session ((Invoke-Repair) -eq '|0') 'signing in must not ask for an approval'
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
  foreach($file in 'search-pending','session-report.json'){[IO.File]::Delete((Join-Path $HomeDir $file))}
  if([IO.Directory]::Exists($HomeDir)){[IO.Directory]::Delete($HomeDir)}
}
