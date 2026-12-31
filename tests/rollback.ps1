$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
$displayKeys=. "$project\installer\wing.ps1" features
$KO=$false
$sandbox=Join-Path $project ('out\rollback-'+[guid]::NewGuid().ToString('N'))
$HomeDir=Join-Path $sandbox 'Achmage\Wing'
$SettingsFile=Join-Path $HomeDir 'wing.ini'
$OriginalFile=Join-Path $HomeDir 'original.json'
$TypeReceipt=Join-Path $HomeDir 'default-apps-before.json'
$ChoiceReceipt=Join-Path $HomeDir 'default-apps-set.json'
$PathReceipt=Join-Path $HomeDir 'path-owner.json'
$Root=Join-Path $HomeDir 'payload'
$Aw=Join-Path $Root 'aw.exe'
$Bar=Join-Path $Root 'bar\smooth.exe'
$script:Run=@{}
$script:Choice=@{}
$script:PathValue=$null
$script:processes=@()
$script:tests=0
$script:unregistered=0
$script:Effective=@{}
$script:returned=@()
function Assert-Wing($ok,$label){if(!$ok){throw "FAILED $label"};$script:tests++;Write-Output "ok $label"}
function Sync-WingVicinae($choices){}
function Get-RunValue($name){$script:Run[$name]}
function Get-Scope {'wing-test-'+[IO.Path]::GetFileName($sandbox)}
function Set-RunValue($name,$value){$script:Run[$name]=$value}
function Get-Choice($ext){$script:Choice[$ext]}
function Get-WingEffectiveId($ext){$script:Effective[$ext]}
function Get-WingAppName($id){$id}
function Get-WingOfficeVersion {[version]'0.14.4'}
function Set-WingDefaults($entries){
  if(!$script:unregistered){throw 'Types return by themselves once Wing is unregistered. Do that first'}
  $script:returned+=@($entries)
}
function Start-Sleep {}
function Get-UserPath {$script:PathValue}
function Set-UserPath($value){$script:PathValue=$value}
function Get-Inventory {$script:processes}
function Get-Process {return}
function Own-Process {return $false}
function Start-Process {throw 'Real launches forbidden in rollback tests'}
function Get-Service {return}
function Sync-WingMachine([bool]$Maintenance,[bool]$Argus){
  if($Maintenance -or $Argus){throw 'Uninstall must only release owned registrations'}
}
function Unregister-Apps($keep){$script:unregistered++}
function Register-Apps($cfg){throw 'Unexpected registration'}
function Start-Session($c){
  Save-Original
  Set-RunValue 'Smooth' ''
  Set-RunValue 'AchmageWing' ('"'+$Aw+'" start')
  throw 'Simulated startup error'
}
$env:SMOOTH_HOME=Join-Path $HomeDir 'smooth'
[void][IO.Directory]::CreateDirectory($env:SMOOTH_HOME)
Assert-Wing ($displayKeys.Count -eq 24) '24 selectable features'
$allOn=Convert-WingSelection ('1'*24) 'stacked'
Assert-Wing ($allOn.name_index -eq '1' -and $allOn.wheel -eq '1' -and $allOn.login -eq '1') 'Smooth sends the shared catalog in order'
$single=Convert-WingSelection ('1'*24) 'single'
Assert-Wing ($single.wheel -eq '0' -and $single.vertical -eq '0' -and $single.horizontal -eq '1') 'stacked-only shortcuts disabled on a single screen'
$bits=('1'*24).Remove(9,1).Insert(9,'0')
$noFiles=Convert-WingSelection $bits 'side'
Assert-Wing ($noFiles.files -eq '0' -and $noFiles.name_index -eq '0' -and $noFiles.key_files -eq '0') 'child switches follow the file manager'
$invalid=$false
try{Convert-WingSelection ('1'*23+';') 'stacked'}catch{$invalid=$true}
Assert-Wing $invalid 'reject invalid settings before desktop changes'
$script:Run.Smooth='"C:\Existing App\smooth.exe" --tray'
$original=$script:Run.Smooth
Save-Original
Assert-Wing ([IO.File]::ReadAllText($OriginalFile) -notmatch '\{\}') 'no earlier taskbar is saved as null'
$script:Run.Smooth=''
$script:Run.AchmageWing='"'+$Aw+'" start'
Stop-Session $false $true
Assert-Wing ($script:Run.Smooth -ceq $original -and !$script:Run.AchmageWing) 'startup restored'
Assert-Wing (!(Test-Path $OriginalFile)) 'receipt retired after success'
Save-Original
$script:Run.Smooth='Changed later'
$script:Run.AchmageWing='A different command'
Stop-Session $false $true
Assert-Wing ($script:Run.Smooth -eq 'Changed later' -and $script:Run.AchmageWing -eq 'A different command') 'preserve later startup edits'
$foreign=$false
try{Save-Original}catch{$foreign=$_.Exception.Message -like 'An existing Wing registration*'}
Assert-Wing ($foreign -and !(Test-Path $OriginalFile)) 'a startup entry of someone else is not replaced'
foreach($own in ('"'+$Aw+'" start'),('"'+$Bar+'" --wing start')){
  $script:Run.AchmageWing=$own
  Save-Original
  Assert-Wing (Test-Path $OriginalFile) 'an interrupted setup does not block the next one'
  Stop-Session $false $true
  Assert-Wing (!$script:Run.AchmageWing) 'the left-over startup entry is gone'
}
# One record that cannot be put back must not keep the taskbar, the windows and the rest from coming back.
& {
  $script:order=@()
  function Undo-WingFolders {$script:order+='folders';throw 'Folder record broken'}
  function Sync-WingVicinae($choices){$script:order+='vicinae'}
  function Sync-WingShellRoutes($enable){$script:order+='shell'}
  function Restore-WingMaintenance {$script:order+='search'}
  function Stop-Bar($file){$script:order+='bar'}
  function Restore-Previous($old){$script:order+='previous'}
  function Start-Process([string]$FilePath,$ArgumentList,[switch]$Wait){$script:order+='taskbar '+$ArgumentList}
  $script:Run.Smooth='';$script:Run.AchmageWing=''
  Save-Original
  $script:Run.AchmageWing='"'+$Aw+'" start'
  $said=''
  try{Stop-Session $false $true}catch{$said=$_.Exception.Message}
  Assert-Wing ($said -eq 'Folder record broken') 'a part that was not put back is reported'
  Assert-Wing (!$script:Run.AchmageWing -and $script:order -contains 'vicinae' -and $script:order -contains 'bar' -and $script:order -contains 'previous') ('switching off goes on after a broken record: '+($script:order -join ', '))
  Assert-Wing (Test-Path $OriginalFile) 'the record of the earlier desktop stays for the next try'
  $script:order=@();$said=''
  Write-WingText $OriginalFile 'not json'
  Write-WingText $Bar 'fixture'
  function Stop-WingGuard {throw 'Guard still stopping'}
  try{Stop-Session $true $false}catch{$said=$_.Exception.Message}
  [IO.File]::Delete($Bar);[IO.File]::Delete($OriginalFile)
  foreach($folder in "$Root\bar",$Root){[IO.Directory]::Delete($folder)}
  Assert-Wing ($script:order -contains 'taskbar --restore' -and [array]::IndexOf($script:order,'taskbar --restore') -lt [array]::IndexOf($script:order,'folders')) ('rescue brings the taskbar back first: '+($script:order -join ', '))
  Assert-Wing ($said -match 'Guard still stopping' -and $said -match 'Folder record broken') 'rescue reports everything that failed'
}
# Off and on again comes back to the same state. What the last start reported ends with it.
$pending=Join-Path $HomeDir 'search-pending'
$lastReport=Join-Path $HomeDir 'session-report.json'
$script:Run.AchmageWing=''
foreach($kind in 'search-pending','search-owner.json'){
  & {
    if($kind -eq 'search-owner.json'){function Restore-WingMaintenance {[IO.File]::Delete((Join-Path $HomeDir 'search-owner.json'))}}
    Save-Original
    Write-WingText (Join-Path $HomeDir $kind) '1'
    Write-WingText $lastReport '{"folders":"ready"}'
    Stop-Session $false $true
    Assert-Wing ([IO.File]::Exists($pending) -and ![IO.File]::Exists((Join-Path $HomeDir 'search-owner.json'))) "the next start replaces Windows Search again: $kind"
    Assert-Wing (![IO.File]::Exists($lastReport)) 'the report of a session that was switched off is gone'
    [IO.File]::Delete($pending)
  }
}
Save-Original
Stop-Session $false $true
Assert-Wing (![IO.File]::Exists($pending)) 'Windows Search stays when Wing had not replaced it'
Save-Original
Write-WingText $lastReport '{"folders":"ready"}'
Stop-Session $false $false
Assert-Wing ([IO.File]::Exists($lastReport)) 'an update keeps the report'
& {
  $script:order=@()
  function Sync-WingShellRoutes($enable){$script:order+="shell $enable"}
  function Restore-WingMaintenance {throw 'Only the last step of setup changes the search'}
  function Stop-WingGuard {$script:order+='stop'}
  Write-WingText (Join-Path $HomeDir 'search-owner.json') '{"active":true}'
  Undo-WingUpgrade
  Assert-Wing (($script:order -join ',') -eq 'shell False,stop' -and [IO.File]::Exists((Join-Path $HomeDir 'search-owner.json'))) 'an update that goes back leaves the search as it was'
  [IO.File]::Delete((Join-Path $HomeDir 'search-owner.json'))
}
[IO.File]::Delete($lastReport);[IO.File]::Delete($OriginalFile)
$script:Run.AchmageWing=''
$script:PathValue='%USERPROFILE%\bin;D:\Local'
$before=$script:PathValue
Add-WingPath
Add-WingPath
Assert-Wing ($script:PathValue -ceq ($before+';'+$Root)) 'append once, retain variable references'
Remove-WingPath
Assert-Wing ($script:PathValue -ceq $before) 'exact PATH rollback'
Add-WingPath
$script:PathValue+=';E:\Added'
Remove-WingPath
Assert-Wing ($script:PathValue -ceq ($before+';E:\Added')) 'preserve PATH additions'
$script:PathValue=$Root
Add-WingPath
Remove-WingPath
Assert-Wing ($script:PathValue -ceq $Root) 'leave pre-existing PATH alone'
$script:PathValue=$before
$script:Choice['.txt']='Old.Editor'
$IeumExe=Join-Path $HomeDir 'Program Files\IeumOffice\IeumOffice.exe'
Save-Choices
Assert-Wing (!(Test-WingFileTool @{associations='1'} 'ieum')) 'optional office handler stays off without the app'
$script:Choice['.txt']='Later.Name'
$script:Choice['.docx']='Word.Document.12'
$script:Choice['.pdf']='AchmageWing.ieum'
$script:Effective['.hwp']='Hwp.Document.130'
Write-WingText $IeumExe 'fixture'
Save-Choices
$both=Get-Content $TypeReceipt -Raw|ConvertFrom-WingJson
Assert-Wing ($both.Count -eq 56 -and $both['.txt'] -ceq 'Old.Editor' -and $both['.docx'] -ceq 'Word.Document.12') 'add 29 new types without replacing 27 earlier defaults'
Assert-Wing ($both['.hwp'] -ceq 'Hwp.Document.130') 'without a choice of the user, note the app that Windows opens'
Assert-Wing ($both.Contains('.pdf') -and !$both['.pdf']) 'Wing itself is never the earlier app'
Assert-Wing ([IO.File]::ReadAllText($TypeReceipt) -notmatch '\{\}') 'a type without an earlier app is saved as null'
$script:Choice.Remove('.pdf')
Assert-Wing ((Get-WingOpenCommand 'ieum') -ceq ('"'+$IeumExe+'" "%1"')) 'quote the fixed office executable and file argument'
Assert-Wing ((Test-WingFileTool @{associations='1'} 'ieum') -and !(Test-WingFileTool @{associations='0'} 'ieum')) 'office follows the association toggle'
$preferred=@(Get-WingPreferredTypes @{associations='1';note='1';photo='1';media='1'})
Assert-Wing (($preferred.Tool -join ',') -ceq 'ieum,note,photo,media' -and $preferred[0].Extensions.Count -eq 36 -and $preferred[0].Extensions -contains '.md' -and $preferred[0].Extensions -contains '.markdown' -and $preferred[0].Extensions -notcontains '.txt') 'documents and Markdown prefer IeumOffice'
Assert-Wing (($preferred[1].Extensions -join ',') -ceq '.txt,.log,.ini,.cfg' -and ($preferred[2].Extensions -join ',') -ceq '.jfif,.tif,.tiff' -and $preferred[3].Extensions.Count -eq 13) 'one preferred handler per file type'
$alone=@(Get-WingPreferredTypes @{associations='1';note='1';photo='1';media='1';wm='1'}|Where-Object Tool -ne 'ieum')
Assert-Wing (@($preferred.Extensions).Count -eq @($preferred.Extensions|Sort-Object -Unique).Count -and $alone.Count -eq 3) 'no type has two preferred handlers'
& {
  # Isolate HKCR and pre-existing implicit choices from the real Windows account.
  $nativeCommand=Get-WingOpenCommand 'ieum'
  function Get-Item([string]$LiteralPath,[string]$ErrorAction){
    $entry=[pscustomobject]@{}
    if($LiteralPath -eq 'Registry::HKEY_CLASSES_ROOT\.tsv\OpenWithProgids'){
      $entry|Add-Member ScriptMethod GetValueNames { @('Other.Product','IeumOffice.TSVDocument') }
    }elseif($LiteralPath -eq 'Registry::HKEY_CLASSES_ROOT\IeumOffice.TSVDocument\shell\open\command'){
      $entry|Add-Member ScriptMethod GetValue { param($name) $nativeCommand }
    }elseif($LiteralPath -eq 'HKCU:\Software\Classes\.dot'){
      $entry|Add-Member ScriptMethod GetValue { param($name) 'Word.Template.8' }
    }else{return}
    $entry
  }
  $typeId=Get-WingTypeId 'ieum' '.tsv'
  Assert-Wing ($typeId -ceq 'IeumOffice.TSVDocument' -and !(Test-WingOfferHandler 'ieum' '.tsv' $typeId)) 'reuse the native registration without duplicating Open With'
  $nativeCommand='"C:\AnotherApp\app.exe" "%1"'
  Assert-Wing ((Get-WingTypeId 'ieum' '.tsv') -ceq 'AchmageWing.ieum') 'reject a mismatched native handler'
  Assert-Wing (!(Test-WingOfferHandler 'ieum' '.dot' 'AchmageWing.ieum')) 'preserve an implicit template handler'
  Assert-Wing (Test-WingOfferHandler 'ieum' '.twd' 'AchmageWing.ieum') 'offer office for a format without a handler'
}
$script:Choice['.docx']='AchmageWing.ieum'
$own=@(Get-WingOwnChoices)
Assert-Wing ($own.Count -eq 1 -and $own[0].Extension -eq '.docx' -and $own[0].Id -ceq 'Word.Document.12') 'the app before the office handler is known'
Assert-Wing (@(Get-WingOwnChoices @{associations='1'}).Count -eq 0) 'keep the office handler while enabled'
$script:Choice['.docx']='Changed.By.User'
$script:Choice['.txt']='AchmageWing.note'
$script:Choice['.png']='New.Viewer'
$own=@(Get-WingOwnChoices)
Assert-Wing ($own.Count -eq 1 -and $own[0].Extension -eq '.txt' -and $own[0].Id -ceq 'Old.Editor') 'only types that still open in Wing return'
Assert-Wing (@(Get-WingOwnChoices @{associations='1';note='1'}).Count -eq 0) 'unchanged active defaults remain usable'
$script:Choice['.hwp']='IeumOffice.HWPDocument'
Assert-Wing (@(Get-WingOwnChoices|Where-Object Extension -eq '.hwp').Count -eq 0) 'IeumOffice picked by the user stays'
Save-WingChoices '.hwp'
Assert-Wing (@(Get-WingOwnChoices|Where-Object {$_.Extension -eq '.hwp' -and $_.Id -ceq 'Hwp.Document.130'}).Count -eq 1) 'IeumOffice picked by Wing returns'
$script:Choice['.hwp']='IeumOffice.Other'
Assert-Wing (@(Get-WingOwnChoices|Where-Object Extension -eq '.hwp').Count -eq 0) 'a later pick of the user stays'
$script:Choice['.txt']='Other.Editor'
& {
  # A real Windows 11 removal stopped at .flac, leaving eight media types without a player.
  $ReviewRemoval=$true;$Silent=$false;$method='settings'
  function Get-WingDefaultMethod {$method}
  function Write-WingStep($text){}
  function Get-WingOwnChoices($keep){
    foreach($ext in $state.owned.Keys){[pscustomobject]@{Extension=$ext;Id=$state.owned[$ext]}}
  }
  function Test-WingDefault($entry){$state.restored -contains $entry.Extension}
  function Set-WingDefaults($entries){
    $state.actions+=('set '+($entries.Extension -join ','))
    $state.restored+='.png'
    if($state.actions.Count -eq 1 -or $state.failAgain){throw 'chooser interrupted'}
    $state.restored+=@($entries.Extension)
  }
  function Show-WingPendingRestore($entries,$retry){
    $state.actions+=("prompt $retry "+($entries.Extension -join ','))
    if($retry -and $state.changed){
      $state.owned.Remove('.mp4') # picked by the user while the question was open
      $state.owned['.mkv']='Different.Target'
      $state.owned['.avi']='New.Type'
    }
    if($retry){return !$state.decline}
  }
  function New-ChoiceState {
    @{actions=@();owned=[ordered]@{'.png'='Photo';'.flac'='Music';'.mp4'='Video';'.mkv'='Video'};restored=@()}
  }
  $state=New-ChoiceState;$state.changed=$true
  Restore-WingChoices
  Assert-Wing (($state.actions -join '|') -eq 'set .png,.flac,.mp4,.mkv|prompt True .flac,.mp4,.mkv|set .flac') 'retry only remaining original targets still owned after approval'
  $state=New-ChoiceState;$state.decline=$true
  Restore-WingChoices
  Assert-Wing ($state.actions.Count -eq 2 -and $state.actions[1] -like 'prompt True *') 'declining ends restoration without other windows'
  $state=New-ChoiceState;$state.failAgain=$true
  Restore-WingChoices
  Assert-Wing ($state.actions.Count -eq 4 -and $state.actions[3] -eq 'prompt False .flac,.mp4,.mkv') 'only one retry and a final list if Windows still declines'
  $state=New-ChoiceState;$Silent=$true
  Restore-WingChoices
  Assert-Wing (!$state.actions.Count) 'silent removal never opens Settings or a prompt'
  $state=New-ChoiceState;$Silent=$false;$ReviewRemoval=$false
  Restore-WingChoices
  Assert-Wing ($state.actions.Count -eq 1) 'setup rollback has no interactive retry'
  $state=New-ChoiceState;$ReviewRemoval=$true;$method='chooser'
  Restore-WingChoices
  Assert-Wing ($state.actions.Count -eq 1) 'Windows 10 chooser keeps its existing retry policy'
}
& {
  $script:asked=@()
  function Get-Process($Id){
    $window=[pscustomobject]@{MainWindowHandle=[IntPtr]$Id;Id=$Id}
    $window|Add-Member ScriptMethod CloseMainWindow {$script:asked+=$this.Id;if($script:closes){$gone=$this.Id;$script:processes=@($script:processes|Where-Object Pid -ne $gone)};$true}
    $window|Add-Member ScriptMethod Dispose {}
    $window
  }
  $script:closes=$true
  $script:processes=@([pscustomobject]@{Name='wing-capture';Pid=1},[pscustomobject]@{Name='wintools';Pid=2})
  $refused=$false
  try{Remove-Integrations}catch{$refused=$_.Exception.Message -like 'Save your work*wing-capture'}
  Assert-Wing ($refused -and !$script:unregistered) 'active capture prevents destructive changes'
  Assert-Wing (($script:asked -join ',') -eq '2') 'a recording is never asked to close, an idle app is'
  $script:closes=$false;$script:asked=@()
  $script:processes=@([pscustomobject]@{Name='wintools';Pid=2},[pscustomobject]@{Name='photoview';Pid=3})
  $refused=$false
  try{Remove-Integrations}catch{$refused=$_.Exception.Message -like 'Save your work*wintools, photoview'}
  Assert-Wing ($refused -and !$script:unregistered -and ($script:asked -join ',') -eq '2,3') 'one request for each window, and unsaved work wins'
  $script:processes=@()
}
$script:Run.Smooth=$original
$failed=$false
try{Apply-Choices @{layout='single';name_index='1';associations='0'}}catch{$failed=$_.Exception.Message -eq 'Simulated startup error';if(!$failed){throw}}
Assert-Wing ($failed -and $script:Run.Smooth -ceq $original -and !$script:Run.AchmageWing) 'installation failure restores desktop'
Assert-Wing ($script:PathValue -ceq $before -and !(Test-Path $SettingsFile)) 'installation failure restores PATH and options'
& {
  $Action='apply'
  $script:attempts=0
  function Start-Session($c){$script:attempts++;throw [OperationCanceledException]::new('rescue')}
  function Read-Options {@{layout='single';bar='1';associations='0'}}
  function Assert-RegistrationFree($c){}
  function Confirm-DefaultSwitch($c){}
  function Stop-Session($rescue,$restore){}
  Write-WingText $SettingsFile 'bar=1'
  Write-WingText $OriginalFile '{}'
  $cancelled=$false
  try{Apply-Choices @{layout='single';bar='1';associations='0'}}catch [OperationCanceledException]{$cancelled=$true}
  Assert-Wing ($cancelled -and $script:attempts -eq 1 -and [IO.File]::ReadAllText($SettingsFile).Trim() -eq 'bar=1') 'rescue must restore settings without restarting the previous session'
  [IO.File]::Delete($OriginalFile)
}
Write-WingText $SettingsFile 'note=1'
Write-WingText (Join-Path $HomeDir 'my-note.txt') 'personal text'
$ix=Join-Path $HomeDir 'files\index'
Write-WingText (Join-Path $ix 'C.rfidx') 'index'
Write-WingText (Join-Path $ix 'C.rfpos') 'journal position'
Write-WingText (Join-Path $ix 'my-notes.txt') 'test'
$settings='smooth\config.toml','smooth\screen.json','files\settings.toml','files\tags.json','argus\roaming\dev.argus.taskmanager\settings.json','argus\roaming\dev.argus.taskmanager\preferences.json'
$records='health.json','login-samples.json','explorer-trend.json','explorer-guard.json','ram-guard.json','benchmark.json','maintenance.log','maintenance.old.log',
  'keys.log','search-pending','power.lock','setup-error.txt','stacked-lab-state.json','history\raw-0001.json','history\hour-012.json','history\summary.json','history\explorer-live.json',
  'benchmarks\1798700000.json','files\rustyfiles.log','files\foldersizes.bin','files\gpu-device-ms','files\thumbcache\0a\0a0b0c0d0e0f00010203040506070809.rft'
$unknown='history\diary.json','files\thumbcache\photo.jpg','login.txt','smooth\mine.txt','argus\roaming\dev.argus.taskmanager\notes.txt'
foreach($name in $settings+$records+$unknown){Write-WingText (Join-Path $HomeDir $name) 'fixture'}
Add-WingPath
$script:Choice['.txt']='AchmageWing.note'
Save-Choices
# 1.4.0 and 1.5.0 saved {} for a type without an earlier app.
Write-WingText $TypeReceipt '{".txt":"Old.Editor",".log":null,".ini":{}}'
$script:Choice['.log']='AchmageWing.note'
$script:Choice['.ini']='AchmageWing.note'
Remove-Integrations
Assert-Wing ($script:returned.Count -eq 1 -and $script:returned[0].Extension -eq '.txt' -and $script:returned[0].Id -ceq 'Old.Editor') 'only a type with a known earlier app is set again'
Remove-Integrations
Clear-WingHome $false
Assert-Wing (!@($records|Where-Object {Test-Path -LiteralPath (Join-Path $HomeDir $_)}).Count) 'logs, measurements and caches removed'
Assert-Wing (!@($settings+$unknown|Where-Object {!(Test-Path -LiteralPath (Join-Path $HomeDir $_))}).Count) 'app settings and unknown files kept'
Assert-Wing (!(Test-Path "$HomeDir\benchmarks") -and !(Test-Path "$HomeDir\files\thumbcache\0a")) 'empty folders removed'
Assert-Wing (Test-Path "$HomeDir\setup.log") 'the setup log stays: it says why a first setup went back'
Assert-Wing (!(Test-Path "$ix\C.rfidx") -and !(Test-Path "$ix\C.rfpos")) 'owned name index and journal cursor removed'
Assert-Wing (Test-Path "$ix\my-notes.txt") 'non-index files preserved'
Assert-Wing ($script:PathValue -ceq $before -and !(Test-Path $SettingsFile) -and !(Test-Path $TypeReceipt)) 'idempotent uninstall'
Assert-Wing ([IO.File]::ReadAllText((Join-Path $HomeDir 'my-note.txt')) -ceq 'personal text') 'user documents retained'
Clear-WingHome $true
Assert-Wing (!@($settings|Where-Object {Test-Path -LiteralPath (Join-Path $HomeDir $_)}).Count) 'full removal takes the app settings'
Assert-Wing (!@($unknown|Where-Object {!(Test-Path -LiteralPath (Join-Path $HomeDir $_))}).Count -and [IO.File]::ReadAllText("$ix\my-notes.txt") -ceq 'test') 'full removal keeps personal files inside app folders'
foreach($name in 'files\thumbcache\photo.jpg','files\index\my-notes.txt','smooth\mine.txt','argus\roaming\dev.argus.taskmanager\notes.txt'){[IO.File]::Delete((Join-Path $HomeDir $name))}
foreach($name in 'files','smooth','argus'){Clear-WingEmpty (Join-Path $HomeDir $name)}
foreach($name in 'my-note.txt','login.txt'){[IO.File]::Delete((Join-Path $HomeDir $name))}
[IO.File]::Delete((Join-Path $HomeDir 'history\diary.json'));Clear-WingEmpty (Join-Path $HomeDir 'history')
[IO.File]::Delete($IeumExe);Clear-WingEmpty (Join-Path $HomeDir 'Program Files')
[IO.File]::Delete("$HomeDir\setup.log")
Clear-WingHome $true
Assert-Wing (!(Test-Path (Split-Path $HomeDir -Parent)) -and (Test-Path $sandbox)) 'nothing of Wing is left behind'

# A power cut can leave zeros or half a record. Nothing may stop for that.
foreach($damage in (([string][char]0)*40),'{"root":"C:'){
  & {
    $script:Run.Smooth='';$script:Run.AchmageWing=''
    Write-WingText $OriginalFile $damage
    Save-Original
    Assert-Wing ((Read-Original).Created) 'a damaged record of the earlier desktop is written anew'
    Write-WingText $OriginalFile $damage
    Stop-Session $false $true
    Save-Original
    $script:PathValue=$before
    Add-WingPath
    Write-WingText $PathReceipt $damage
    Write-WingText $TypeReceipt $damage
    Write-WingText $ChoiceReceipt $damage
    $script:Choice['.txt']='Later.Editor'
    Save-Choices
    Assert-Wing ((Read-WingReceipt $TypeReceipt)['.txt'] -ceq 'Later.Editor') 'a damaged record of the earlier apps is written anew'
    Write-WingText $TypeReceipt $damage
    Write-WingText "$HomeDir\files\settings.toml" ("index_clouds = ['"+(Join-Path $env:USERPROFILE 'Dropbox')+"']")
    Write-WingText "$HomeDir\wing-cloud-11.json" $damage
    Remove-Integrations
    Assert-Wing ($script:PathValue -ceq $before -and !(Test-Path $PathReceipt)) 'PATH comes back without its record'
    Assert-Wing ([IO.File]::ReadAllText("$HomeDir\files\settings.toml") -ceq 'index_clouds = []' -and !(Test-Path "$HomeDir\wing-cloud-11.json")) 'the cloud folder goes from the index without its record'
    Assert-Wing (!(Test-Path $OriginalFile) -and !(Test-Path $TypeReceipt) -and !(Test-Path $ChoiceReceipt)) 'damaged records go with the rest'
    Assert-Wing ([IO.File]::ReadAllText("$HomeDir\setup.log") -match 'path-owner\.json') 'the log names the damaged record'
  }
}
[IO.File]::Delete("$HomeDir\setup.log")
Clear-WingHome $true

# A setup that needs no answers.
& {
  function Apply-Choices($c){$script:applied=$c}
  function Get-Layout {'single'}
  function Initialize-WingCloudNames {}
  $cfg=@{}
  Install-Wing
  Assert-Wing ($script:applied.layout -eq 'single' -and $script:applied.defaults -eq 'auto' -and $script:applied.wheel -eq '0' -and @($Labels.Keys|Where-Object {$script:applied[$_] -eq '1'}).Count -eq 22) 'a first setup turns on everything that fits the screens'
  $cfg=@{layout='single';files='0';wm='1';scope='kept'}
  Install-Wing
  Assert-Wing ($script:applied.files -eq '0' -and $script:applied.wm -eq '1' -and !$script:applied.defaults) 'a later setup keeps the choices of the user'
}
# Whatever an interrupted setup left in the way of the next one.
& {
  $live=Join-Path $sandbox 'Programs\Achmage Wing'
  Clear-WingWay $live
  Assert-Wing (!(Test-Path $live)) 'nothing in the way'
  [void][IO.Directory]::CreateDirectory($live)
  Clear-WingWay $live
  Assert-Wing (!(Test-Path $live)) 'an empty folder goes'
  Write-WingText "$live\someone.txt" 'not from Wing'
  Clear-WingWay $live
  Assert-Wing (!(Test-Path $live) -and [IO.File]::ReadAllText("$live.wing-left-1\someone.txt") -ceq 'not from Wing') 'unknown files move aside'
  Write-WingText "$live\aw.exe" 'program'
  Write-WingText "$live\bar\smooth.exe" 'taskbar'
  Write-WingText "$live\inventory.json" (@{'aw.exe'=(Get-WingSha256 "$live\aw.exe");'bar/smooth.exe'=(Get-WingSha256 "$live\bar\smooth.exe")}|ConvertTo-Json)
  Copy-Item -LiteralPath $live -Destination "$live.wing-backup" -Recurse
  Write-WingText "$live.wing-backup\my.txt" 'added later'
  Clear-WingWay $live
  Assert-Wing ((Test-Path "$live\aw.exe") -and !(Test-Path "$live.wing-backup") -and (Test-Path "$live.wing-left-2\my.txt") -and !(Test-Path "$live.wing-left-2\aw.exe")) 'the live version stays, the old copy goes, its unknown files stay'
  [IO.File]::Delete("$live\bar\smooth.exe")
  Clear-WingWay $live
  Assert-Wing (!(Test-Path $live)) 'half an installation does not stop the next one'
  foreach($damage in (([string][char]0)*40),'{"aw.exe":"'){
    foreach($folder in $live,"$live.wing-backup"){
      Write-WingText "$folder\aw.exe" 'program'
      Write-WingText "$folder\inventory.json" $damage
    }
    Clear-WingWay $live
    Assert-Wing (!(Test-Path $live) -and !(Test-Path "$live.wing-backup")) 'a damaged installation does not stop the next one'
  }
  # Windows neither renames nor deletes the working folder of a running program.
  function Open-App([string]$folder){
    [void][IO.Directory]::CreateDirectory($folder)
    $start=[Diagnostics.ProcessStartInfo]::new("$env:SystemRoot\System32\ping.exe",'-n 60 127.0.0.1')
    $start.WorkingDirectory=$folder;$start.UseShellExecute=$false;$start.CreateNoWindow=$true;$start.RedirectStandardOutput=$true
    $app=[Diagnostics.Process]::Start($start)
    # A program takes its working folder while it starts, not before. Its first line shows that it has.
    [void]$app.StandardOutput.ReadLine()
    $app
  }
  $app=Open-App $live
  try{
    Clear-WingWay $live
    Assert-Wing (![IO.Directory]::GetFileSystemEntries($live).Length) 'an empty folder with an app in it stays and stops nothing'
    Write-WingText "$live\sub\someone.txt" 'with an app in the folder'
    Clear-WingWay $live
    $moved=@(Get-ChildItem -Path "$live.wing-left-*\sub\someone.txt" -ErrorAction SilentlyContinue)
    Assert-Wing ($moved.Count -eq 1 -and ![IO.Directory]::GetFileSystemEntries($live).Length) 'unknown files move out of a folder with an app in it'
  }finally{$app.Kill();$app.WaitForExit();$app.Dispose()}
  $app=Open-App "$live\apps"
  try{
    Clear-WingWay $live
    Assert-Wing (Test-Path "$live\apps") 'an app in an empty folder of the last version stops nothing'
  }finally{$app.Kill();$app.WaitForExit();$app.Dispose()}
  Clear-WingWay $live
  Assert-Wing (!(Test-Path $live)) 'and the folder goes once the app is closed'
  $stage="$live.wing-next"
  Write-WingText "$stage\aw.exe" 'program'
  Write-WingText "$stage\bar\smooth.exe" 'taskbar'
  Write-WingText "$stage\Uninstall.exe" 'remover'
  Write-WingText "$stage\old\part.dll" 'from an interrupted setup'
  Write-WingText "$stage\more\notes.txt" 'personal'
  Write-WingText "$stage\inventory.json" (@{'aw.exe'='x';'bar/smooth.exe'='y'}|ConvertTo-Json)
  Clear-WingStage $stage
  $savedNotes=@(Get-ChildItem -LiteralPath (Split-Path $live -Parent) -Directory -Filter '*.wing-left-*'|Where-Object {[IO.File]::Exists("$($_.FullName)\more\notes.txt")})
  Assert-Wing ($savedNotes.Count -eq 1 -and [IO.File]::ReadAllText("$($savedNotes[0].FullName)\more\notes.txt") -ceq 'personal') 'unknown staged files move aside'
  Assert-Wing (!(Test-Path "$stage\old") -and (Test-Path "$stage\bar\smooth.exe") -and (Test-Path "$stage\Uninstall.exe") -and (Test-Path "$stage\inventory.json")) 'the staging folder holds this version only'
}
Write-Output "Passed $script:tests isolated rollback checks"
