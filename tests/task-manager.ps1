# No real elevations, registrations or processes. All actions are recorded.
$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
$Root=Join-Path $project ('out\test-integrations-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory("$Root\launchers")
[IO.File]::WriteAllText("$Root\inventory.json",'{"wing-setup.exe":"good"}')
[IO.File]::WriteAllText("$Root\launchers\Wing Media Player.exe",'fixture')
. ([scriptblock]::Create([IO.File]::ReadAllText("$project\installer\maintenance.ps1")))
. ([scriptblock]::Create([IO.File]::ReadAllText("$project\installer\settings.ps1")))
$script:state20=[pscustomobject]@{Owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;Service=$false;Route=$false;Ready=$false;Folder='protected';Conflict=$false}
$script:calls=@()
$script:broker=$false
$script:decline=$false
$script:ha='good'
function Get-WingTaskManagerState {return $script:state20}
function Get-WingSha256($path){return $script:ha}
function Get-Service($Name,$ErrorAction){
  if(($Name -eq 'AchmageWingMaintenance' -and $script:broker) -or ($Name -eq 'ArgusPrivileged' -and $script:state20.Service)){return $true}
}
function Start-Process($FilePath,$Verb,$WindowStyle,$ArgumentList,[switch]$PassThru){
  if($FilePath -ne "$Root\wing-setup.exe" -or $Verb -ne 'RunAs' -or $WindowStyle -ne 'Hidden' -or !$PassThru){throw 'Unexpected elevation'}
  if($ArgumentList.Count -ne 5 -or $ArgumentList[2] -ne $script:state20.Owner -or $ArgumentList[3] -ne $PID -or $ArgumentList[4] -ne [Diagnostics.Process]::GetCurrentProcess().StartTime.ToFileTimeUtc()){throw 'Invalid caller'}
  $script:calls+=($ArgumentList[0]+' '+$ArgumentList[1])
  if($script:decline){throw 'cancelled'}
  if($ArgumentList[0] -eq 'install'){$script:broker=$true}
  if($ArgumentList[1] -ne 'keep'){
    $yes=$ArgumentList[1] -eq 'enable'
    $script:state20.Ready=$yes;$script:state20.Route=$yes;$script:state20.Service=$yes
  }
  $dummy=[pscustomobject]@{ExitCode=0}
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
  try{Sync-WingMachine $false $true;throw 'Missed conflict'}catch{if($_.Exception.Message -notlike '*Existing handler retained*'){throw}}
  Assert-TestCase ($script:calls.Count -eq 3) 'Existing provider touched'
  $script:state20.Conflict=$false
  $script:ha='changed'
  try{Sync-WingMachine $false $true;throw 'Missed integrity mismatch'}catch{if($_.Exception.Message -notlike '*integrity*'){throw}}
  $script:ha='good'
  $script:broker=$false
  Sync-WingMachine $false $true
  Assert-TestCase (!$script:broker -and $script:calls[-1] -eq 'skip enable') 'Argus must work without Search'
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
  'Passed grouped approval, reuse, cancellation, restore, external ownership, conflict, integrity, independent Argus and three file migration checks'
}finally{
  [IO.File]::Delete("$Root\inventory.json")
  [IO.File]::Delete("$Root\launchers\Wing Media Player.exe")
  [IO.Directory]::Delete("$Root\launchers")
  [IO.Directory]::Delete($Root)
}
