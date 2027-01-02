$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
. "$project\installer\wing.ps1" features | Out-Null
$KO=$false
$cfg=@{associations='1';note='1';media='1';photo='1'}
$IeumExe=(Get-Process -Id $PID).Path
$script:verified=0
function Assert-Default($ok,$label){if(!$ok){throw "FAILED $label"}; $script:verified++}
& {
  function Get-ItemPropertyValue { $script:testBuild }
  foreach($n in @(17134,17763,19041,19044,19045,22000,22631,26100)){
    $script:testBuild=$n
    $expected=if($n -ge 22000){'settings'}elseif($n -ge 17763){'chooser'}else{$null}
    Assert-Default ((Get-WingDefaultMethod) -eq $expected) "build $n"
  }
}
& {
  # The registry drive of PowerShell goes through every neighbour of a missing key. The window took 10 seconds to open.
  $root='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts'
  $clock=[Diagnostics.Stopwatch]::StartNew()
  $found=@{};foreach($ext in @($FileTypes.Values|ForEach-Object {$_})+'.wing-missing'){$found[$ext]=Get-Choice $ext}
  Assert-Default ($clock.Elapsed.TotalSeconds -lt 2) "the choices of all types are read at once, took $($clock.Elapsed.TotalSeconds) s"
  Assert-Default ($null -eq $found['.wing-missing']) 'a type without a choice'
  foreach($ext in '.txt','.jpg','.mp4'){
    $item=Get-ItemProperty -LiteralPath "$root\$ext\UserChoiceLatest\ProgId" -ErrorAction SilentlyContinue
    if(!$item.ProgId){$item=Get-ItemProperty -LiteralPath "$root\$ext\UserChoice" -ErrorAction SilentlyContinue}
    Assert-Default ($found[$ext] -eq $item.ProgId) "the choice of $ext"
  }
}
# The app of the test host stands in for IeumOffice. Neither its version nor choices on this PC count.
function Get-WingOfficeVersion {[version]'0.14.4'}
function Get-Choice([string]$ext){$script:choice[$ext]}
$script:choice=@{}
& {
  function Get-WingDefaultMethod {'chooser'}
  $manual=@(Get-WingDefaultGroups @([pscustomobject]@{Tool='ieum';Pending=@('.md','.docx')}) @('.docx'))
  Assert-Default ($manual.Count -eq 1 -and $manual[0].Uri -eq 'ms-settings:defaultapps' -and $manual[0].Types.Count -eq 2) 'Windows 10 has no page for one app'
  $IeumExe="$env:LOCALAPPDATA\Programs\IeumOffice\IeumOffice.exe"
  function Get-WingDefaultMethod {'settings'}
  $own=@(Get-WingDefaultGroups @([pscustomobject]@{Tool='ieum';Pending=@('.docx')}) @('.docx'))
  Assert-Default ($own[0].Uri -eq 'ms-settings:defaultapps?registeredAppUser=IeumOffice') 'an IeumOffice for one user has its page there'
}
& {
  # An older IeumOffice opens only what it registered, for all users or for this one.
  function Get-WingOfficeVersion {[version]'0.14.3'}
  function Get-Item([string]$LiteralPath,[string]$ErrorAction){
    if($LiteralPath -ne 'HKCU:\Software\IeumOffice\Capabilities\FileAssociations'){return}
    $entry=[pscustomobject]@{};$entry|Add-Member ScriptMethod GetValueNames { @('.docx','.hwp','.unknown') };$entry
  }
  Assert-Default (((Get-WingOfficeTypes|Sort-Object) -join ',') -ceq '.docx,.hwp') 'types that the installed IeumOffice cannot open are left alone'
  $rest=@(Get-WingPreferredTypes $cfg)
  Assert-Default ($rest[1].Extensions -contains '.md' -and $rest[1].Extensions -contains '.txt' -and $rest[2].Extensions -contains '.png') 'Notepad and PhotoView take those over'
}
# Exercise the Windows 11 fixtures on either test host.
function Get-WingDefaultMethod {'settings'}
# All OS-level lookups below are fixtures. Never open Settings or mutate a choice.
function Start-Process {throw 'No external UI in this test'}
function Get-WingEffectiveApp([string]$ext){
  if($ext -in '.md','.markdown'){return $IeumExe}
  if($ext -in '.log','.ini','.cfg'){return Join-Path $Root 'launchers\Wing Notepad.exe'}
  'other.exe'
}
$groups=@(Get-WingDefaultState $cfg)
Assert-Default ((($groups|ForEach-Object {$_.Tool+$_.Count}) -join ' ') -ceq 'ieum36 note4 photo3 media13') 'every type has one app'
Assert-Default (($groups[1].Pending -join ',') -ceq '.txt' -and $groups[0].Pending -notcontains '.txt') 'TXT appears only under Notepad'
Assert-Default ($groups[0].Pending -notcontains '.md' -and $groups[0].Pending -notcontains '.markdown') 'correct Markdown associations disappear'
$split=@(Get-WingDefaultGroups $groups @('.docx','.hwp','.hwpx'))
Assert-Default ($split.Count -eq 5 -and $split[0].Uri -eq 'ms-settings:defaultapps?registeredAppMachine=IeumOffice' -and $split[0].Types.Count -eq 3) 'registered Office types use the machine page'
Assert-Default ($split[1].Uri -eq 'ms-settings:defaultapps' -and $split[1].Types -notcontains '.hwp') 'remaining types use Windows search'
Assert-Default ($split[2].Uri -eq 'ms-settings:defaultapps?registeredAppUser=Wing%20Notepad' -and $split[4].Uri -eq 'ms-settings:defaultapps?registeredAppUser=Wing%20Media%20Player') 'per-user links are escaped'
Assert-Default (@($split.Types|Sort-Object -Unique).Count -eq 51) 'distinct unresolved types'
Assert-Default ((Get-WingDefaultReport @{associations='0'}).Total -eq 0) 'disabled integration has no targets'
$off=@(Get-WingPreferredTypes @{associations='1';note='0'})
Assert-Default ($off.Count -eq 1 -and $off[0].Extensions -contains '.txt') 'disabled Notepad falls back to Office'
$expected=@{}
foreach($row in (Get-WingPreferredTypes $cfg)){foreach($ext in $row.Extensions){$expected[$ext]=$row.Executable}}
function Get-WingEffectiveApp([string]$ext){$expected[$ext]}
$done=Get-WingDefaultReport $cfg
Assert-Default ($done.Total -eq 56 -and !$done.Pending -and !$done.Groups.Count) 'all complete'
& {
  function New-WingDefaultReview {throw 'unexpected setup dialog'}
  Show-WingDefaultReview $cfg -FirstRun
  Show-WingDefaultReview @{associations='0'} -FirstRun
}
if($env:OS -eq 'Windows_NT'){
  # Construct and rebind controls off-screen without a message loop or any user input.
  $view=New-WingDefaultReview
  try{
    Set-WingDefaultReview $view ([pscustomobject]@{Total=56;Pending=51;Groups=$split})
    Assert-Default ($view.Rows[2].Types.Text -eq '.txt' -and $view.Rows[2].Button.Tag -eq $split[2].Uri -and $view.Summary.Text -match '51') 'Notepad row and pending count'
    Set-WingDefaultReview $view $done
    Assert-Default (!$view.AutoButton.Enabled) 'no action enabled when all defaults match'
    Assert-Default (!$view.Rows[2].Button.Tag -and $view.Summary.Text -match '56') 'live refresh clears old actions'
    Assert-Default ($view.Rows.Count -ge @($split).Count) 'a row for every group'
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
# Exercise the buttons and return callbacks without presenting a window.
& {
  $script:opened=0
  function Invoke-WingDefaultAutomation($config){$script:opened++}
  $script:refreshed=0
  $script:disposed=0
  function New-WingDefaultReview {
    $form=[pscustomobject]@{Shown=$null;Activated=$null}
    $form|Add-Member ScriptMethod add_Shown {param($handler) $this.Shown=$handler}
    $form|Add-Member ScriptMethod add_Activated {param($handler) $this.Activated=$handler}
    $form|Add-Member ScriptMethod ShowDialog {& $this.Shown; & $this.Activated;if($script:answers.Count){$script:answers.Dequeue()}else{'Cancel'}}
    $form|Add-Member ScriptMethod Dispose {$script:disposed++}
    $button=[pscustomobject]@{}
    $button|Add-Member ScriptMethod add_Click {param($handler)}
    [pscustomobject]@{Form=$form;Rows=@([pscustomobject]@{Button=$button});Recheck=$button}
  }
  function Read-Options {$cfg}
  function Set-WingDefaultReview($view,$report){$script:refreshed++}
  function Get-WingDefaultReport($cfg){[pscustomobject]@{Pending=1}}
  $script:answers=[Collections.Generic.Queue[string]]::new()
  Show-WingDefaultReview $cfg -FirstRun
  Assert-Default ($script:opened -eq 0 -and $script:refreshed -eq 2 -and $script:disposed -eq 1) 'nothing changes without the button, and a return rechecks'
  $script:answers.Enqueue('Retry')
  Show-WingDefaultReview $cfg
  Assert-Default ($script:opened -eq 1 -and $script:refreshed -eq 6 -and $script:disposed -eq 3) 'the button connects the rest and shows the result'
}
Assert-Default (Test-WingPickerCaption '.docx 파일의 기본 앱 선택' '.docx') 'Korean Windows dialog'
Assert-Default (Test-WingPickerCaption 'Select a default app for .wav files' '.wav') 'English Windows dialog'
Assert-Default (!(Test-WingPickerCaption '.docx 파일의 기본 앱 선택' '.doc')) 'reject a prefix match'
Assert-Default (!(Test-WingPickerCaption '.exe 열기' '.exe')) 'never accept an Open File dialog'
Assert-Default (Test-WingPickerName 'Wing Media Player, 신규' 'Wing Media Player') 'accept the Windows new app annotation'
Assert-Default (!(Test-WingPickerName 'IeumOffice Pro' 'IeumOffice')) 'reject similar app names'
Assert-Default (!(Test-WingPickerName 'IeumOffice, other' 'IeumOffice')) 'reject arbitrary suffixes'
& {
  function Get-WingEffectiveId($ext){'New.Editor'}
  function Get-WingAppName($id){'Editor'}
  function Get-WingAssociation($id,$kind){if($id -eq 'Old.Editor'){'C:\Old\editor.exe'}else{$active}}
  $entry=@{Extension='.txt';Id='Old.Editor'}
  $active='C:\New\editor.exe'
  Assert-Default (!(Test-WingDefault $entry)) 'the same display name can be another editor'
  $active='C:\Old\editor.exe'
  Assert-Default (Test-WingDefault $entry) 'an alternate id for the same editor is accepted'
  $active=''
  Assert-Default (!(Test-WingDefault $entry)) 'an unknown program is not a confirmed restore'
}
Initialize-WingDefaultAutomation
# The packaged Photos handler may have a ProgID in the file-type list only.
& {
  $id='AppX'+('a'*32)
  $entry=@{Extension='.png';Id=$id}
  $old=[pscustomobject]@{Id=$id;Name='사진'}
  $other=[pscustomobject]@{Id='AppX'+('b'*32);Name='그림판'}
  function Get-WingAppName($id){$direct}
  function Get-WingRegisteredApps($ext){if($ext -ne '.png'){throw 'unexpected lookup'};$registered}
  $registered=@($other,$old)
  $direct='Registered directly'
  Assert-Default ((Get-WingEntryTitle $entry) -ceq $direct) 'prefer the direct ProgID name'
  $direct=''
  Assert-Default ((Get-WingEntryTitle $entry) -ceq '사진') 'use the exact packaged handler of that type'
  Assert-Default (!(Get-WingRegisteredTitle '.png' 'Bad.Id')) 'no lookup for an arbitrary id'
  Assert-Default (!(Get-WingRegisteredTitle '.png\extra' $id)) 'no lookup for an invalid extension'
  $registered=@($other)
  Assert-Default (!(Get-WingRegisteredTitle '.png' $id)) 'the earlier package disappeared'
  $registered=@($old,$old)
  Assert-Default (!(Get-WingRegisteredTitle '.png' $id)) 'reject duplicate ids'
  $registered=@($old,[pscustomobject]@{Id='Other';Name='사진'})
  Assert-Default (!(Get-WingRegisteredTitle '.png' $id)) 'reject duplicate labels'
  $registered=@([pscustomobject]@{Id=$id;Name=' '})
  Assert-Default (!(Get-WingRegisteredTitle '.png' $id)) 'reject an unnamed handler'
  $registered=@($old)
  function Get-WingDefaultMethod {'chooser'}
  $failed=$false
  try{$null=Get-WingEntryTitle $entry}catch{$failed=$_.Exception.Message -like 'Earlier app is gone*'}
  Assert-Default $failed 'leave the Windows 10 chooser unchanged'
}
# The file type row remains on Windows 11 builds that no longer expose a heading.
& {
  function Get-WingControl($parent,$id){if($id -in $parent){$id}}
  function Get-WingControls($parent,$type){if($type -eq 'Edit'){$edits}}
  $heading='SettingsGroupDefaultAppsSetAny_GroupTitleTextBlock'
  $empty='SystemSettings_DefaultApps_SetAnyDefaultChooseDefault_ButtonEntityItem'
  $current='SystemSettings_DefaultApps_SetAnyDefaultDefaultAssociation_ButtonEntityItem'
  $typeBox=[pscustomobject]@{Current=@{Name='파일 형식 또는 링크 형식 입력'}}
  $other=[pscustomobject]@{Current=@{Name='앱 검색'}}
  $edits=@($other,$typeBox)
  Assert-Default ((Get-WingExtensionEntry $heading) -eq $typeBox) 'old default apps heading'
  Assert-Default ((Get-WingExtensionEntry $empty) -eq $typeBox) 'Korean Windows 11 empty type row without a heading'
  Assert-Default ((Get-WingExtensionEntry $current) -eq $typeBox) 'the type row remains after a selection'
  Assert-Default (!(Get-WingExtensionEntry 'SystemSettings_DefaultApps_App_Machine_Windows Search_ButtonEntityItem')) 'not an individual app row'
  Assert-Default (!(Get-WingExtensionEntry $null)) 'no settings page in front'
  $edits=@($other)
  Assert-Default (!(Get-WingExtensionEntry $empty)) 'app search is not the file type search'
  $edits=@($typeBox,$typeBox)
  Assert-Default (!(Get-WingExtensionEntry $current)) 'ambiguous type input'
  $edits=@([pscustomobject]@{Current=@{Name='Enter a file type or link type'}})
  Assert-Default ([bool](Get-WingExtensionEntry $current)) 'English Windows 11 type row'
}
& {
  $row=[pscustomobject]@{Current=@{Name='.txt, 메모장, 텍스트 문서'}}
  $button=[pscustomobject]@{Current=@{Name=$row.Current.Name;AutomationId='EntityItemButton';IsEnabled=$true}}
  Assert-Default (Test-WingTypeButton $row $button '.txt') 'a Windows 11 button named after the full row'
  Assert-Default (!(Test-WingTypeButton $row $button '.tx')) 'a type prefix is never a match'
  $button.Current.Name='.txt, Other editor'
  Assert-Default (!(Test-WingTypeButton $row $button '.txt')) 'do not invoke another button for the same extension'
  $button.Current.Name='기본값 선택'
  Assert-Default (Test-WingTypeButton $row $button '.txt') 'choose a default on a Korean file type row'
  $button.Current.Name='Choose a default app'
  Assert-Default (Test-WingTypeButton $row $button '.txt') 'old Windows generic button'
  $button.Current.IsEnabled=$false
  Assert-Default (!(Test-WingTypeButton $row $button '.txt')) 'disabled'
  $button.Current.IsEnabled=$true
  $button.Current.AutomationId='AnotherButton'
  Assert-Default (!(Test-WingTypeButton $row $button '.txt')) 'unrelated control with the same caption'
  $button.Current.AutomationId='EntityItemButton'
  $row.Current.Name='.log, Notepad'
  Assert-Default (!(Test-WingTypeButton $row $button '.txt')) 'row changed after scrolling'
}
# After a type that failed, its own chooser closes and the list of types is in front again.
& {
  Add-Type -AssemblyName System.Windows.Forms
  $picker=[Windows.Forms.Form]::new();$handle=$picker.Handle
  function Start-Sleep {[Windows.Forms.Application]::DoEvents()}
  $script:reads=0;$script:switchWindow=$false
  function Get-WingForegroundHost($process,$class){
    if(!$picker.IsDisposed){
      $script:reads++
      if($script:switchWindow -and $script:reads -gt 1){[IntPtr]42}else{$handle}
    }
  }
  function Get-WingPicker {if(!$picker.IsDisposed){'chooser'}}
  function Get-WingControl($parent,$id){[pscustomobject]@{Current=[pscustomobject]@{Name=$caption}}}
  function Get-WingSettingsPage {if($picker.IsDisposed -and $settings){'page'}}
  function Get-WingExtensionEntry($page){$page}
  $settings=$true
  $caption='.mp3 파일의 기본 앱 선택'
  Assert-Default (!(Reset-WingDefaultPage '.mp4' $handle) -and !$picker.IsDisposed) 'a chooser for another type stays open'
  $caption='.mp4 파일의 기본 앱 선택'
  Assert-Default (!(Reset-WingDefaultPage '.mp4' $null) -and !$picker.IsDisposed) 'no chooser opened by Wing, no close'
  Assert-Default (!(Reset-WingDefaultPage '.mp4' ([IntPtr]42)) -and !$picker.IsDisposed) 'another chooser with the same title stays open'
  $script:reads=0;$script:switchWindow=$true
  Assert-Default (!(Reset-WingDefaultPage '.mp4' $handle) -and !$picker.IsDisposed) 'focus changed while the caption was checked'
  $script:switchWindow=$false
  Assert-Default ((Reset-WingDefaultPage '.mp4' $handle) -and $picker.IsDisposed) 'the chooser of the failed type closes'
  $settings=$false
  Assert-Default (!(Reset-WingDefaultPage '.mp4')) 'something else in front ends it'
}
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
  function Save-WingChoices($extensions){$script:noted+=@($extensions)}
  function Write-WingStep([string]$text){$script:steps+=$text}
  $script:noted=@();$script:steps=@();$script:choice=@{}
  function Set-WingPickerSelection($ext,$title){
    if($script:abort){throw 'test focus loss'}
    $script:actions.Add("choose $ext $title")
  }
  function Confirm-WingSelection($entry){$script:bound[$entry.Extension]=$entry.Expected}
  function Reset-WingDefaultPage($ext){$script:actions.Add("back $ext");!$script:abort}
  Invoke-WingDefaultAutomation $cfg
  Assert-Default (($script:actions -join ',') -eq 'init,settings,search .json,choose .json ieum,search .png,choose .png ieum,search .txt,choose .txt note,search .mp4,choose .mp4 media') 'one Settings session, only missing types'
  $script:actions.Clear()
  Invoke-WingDefaultAutomation $cfg
  Assert-Default (!$script:actions.Count) 'no window for completed defaults'
  $script:bound.Remove('.png');$script:bound.Remove('.mp4');$script:abort=$true
  try{Invoke-WingDefaultAutomation $cfg;throw 'expected stop'}catch{if($_.Exception.Message -ne '.png (test focus loss)'){throw}}
  Assert-Default (($script:actions -join ',') -eq 'init,settings,search .png,back .png') 'stop immediately on focus loss'
  $script:actions.Clear();$script:abort=$false
  Invoke-WingDefaultAutomation $cfg
  Assert-Default ($script:bound['.png'] -eq 'ieum' -and $script:bound['.mp4'] -eq 'media') 'resume only outstanding choices'
  Assert-Default (($script:noted -join ',') -eq '.json,.png,.txt,.mp4,.png,.mp4') 'Wing notes its own choices only'
  & {
    # A type that Settings does not list, and one whose app is not in its chooser.
    $script:bound=@{'.md'='ieum';'.log'='notepad'};$script:actions.Clear();$script:noted=@()
    function Open-WingSearchedType($ext){$script:actions.Add("search $ext");if($ext -eq '.json'){throw 'No exact match found for .json'}}
    function Set-WingPickerSelection($ext,$title){if($ext -eq '.txt'){throw 'Cannot uniquely identify note for .txt'};$script:actions.Add("choose $ext $title")}
    try{Invoke-WingDefaultAutomation $cfg;throw 'expected a report'}
    catch{if($_.Exception.Message -ne '.json (No exact match found for .json), .txt (Cannot uniquely identify note for .txt)'){throw}}
    Assert-Default (($script:actions -join ',') -eq 'init,settings,search .json,back .json,search .png,choose .png ieum,search .txt,back .txt,search .mp4,choose .mp4 media') 'one type that fails does not stop the rest on Windows 11 either'
    Assert-Default (($script:noted -join ',') -eq '.png,.mp4') 'only what was set is noted'
  }

  # The chooser of Windows 10: one window for each type, and one that fails does not stop the rest.
  function Get-WingDefaultMethod {'chooser'}
  function Open-WingDefaultPage {throw 'Settings has no use here'}
  function Start-Sleep {}
  function Select-WingChooserApp($ext,$title,$try){
    $script:actions.Add("$ext $title $try")
    if($script:refuse[$ext] -gt $try){if($ext -eq '.png'){throw 'closed by a click'}else{return}}
    $script:bound[$ext]=@{ieum='ieum';note='notepad';media='media'}[$title]
  }
  $script:bound=@{'.md'='ieum'};$script:actions.Clear();$script:noted=@()
  $script:refuse=@{'.png'=1;'.log'=2;'.mp4'=9}
  try{Invoke-WingDefaultAutomation $cfg;throw 'expected a report'}catch{if($_.Exception.Message -ne '.mp4 (Windows kept another app)'){throw}}
  Assert-Default (($script:actions -join ',') -eq 'init,.json ieum 0,.png ieum 0,.png ieum 1,.txt note 0,.log note 0,.log note 1,.log note 2,.mp4 media 0,.mp4 media 1,.mp4 media 2') 'three tries for each type, then the next type'
  Assert-Default (($script:noted -join ',') -eq '.json,.png,.txt,.log') 'a failed type is not noted'

  # Setup changes only what the user has not touched since before Wing.
  $script:receipt=@{'.md'='Old.Md';'.json'=$null;'.png'='Old.Png';'.txt'='Old.Txt';'.log'='Old.Log';'.mp4'='Old.Mp4'}
  $script:made=@{}
  function Read-WingReceipt($file){if($file -eq $ChoiceReceipt){return $script:made};$script:receipt}
  function Start-Process([string]$FilePath,$ArgumentList,$WindowStyle){$script:actions.Add("start $ArgumentList")}
  $script:refuse=@{};$script:bound=@{};$script:actions.Clear();$script:steps=@()
  $script:choice=@{'.md'='Old.Md';'.png'='New.Viewer';'.txt'='AchmageWing.note';'.log'='AchmagePDFCraft.Document';'.mp4'='Old.Mp4'}
  & {
    $Silent=$true
    Connect-WingDefaults $cfg
    Assert-Default (!$script:actions.Count -and $script:steps.Count -eq 1 -and $script:steps[0] -like '*4*') 'a silent setup opens no window and says what is left'
    $Silent=$false
    Connect-WingDefaults $cfg
    Assert-Default (($script:actions -join ',') -eq 'init,.md ieum 0,.json ieum 0,.txt note 0,.mp4 media 0') 'later choices of the user stay'
    $script:made=@{'.txt'='AchmageWing.note';'.md'='IeumOffice.md'}
    $script:choice['.txt']='Old.Txt'
    $script:bound=@{};$script:actions.Clear()
    Connect-WingDefaults $cfg
    Assert-Default (($script:actions -join ',') -eq 'init,.json ieum 0,.mp4 media 0') 'a return to the original editor stays on upgrade'
    $script:choice['.txt']='AchmageWing.note'
    $script:made=@{}
    $script:bound=@{};$script:refuse=@{'.md'=9};$script:actions.Clear()
    Connect-WingDefaults $cfg
    Assert-Default ($script:actions[-1] -eq 'start defaults' -and $script:bound['.mp4'] -eq 'media') 'a type that cannot be set never fails setup'
  }

  Assert-Default ((Test-WingAutoDefaults @{associations='1';defaults='auto'}) -and !(Test-WingAutoDefaults @{associations='1';defaults='ask'}) -and !(Test-WingAutoDefaults @{associations='0';defaults='auto'})) 'the stored answer counts'
  Assert-Default (Test-WingAutoDefaults @{associations='1'}) 'no answer from an earlier version on Windows 10'
  function Get-WingDefaultMethod {'settings'}
  $script:bound=@{}
  Assert-Default (!(Test-WingAutoDefaults @{associations='1'})) 'no earlier yes on Windows 11'
  $script:bound=@{'.txt'='notepad'}
  Assert-Default (Test-WingAutoDefaults @{associations='1'}) 'an earlier yes on Windows 11'
  $script:bound=@{'.md'='ieum';'.json'='ieum'}
  Assert-Default (!(Test-WingAutoDefaults @{associations='1'})) 'IeumOffice opens its own types without Wing, so that is no yes'
}
& "$PSScriptRoot\default-apps-setup.ps1"
Write-Output "Passed $script:verified Windows default review checks"
