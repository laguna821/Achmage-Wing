$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
$displayKeys=. "$project\installer\wing.ps1" features
$sandbox=Join-Path $project ('out\rollback-'+[guid]::NewGuid().ToString('N'))
$HomeDir=$sandbox
$SettingsFile=Join-Path $HomeDir 'wing.ini'
$OriginalFile=Join-Path $HomeDir 'original.json'
$TypeReceipt=Join-Path $HomeDir 'default-apps-before.json'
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
function Assert-Wing($ok,$label){if(!$ok){throw "FAILED $label"};$script:tests++;Write-Output "ok $label"}
function Get-RunValue($name){$script:Run[$name]}
function Set-RunValue($name,$value){$script:Run[$name]=$value}
function Get-Choice($ext){$script:Choice[$ext]}
function Get-UserPath {$script:PathValue}
function Set-UserPath($value){$script:PathValue=$value}
function Get-Inventory {$script:processes}
function Get-Process {return}
function Own-Process {return $false}
function Start-Process {throw 'Real launches forbidden in rollback tests'}
function Unregister-Apps($keep){$script:unregistered++}
function Register-Apps($cfg){throw 'Unexpected registration'}
function Start-Session($cfg){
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
Save-Choices
$script:Choice['.txt']='AchmageWing.note'
$script:Choice['.png']='New.Viewer'
Assert-Wing (@(Get-DefaultsToRestore).Count -eq 1 -and (Get-DefaultsToRestore) -match 'Old.Editor') 'only affected associations with prior choice'
Assert-Wing (@(Get-DefaultsToRestore @{associations='1';note='1'}).Count -eq 0) 'unchanged active defaults remain usable'
$script:Choice['.txt']='Other.Editor'
$script:processes=@([pscustomobject]@{Name='wing-capture'})
$refused=$false
try{Remove-Integrations}catch{$refused=$_.Exception.Message -like 'Save your work*'}
Assert-Wing ($refused -and !$script:unregistered) 'active capture prevents destructive changes'
$script:processes=@()
$script:Run.Smooth=$original
$failed=$false
try{Apply-Choices @{layout='single';name_index='1';associations='0'}}catch{$failed=$_.Exception.Message -eq 'Simulated startup error';if(!$failed){throw}}
Assert-Wing ($failed -and $script:Run.Smooth -ceq $original -and !$script:Run.AchmageWing) 'installation failure restores desktop'
Assert-Wing ($script:PathValue -ceq $before -and !(Test-Path $SettingsFile)) 'installation failure restores PATH and options'
Write-WingText $SettingsFile 'note=1'
Write-WingText (Join-Path $HomeDir 'my-note.txt') 'personal text'
$ix=Join-Path $HomeDir 'files\index'
Write-WingText (Join-Path $ix 'C.rfidx') 'index'
Write-WingText (Join-Path $ix 'C.rfpos') 'journal position'
Write-WingText (Join-Path $ix 'my-notes.txt') 'test'
Add-WingPath
Remove-Integrations
Remove-Integrations
Assert-Wing (!(Test-Path "$ix\C.rfidx") -and !(Test-Path "$ix\C.rfpos")) 'owned name index and journal cursor removed'
Assert-Wing (Test-Path "$ix\my-notes.txt") 'non-index files preserved'
Assert-Wing ($script:PathValue -ceq $before -and !(Test-Path $SettingsFile) -and !(Test-Path $TypeReceipt)) 'idempotent uninstall'
Assert-Wing ([IO.File]::ReadAllText((Join-Path $HomeDir 'my-note.txt')) -ceq 'personal text') 'user documents retained'
Write-Output "Passed $script:tests isolated rollback checks"
