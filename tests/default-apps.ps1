$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
. "$project\installer\wing.ps1" features | Out-Null
$cfg=@{associations='1';note='1';media='1';photo='1'}
$IeumExe=(Get-Process -Id $PID).Path
$script:verified=0
function Assert-Default($ok,$label){if(!$ok){throw "FAILED $label"}; $script:verified++}
& {
  function Get-ItemPropertyValue { $script:testBuild }
  foreach($n in @(17763,19041,19044,19045,22000,22631,26100)){
    $script:testBuild=$n
    Assert-Default ((Test-WingDefaultAutomationSupported) -eq ($n -ge 17763)) "build $n automation"
    Assert-Default ((Test-WingModernDefaultPage) -eq ($n -ge 22000)) "build $n Settings selection"
  }
}
& {
  function Test-WingDefaultAutomationSupported { $false }
  function Initialize-WingDefaultAutomation {throw 'Windows 10 should never run Windows 11 automation'}
  function Get-WingPreferredTypes {throw 'Windows 10 automation must exit before selecting types'}
  Invoke-WingDefaultAutomation $cfg
  $manual=@(Get-WingDefaultGroups @([pscustomobject]@{Tool='ieum';Pending=@('.md','.docx')}) @('.docx'))
  Assert-Default ($manual.Count -eq 1 -and $manual[0].Uri -eq 'ms-settings:defaultapps' -and $manual[0].Types.Count -eq 2) 'Windows 10 manual fallback'
}
# Exercise the Windows 11 fixtures on either test host.
function Test-WingDefaultAutomationSupported { $true }
function Test-WingModernDefaultPage { $true }
Assert-Default (Test-Wing10FileRow '.txt, TXT file' '.txt') 'match full file extension'
Assert-Default (!(Test-Wing10FileRow '.txtx, typo' '.txt')) 'reject similar extension'
Assert-Default (!(Test-Wing10FileRow '.mdx' '.md')) 'reject markdown prefix'
# All OS-level lookups below are fixtures. Never open Settings or mutate a choice.
function Start-Process {throw 'No external UI in this test'}
function Get-WingEffectiveApp([string]$ext){
  if($ext -in '.md','.markdown'){return $IeumExe}
  if($ext -eq '.log'){return Join-Path $Root 'launchers\Wing Notepad.exe'}
  'other.exe'
}
$groups=@(Get-WingDefaultState $cfg)
Assert-Default (($groups.Count -eq 3) -and ($groups[0].Count -eq 36) -and $groups[1].Count -eq 2 -and $groups[2].Count -eq 3) '36 Office + 2 text + 3 media'
Assert-Default (($groups[1].Pending -join ',') -ceq '.txt' -and $groups[0].Pending -notcontains '.txt') 'TXT appears only under Notepad'
Assert-Default ($groups[0].Pending -notcontains '.md' -and $groups[0].Pending -notcontains '.markdown') 'correct Markdown associations disappear'
$split=@(Get-WingDefaultGroups $groups @('.docx','.hwp','.hwpx'))
Assert-Default ($split.Count -eq 4 -and $split[0].Uri -eq 'ms-settings:defaultapps?registeredAppMachine=IeumOffice' -and $split[0].Types.Count -eq 3) 'registered Office types use the machine page'
Assert-Default ($split[1].Uri -eq 'ms-settings:defaultapps' -and $split[1].Types -notcontains '.hwp') 'remaining types use Windows search'
Assert-Default ($split[2].Uri -eq 'ms-settings:defaultapps?registeredAppUser=Wing%20Notepad' -and $split[3].Uri -eq 'ms-settings:defaultapps?registeredAppUser=Wing%20Media%20Player') 'per-user links are escaped'
Assert-Default (@($split.Types|Sort-Object -Unique).Count -eq 38) 'distinct unresolved types'
Assert-Default ((Get-WingDefaultReport @{associations='0'}).Total -eq 0) 'disabled integration has no targets'
$off=@(Get-WingPreferredTypes @{associations='1';note='0'})
Assert-Default ($off.Count -eq 1 -and $off[0].Extensions -contains '.txt') 'disabled Notepad falls back to Office'
$expected=@{}
foreach($row in (Get-WingPreferredTypes $cfg)){foreach($ext in $row.Extensions){$expected[$ext]=$row.Executable}}
function Get-WingEffectiveApp([string]$ext){$expected[$ext]}
$done=Get-WingDefaultReport $cfg
Assert-Default ($done.Total -eq 41 -and !$done.Pending -and !$done.Groups.Count) 'all complete'
& {
  function New-WingDefaultReview {throw 'unexpected setup dialog'}
  Show-WingDefaultReview $cfg -FirstRun
  Show-WingDefaultReview @{associations='0'} -FirstRun
}
if($IsWindows){
  # Construct and rebind controls off-screen without a message loop or any user input.
  $view=New-WingDefaultReview
  try{
    Set-WingDefaultReview $view ([pscustomobject]@{Total=41;Pending=38;Groups=$split})
    Assert-Default ($view.Rows[2].Types.Text -eq '.txt' -and $view.Rows[2].Button.Tag -eq $split[2].Uri -and $view.Summary.Text -match '38') 'Notepad row and pending count'
    Set-WingDefaultReview $view $done
    Assert-Default (!$view.AutoButton.Enabled) 'no action enabled when all defaults match'
    Assert-Default (!$view.Rows[2].Button.Tag -and $view.Summary.Text -match '41') 'live refresh clears old actions'
  }finally{$view.Form.Dispose()}
}
# Never change real ProgIDs or extension choices in tests.
& {
  $fixture="HKCU:\Software\AchmageWingTest-$([guid]::NewGuid().ToString('N'))"
  $Root=Join-Path $project ('out\defaults-'+[guid]::NewGuid().ToString('N'))
  $note=Join-Path $Root 'launchers\Wing Notepad.exe'
  function Get-WingTextClassRoot {$fixture}
  function Test-WingTextClassPresent {$otherInstall}
  function Get-Choice($ext){$selected[$ext]}
  $otherInstall=$false;$selected=@{}
  Write-WingText $note 'test fixture'
  try{
    Sync-WingTextClass $cfg
    Assert-Default (!(Test-Path $fixture)) 'no previous WinRust default'
    $selected['.txt']='WinRustText'
    $otherInstall=$true
    Sync-WingTextClass $cfg
    Assert-Default (!(Test-Path $fixture)) 'leave registered WinRust alone'
    $otherInstall=$false
    $selected['.md']='WinRustText'
    Sync-WingTextClass $cfg
    Assert-Default (!(Test-Path $fixture)) 'do not redirect Markdown'
    $selected['.md']='IeumOffice.MarkdownDocument'
    Sync-WingTextClass $cfg
    Sync-WingTextClass $cfg
    $open="$fixture\shell\open\command"
    Assert-Default ((Get-Item $open).GetValue('') -ceq (Get-WingOpenCommand 'note')) 'restore missing WinRust command once'
    Sync-WingTextClass @{}
    Assert-Default (!(Test-Path $fixture)) 'remove owned registration'
    Sync-WingTextClass $cfg
    Set-Item -LiteralPath $open -Value 'Changed by user'
    Sync-WingTextClass @{}
    Assert-Default ((Get-Item $open).GetValue('') -ceq 'Changed by user') 'keep new owner'
  }finally{
    if($fixture -match '^HKCU:\\Software\\AchmageWingTest-[a-f0-9]{32}$' -and (Test-Path $fixture)){
      Remove-Item -LiteralPath $fixture -Recurse
    }
    [IO.File]::Delete($note)
    [IO.Directory]::Delete((Split-Path $note -Parent))
    [IO.Directory]::Delete($Root)
  }
}
# Exercise the first-run and return callbacks without presenting a window.
& {
  $script:opened=0
  function Invoke-WingDefaultAutomation($config){$script:opened++}
  $script:refreshed=0
  $script:disposed=0
  function New-WingDefaultReview {
    $form=[pscustomobject]@{Shown=$null;Activated=$null}
    $form|Add-Member ScriptMethod add_Shown {param($handler) $this.Shown=$handler}
    $form|Add-Member ScriptMethod add_Activated {param($handler) $this.Activated=$handler}
    $form|Add-Member ScriptMethod ShowDialog {& $this.Shown; & $this.Activated}
    $form|Add-Member ScriptMethod Dispose {$script:disposed++}
    $button=[pscustomobject]@{}
    $button|Add-Member ScriptMethod add_Click {param($handler)}
    [pscustomobject]@{Form=$form;Rows=@([pscustomobject]@{Button=$button});Recheck=$button}
  }
  function Read-Options {$cfg}
  function Set-WingDefaultReview($view,$report){$script:refreshed++}
  function Get-WingDefaultReport($cfg){[pscustomobject]@{Pending=1}}
  Show-WingDefaultReview $cfg -FirstRun -AutoDefaults
  Assert-Default ($script:opened -eq 1 -and $script:refreshed -eq 2 -and $script:disposed -eq 1) 'honor automatic setup once and recheck on return'
  Show-WingDefaultReview $cfg
  Assert-Default ($script:opened -eq 1 -and $script:refreshed -eq 4 -and $script:disposed -eq 2) 'resuming keeps control in the review'
}
Assert-Default (Test-WingPickerCaption '.docx 파일의 기본 앱 선택' '.docx') 'Korean Windows dialog'
Assert-Default (Test-WingPickerCaption 'Select a default app for .wav files' '.wav') 'English Windows dialog'
Assert-Default (!(Test-WingPickerCaption '.docx 파일의 기본 앱 선택' '.doc')) 'reject a prefix match'
Assert-Default (!(Test-WingPickerCaption '.exe 열기' '.exe')) 'never accept an Open File dialog'
Assert-Default (Test-WingPickerName 'Wing Media Player, 신규' 'Wing Media Player') 'accept the Windows new app annotation'
Assert-Default (!(Test-WingPickerName 'IeumOffice Pro' 'IeumOffice')) 'reject similar app names'
Assert-Default (!(Test-WingPickerName 'IeumOffice, other' 'IeumOffice')) 'reject arbitrary suffixes'
Initialize-WingDefaultAutomation
& {
  $script:actions=[Collections.Generic.List[string]]::new()
  $script:bound=@{'.md'='ieum';'.log'='notepad'}
  $script:abort=$false
  function Initialize-WingDefaultAutomation {$script:actions.Add('init')}
  function Get-WingPreferredTypes($config){
    [pscustomobject]@{Tool='ieum';Extensions=@('.md','.json','.png');Executable='ieum'}
    [pscustomobject]@{Tool='note';Extensions=@('.txt','.log');Executable='notepad'}
    [pscustomobject]@{Tool='media';Extensions=@('.mp4');Executable='media'}
  }
  function Get-WingEffectiveApp($ext){$script:bound[$ext]}
  function Get-WingPickerTitle($tool,$ext){$tool}
  function Get-Scope {'test-'+$PID}
  function Open-WingDefaultPage {$script:actions.Add('settings')}
  function Test-Path([string]$LiteralPath,$PathType){return $true}
  function Open-WingSearchedType($ext){$script:actions.Add("search $ext")}
  function Set-WingPickerSelection($ext,$title){
    if($script:abort){throw 'test focus loss'}
    $script:actions.Add("choose $ext $title")
  }
  function Confirm-WingSelection($ext,$exe){$script:bound[$ext]=$exe}
  Invoke-WingDefaultAutomation $cfg
  Assert-Default (($script:actions -join ',') -eq 'init,settings,search .json,choose .json ieum,search .png,choose .png ieum,search .txt,choose .txt note,search .mp4,choose .mp4 media') 'one Settings session, only missing types'
  $script:actions.Clear()
  Invoke-WingDefaultAutomation $cfg
  Assert-Default (!$script:actions.Count) 'no window for completed defaults'
  $script:bound.Remove('.png');$script:bound.Remove('.mp4');$script:abort=$true
  try{Invoke-WingDefaultAutomation $cfg;throw 'expected stop'}catch{if($_.Exception.Message -ne 'test focus loss'){throw}}
  Assert-Default (($script:actions -join ',') -eq 'init,settings,search .png') 'stop immediately on focus loss'
  $script:actions.Clear();$script:abort=$false
  Invoke-WingDefaultAutomation $cfg
  Assert-Default ($script:bound['.png'] -eq 'ieum' -and $script:bound['.mp4'] -eq 'media') 'resume only outstanding choices'
  function Test-WingModernDefaultPage {return $false}
  function Open-Wing10Types {$script:actions.Add('win10')}
  function Get-Wing10List {
    $list=[pscustomobject]@{Name='types'}
    $list|Add-Member ScriptMethod TryGetCurrentPattern {param($pattern,$outValue) return $false}
    $list
  }
  function Get-WingControls($root,$type){
    if($type -eq 'ListItem'){
      foreach($t in '.txtx','.md','.txt, Text document','.mp4','.mp4'){
        [pscustomobject]@{Current=@{Name=$t;IsOffscreen=$false}}
      }
    }
  }
  function Get-Wing10RowButton($list,$ext){$ext}
  function Set-Wing10Choice($button,$entry){
    if($button -ne $entry.Extension){throw 'wrong row'}
    $script:actions.Add("win10 $button")
    Confirm-WingSelection $button $entry.Expected
  }
  $script:bound.Remove('.mp4');$script:bound.Remove('.txt');$script:actions.Clear()
  Invoke-WingDefaultAutomation $cfg
  Assert-Default (($script:actions -join ',') -eq 'init,win10,win10 .txt,win10 .mp4') 'Win10 skips similar names, completed rows and duplicates'
  $script:actions.Clear()
  Invoke-WingDefaultAutomation $cfg
  Assert-Default (!$script:actions.Count) 'Win10 does not reopen Settings when complete'
  $script:bound.Remove('.png')
  try{Invoke-WingDefaultAutomation $cfg;throw 'expected pending row'}catch{if($_.Exception.Message -notmatch 'require confirmation'){throw}}
  Assert-Default (!$script:bound.ContainsKey('.png')) 'Win10 leaves absent types pending'
}
Write-Output "Passed $script:verified Windows default review checks"
