# No real elevations, registrations or processes. All actions are recorded.
$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
$Root=Join-Path $project ('out\test-integrations-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory("$Root\launchers")
[IO.File]::WriteAllText("$Root\inventory.json",'{"wing-setup.exe":"good"}')
[IO.File]::WriteAllText("$Root\launchers\Wing Media Player.exe",'fixture')
foreach($module in 'json','maintenance'){. ([scriptblock]::Create([IO.File]::ReadAllText("$project\installer\$module.ps1")))}
. ([scriptblock]::Create([IO.File]::ReadAllText("$project\installer\settings.ps1")))
function Local-Label([string]$Text){$Text.Split('|')[0]}
$script:said=@()
function Write-WingStep([string]$Text){$script:said+=$Text.Split('|')[0]}
$script:state20=[pscustomobject]@{Owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;Service=$false;Route=$false;Ready=$false;Folder='protected';Conflict=$false}
$script:calls=@()
$script:broker=$false
$script:decline=$false
$script:code=0
$script:ha='good'
function Get-WingTaskManagerState {return $script:state20}
function Get-WingSha256($path){return $script:ha}
function Get-Service($Name,$ErrorAction){
  if(($Name -eq 'AchmageWingMaintenance' -and $script:broker) -or ($Name -eq 'ArgusPrivileged' -and $script:state20.Service)){return $true}
}
function Start-Process {throw 'Only the approved setup program may start'}
function Start-WingElevated([string]$File,[object[]]$Arguments){
  if($File -ne "$Root\wing-setup.exe"){throw 'Unexpected elevation'}
  if($Arguments.Count -ne 5 -or $Arguments[2] -ne $script:state20.Owner -or $Arguments[3] -ne $PID -or $Arguments[4] -ne [Diagnostics.Process]::GetCurrentProcess().StartTime.ToFileTimeUtc()){throw 'Invalid caller'}
  $script:calls+=($Arguments[0]+' '+$Arguments[1])
  if($script:decline){throw 'cancelled'}
  if(!$script:code){
    if($Arguments[0] -eq 'install'){$script:broker=$true}
    if($Arguments[1] -ne 'keep'){
      $yes=$Arguments[1] -eq 'enable'
      $script:state20.Ready=$yes;$script:state20.Route=$yes;$script:state20.Service=$yes
    }
  }
  $dummy=[pscustomobject]@{ExitCode=$script:code}
  $dummy|Add-Member ScriptMethod WaitForExit {}
  $dummy|Add-Member ScriptMethod Dispose {}
  $dummy
}
function Assert-TestCase([bool]$success,[string]$reason){if(!$success){throw $reason}}
try{
  Sync-WingMachine $true $true
  Sync-WingMachine $true $true
  Assert-TestCase (($script:calls -join ',') -eq 'install enable') 'Repeated prompt or missing action'
  $script:decline=$true
  try{Sync-WingMachine $false $false;throw 'Missed cancellation'}catch{if($_.Exception.Message -ne 'cancelled'){throw}}
  Assert-TestCase $script:state20.Route 'Cancelled uninstall dropped ownership'
  $script:decline=$false
  Sync-WingMachine $false $false
  Sync-WingMachine $false $false
  Assert-TestCase (($script:calls -join ',') -eq 'install enable,skip restore,skip restore') 'Unexpected uninstall sequence'
  $script:state20.Ready=$true
  Sync-WingMachine $false $false
  Sync-WingMachine $false $true
  Assert-TestCase ($script:calls.Count -eq 3) 'Independent registration touched'
  $script:state20.Ready=$false
  $script:state20.Conflict=$true
  Assert-TestCase ((Sync-WingMachine $false $true) -eq 22 -and $script:calls.Count -eq 3) 'Existing provider touched, or its reason lost'
  # The rest of the approval does not depend on it.
  $script:broker=$false
  Assert-TestCase ((Sync-WingMachine $true $true) -eq 22 -and $script:broker -and $script:calls[-1] -eq 'install keep') 'Another program in the place of Task Manager stopped the service'
  $script:state20.Conflict=$false
  # An Argus that was installed on its own, or by another account, shows only behind the approval.
  $script:state20.Ready=$false;$script:state20.Route=$false
  foreach($script:code in 21,22,23){
    Assert-TestCase ((Sync-WingMachine $false $true) -eq $script:code) "What was left alone counts as a failure: $script:code"
  }
  & {
    $script:state20.Ready=$true;$script:state20.Route=$true;$script:state20.Service=$false
    $script:code=23
    function Get-Service($Name,$ErrorAction){$Name -eq 'ArgusPrivileged'}
    function Get-WingSha256($path){if($path -like 'protected*'){'old'}else{'good'}}
    $count=$script:calls.Count
    Assert-TestCase ((Sync-WingMachine $false $true) -eq 23) 'A ready route hid the independent outdated service'
    Assert-TestCase ($count -eq $script:calls.Count) 'Asked to update an external service'
    $script:state20.Service=$true
    Assert-TestCase ((Sync-WingMachine $false $true) -eq 23) 'The approval reported a conflict but the old UI still exists'
    $script:state20.Ready=$false;$script:state20.Route=$false;$script:state20.Service=$false
  }
  $script:code=0;$script:calls=@('','','')
  $script:ha='changed'
  try{Sync-WingMachine $false $true;throw 'Missed integrity mismatch'}catch{if($_.Exception.Message -ne (Get-WingSetupProblem 13)){throw}}
  $script:ha='good'
  $script:broker=$false
  Sync-WingMachine $false $true
  Assert-TestCase (!$script:broker -and $script:calls[-1] -eq 'skip enable') 'Argus must work without Search'
  # Every exit code of wing-setup.exe reaches the user as a sentence.
  $script:state20.Ready=$false;$script:state20.Route=$false;$script:state20.Service=$false
  $script:code=5
  try{Sync-WingMachine $false $true;throw 'Missed exit code'}catch{if($_.Exception.Message -notlike '*another Windows account*'){throw}}
  $script:code=0
  $texts=@(5,13,21,22,23,24,31,32,87|ForEach-Object {Get-WingSetupProblem $_})
  Assert-TestCase (@($texts|Where-Object {$_}).Count -eq 9 -and $texts[5] -like '*(24)') 'An exit code has no explanation'
  # An older Argus behind Ctrl+Alt+Del is as good as none, so a declined approval stays open.
  $older=[pscustomobject]@{Ready=$true;Route=$true;Folder='protected'}
  & {
    function Get-Service($Name,$ErrorAction){$service}
    function Get-WingSha256($path){if($path -like 'protected*'){$there}else{'new'}}
    $service=$true;$there='new'
    Assert-TestCase (!(Test-WingTaskManagerOld $older)) 'The same Argus asks again'
    $there='old'
    Assert-TestCase (Test-WingTaskManagerOld $older) 'An older Argus passes for this one'
    $there='new';$service=$false
    Assert-TestCase (Test-WingTaskManagerOld $older) 'A missing service passes'
    $older.Route=$false;$there='old'
    Assert-TestCase (!(Test-WingTaskManagerOld $older)) 'An Argus of its own gets replaced'
  }
  # The approval covers what the profile uses, and nothing else happens in this step.
  & {
    $HomeDir=$Root
    $cfg=@{files='1';name_index='1';menu='1';bar='1';argus='1';associations='1';defaults='auto'}
    function Repair-WingOpenCommands($c){}
    function Test-Path {$true}
    function Sync-WingMachine($search,$argus,$vendor,$edge){$script:asked+=@("$search $argus $vendor $edge");$left}
    $left=$null
    function Connect-WingDefaults {throw 'Default apps need no administrator'}
    function Enable-WingSearch {throw 'The search index needs no administrator'}
    $script:asked=@()
    Enable-WingMaintenance
    $cfg.menu='0'
    Enable-WingMaintenance
    $cfg.argus='0'
    Enable-WingMaintenance
    Assert-TestCase (($script:asked -join ',') -eq 'True True keep keep,False True keep keep,False False keep keep') 'Wrong approval request'
    $script:said=@();$left=22
    Enable-WingMaintenance
    Assert-TestCase (($script:said -join ',') -eq (Get-WingSetupProblem 22)) 'The user does not hear what was left alone'
  }
  $script:legacy='"'+$Root+'\bar\smooth.exe" --wing media "%1"'
  $script:notifications=0
  function Test-WingFileTool($options,$tool){$tool -eq 'media'}
  function Get-Item($LiteralPath,$ErrorAction){
    if($LiteralPath -ne 'HKCU:\Software\Classes\AchmageWing.media\shell\open\command'){throw 'Wrong file type'}
    $k=[pscustomobject]@{};$k|Add-Member ScriptMethod GetValue {param($what) $script:legacy};$k
  }
  function Set-Item($LiteralPath,$Value){$script:legacy=$Value}
  function Notify-WingShell {$script:notifications++}
  Repair-WingOpenCommands @{associations='0'}
  Assert-TestCase ($script:notifications -eq 0) 'Disabled associations changed'
  Repair-WingOpenCommands @{associations='1'}
  Repair-WingOpenCommands @{associations='1'}
  Assert-TestCase ($script:notifications -eq 1 -and $script:legacy -eq ('"'+$Root+'\launchers\Wing Media Player.exe" "%1"')) 'Stale handler not migrated exactly once'
  $script:legacy='Third-party app'
  Repair-WingOpenCommands @{associations='1'}
  Assert-TestCase ($script:legacy -eq 'Third-party app') 'External edit overwritten'
  'Passed grouped approval, order, reuse, cancellation, restore, external ownership, conflict, integrity, exit code, independent Argus and three file migration checks'
}finally{
  [IO.File]::Delete("$Root\inventory.json")
  [IO.File]::Delete("$Root\launchers\Wing Media Player.exe")
  [IO.Directory]::Delete("$Root\launchers")
  [IO.Directory]::Delete($Root)
}
