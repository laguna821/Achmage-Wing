# Only exercise installer routing with local mocks. No real process or service changes.
$ErrorActionPreference='Stop'
$Root=Join-Path $PSScriptRoot 'test-payload'
$module=Join-Path $PSScriptRoot '..\installer\maintenance.ps1'
# The distribution adds a BOM. Read the same UTF-8 source on Windows PowerShell 5.1.
. ([ScriptBlock]::Create([IO.File]::ReadAllText($module)))
$script:installed=$false
$script:consent=$true
$script:attempts=0
$script:searchRequested=$false
function Get-Service([string]$Name,$ErrorAction){
  if($Name -cne 'AchmageWingMaintenance'){throw 'Unexpected service'}
  if($script:installed){[pscustomobject]@{Name=$Name}}
}
function Start-Process($FilePath,$Verb,$WindowStyle,$ArgumentList,[switch]$PassThru,[switch]$Wait){
  if($FilePath -cne (Join-Path $Root 'wing-keeper.exe') -or $Verb -ne 'RunAs' -or $WindowStyle -ne 'Hidden' -or !$PassThru -or !$Wait){throw 'Wrong installer request'}
  if($ArgumentList.Count -ne 2 -or $ArgumentList[0] -cne 'install' -or $ArgumentList[1] -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value){throw 'Wrong account'}
  $script:attempts++
  if(!$script:consent){throw 'Cancelled by user'}
  $script:installed=$true
  [pscustomobject]@{ExitCode=0}
}
function Invoke-FakeWing { $script:searchRequested=$true; throw 'Unexpected search change' }
$Aw='Invoke-FakeWing'
Install-WingKeeper
Install-WingKeeper
if($script:attempts -ne 1 -or !$script:installed -or $script:searchRequested){throw 'Existing helper not reused or search touched'}
$script:installed=$false
$script:consent=$false
$cancelled=$false
try{Install-WingKeeper}catch{if($_.Exception.Message -eq 'Cancelled by user'){$cancelled=$true}else{throw}}
if(!$cancelled -or $script:attempts -ne 2 -or $script:installed -or $script:searchRequested){throw 'Bad cancellation'}
'Passed isolated PCA setup, reuse, cancellation and search separation checks'
