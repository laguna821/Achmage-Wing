# Keep setup in a private process scope. No windows, files or Windows associations are changed.
$ErrorActionPreference='Stop'
$project=Split-Path -Parent $PSScriptRoot
. "$project\installer\wing.ps1" features | Out-Null
$KO=$false;$Silent=$false;$SetupWindow=71L
$cfg=@{associations='1';defaults='auto';note='1'}
$script:checks=0
function Assert-SetupDefault($ok,$label){
  if(!$ok){throw "FAILED $label ($scenario): $($script:steps -join ', ') $script:review"}
  $script:checks++
}
Initialize-WingDefaultAutomation
function Get-Scope {"test-setup-$PID"}
function Get-WingDefaultMethod {'settings'}
function Get-WingPreferredTypes {
  [pscustomobject]@{Tool='note';Extensions=@('.txt','.log','.md','.cfg','.ini');Executable='notepad.exe'}
}
function Get-WingEntryTitle {'Wing Notepad'}
function Get-Choice($ext){$script:choices[$ext]}
function Get-WingEffectiveApp($ext){$script:handlers[$ext]}
function Read-WingReceipt($file){
  if($file -eq $ChoiceReceipt){return @{'.ini'='AchmageWing.note'}}
  @{'.txt'='Old';'.log'='Old';'.cfg'='Old';'.ini'='Old'}
}
function Save-WingChoices($types){$script:saved+=@($types)}
function Write-WingStep($text){$script:steps+=Local-Label $text}
function Get-WingInputTime {$script:stamp}
function Test-WingSetupWindow($setup){$setup.Window -eq 71 -and $script:foreground -eq 'setup'}
function Get-WingSettingsPage {if($script:foreground -eq 'settings'){'settings'}}
function Get-WingExtensionEntry($page){
  if($page -ne 'settings'){return}
  if($scenario -eq 'page-away'){$script:foreground='other';return}
  if($scenario -eq 'page-input'){$script:stamp++;return}
  if($scenario -eq 'page-empty' -or ($scenario -eq 'page-late' -and $script:pages -eq 1)){return}
  'edit'
}
function Start-Sleep {}
function Start-Process($FilePath,$ArgumentList,$WindowStyle){
  if($FilePath -eq 'ms-settings:defaultapps'){
    $script:pages++
    if($scenario -eq 'background'){$script:foreground='other';return}
    if($scenario -eq 'never' -or ($script:pages -eq 1 -and $scenario -in 'late','late-partial')){return}
    $script:foreground='settings'
  }elseif($FilePath -eq $Aw -and $ArgumentList -eq 'defaults'){
    $script:review=$env:WING_DEFAULTS_REVIEW
  }else{throw 'Unexpected process'}
}
function Enter-WingExtension($ext){
  $script:searches+=$ext
  $script:current=$ext
}
function Get-WingDefaultTypeGroup {
  if($scenario -eq 'no-row' -and $script:current -eq '.txt' -and $script:searches.Count -eq 1){return}
  [pscustomobject]@{Current=@{Name=$script:current+', Editor'}}
}
function Invoke-WingChooserButton($group,$ext,$setup){
  if($scenario -eq 'dismiss'){$script:stamp++;throw 'Picker dismissed'}
  [IntPtr]73
}
$script:selectPicker=(Get-Command Set-WingPickerSelection).ScriptBlock
function Get-WingForegroundHost {
  if($scenario -eq 'wrong-picker'){[IntPtr]74}
  elseif($scenario -in 'ambiguous','cancelled'){[IntPtr]73}
}
function Get-WingPicker {'picker'}
function Get-WingControl($parent,$id){
  if($id -eq 'HeaderTextBlock'){return [pscustomobject]@{Current=@{Name="Select a default app for $script:current files"}}}
  $id
}
function Get-WingControls {
  $item=[pscustomobject]@{Current=@{Name='Wing Notepad';IsOffscreen=$false}}
  $item|Add-Member ScriptMethod GetCurrentPattern {
    $selected=[pscustomobject]@{Current=@{IsSelected=$false}}
    $selected|Add-Member ScriptMethod Select {$script:selections++}
    $selected
  }
  if($scenario -eq 'ambiguous'){$item}
  $item
}
function Set-WingPickerSelection($ext,$title,$opened,$setup){
  if($scenario -in 'ambiguous','wrong-picker','cancelled'){
    try{& $script:selectPicker $ext $title $opened $setup}
    catch{$script:refused=$_.Exception.Message;throw}
  }
  $script:applied+=$ext
  if($scenario -eq 'focus'){$script:foreground='other';return}
  if($scenario -eq 'input'){$script:stamp++;return}
  if($scenario -eq 'changed'){$script:choices[$ext]='Other.Editor';return}
  if($scenario -eq 'other-id'){$script:choices[$ext]='AchmageWing.photo';return}
  if($ext -eq '.txt' -and ($scenario -in 'id-stale','id-returned' -or
      ($scenario -eq 'id-late' -and $script:applied.Count -eq 1))){
    $script:choices[$ext]='AchmageWing.note';$script:handlers[$ext]='old.exe'
    return
  }
  if($ext -eq '.txt' -and ($scenario -in 'never-set','late-partial' -or
      ($scenario -in 'partial','delayed','switch-next' -and $script:applied.Count -eq 1))){return}
  $script:handlers[$ext]='notepad.exe';$script:choices[$ext]='AchmageWing.note'
  if($scenario -eq 'delayed'){$script:handlers['.txt']='notepad.exe';$script:choices['.txt']='AchmageWing.note'}
  if($scenario -eq 'switch-next'){$script:choices['.txt']='User.Editor'}
  if($scenario -eq 'id-returned'){$script:choices['.txt']='Old'}
}
function Reset-WingDefaultPage {throw 'Never close a setup picker after cancellation'}
function Test-WingSetupCase($scenario){
  $script:choices=@{'.txt'='Old';'.log'='Old';'.cfg'='User.Editor';'.ini'='Old'}
  $script:handlers=@{'.md'='notepad.exe'}
  $script:pages=0;$script:stamp=10;$script:review=$null
  $script:selections=0;$script:refused=$null
  $script:searches=@();$script:applied=@();$script:saved=@();$script:steps=@()
  $script:foreground=if($scenario -eq 'away'){'other'}elseif($scenario -eq 'ready'){'settings'}else{'setup'}
  $Silent=$scenario -eq 'silent'
  Connect-WingDefaults $cfg
  Assert-SetupDefault (!$env:WING_DEFAULTS_REVIEW) 'review state is local to the child process'
  Assert-SetupDefault (!@($script:searches|Where-Object {$_ -in '.md','.ini','.cfg'}).Count) 'skip completed and user-chosen types'
}
Test-WingSetupCase 'late'
Assert-SetupDefault ($script:pages -eq 2 -and ($script:applied -join ',') -eq '.txt,.log' -and !$script:review) 'setup stayed in front, second launch succeeded'
Test-WingSetupCase 'ready'
Assert-SetupDefault (!$script:pages -and $script:saved.Count -eq 2) 'reuse confirmed Default apps'
Assert-SetupDefault ($script:steps -like 'Default apps pass 1. Connected 2/2.*' -and !($script:steps -like '*Retrying*')) 'first-pass success recorded without a retry'
Test-WingSetupCase 'never'
Assert-SetupDefault ($script:pages -eq 2 -and !$script:searches.Count -and $script:review -eq 'page|.txt,.log') 'page retry capped'
Test-WingSetupCase 'page-late'
Assert-SetupDefault ($script:pages -eq 2 -and $script:saved.Count -eq 2 -and !$script:review) 'verified Settings opens before the file type input'
Test-WingSetupCase 'page-empty'
Assert-SetupDefault ($script:pages -eq 2 -and !$script:searches.Count -and $script:review -eq 'page|.txt,.log') 'a missing search box is a page timeout'
Test-WingSetupCase 'page-away'
Assert-SetupDefault ($script:pages -eq 1 -and !$script:searches.Count -and $script:review -eq 'focus|.txt,.log') 'another app replaces the loading page'
Test-WingSetupCase 'page-input'
Assert-SetupDefault ($script:pages -eq 1 -and !$script:searches.Count -and $script:review -eq 'input|.txt,.log') 'input while the page loads prevents retry'
Test-WingSetupCase 'partial'
Assert-SetupDefault (($script:applied -join ',') -eq '.txt,.log,.txt' -and $script:saved.Count -eq 2 -and !$script:review) 'retry only the unconfirmed handler'
Assert-SetupDefault (($script:steps -join ' ') -like '*pass 1. Connected 1/2. Remaining 1 (.txt).*Retrying*pass 2. Connected 2/2. Remaining 0*') 'both results use the initial eligible total'
Test-WingSetupCase 'no-row'
Assert-SetupDefault (($script:searches -join ',') -eq '.txt,.log,.txt' -and ($script:applied -join ',') -eq '.log,.txt') 'a missing type row gets one retry'
Test-WingSetupCase 'delayed'
Assert-SetupDefault (($script:applied -join ',') -eq '.txt,.log' -and $script:saved.Count -eq 2) 'late handler confirmation needs no second click'
Test-WingSetupCase 'late-partial'
Assert-SetupDefault ($script:pages -eq 2 -and $script:applied.Count -eq 2 -and $script:review -eq 'handler|.txt') 'page and partial failures share one retry'
Test-WingSetupCase 'never-set'
Assert-SetupDefault ($script:applied.Count -eq 3 -and ($script:saved -join ',') -eq '.log' -and $script:review -eq 'handler|.txt') 'only real handlers enter the receipt'
Assert-SetupDefault ($script:steps -like 'Default apps pass 2. Connected 1/2. Remaining 1 (.txt).*') 'report the unconfirmed handler after the retry'
Test-WingSetupCase 'id-late'
Assert-SetupDefault (($script:applied -join ',') -eq '.txt,.log,.txt' -and $script:saved.Count -eq 2 -and !$script:review) 'the submitted ProgID alone is not a confirmed executable'
Test-WingSetupCase 'id-stale'
Assert-SetupDefault (($script:saved -join ',') -eq '.log' -and $script:review -eq 'handler|.txt|.txt') 'an ineffective submitted ID stays in the setup review'
Test-WingSetupCase 'other-id'
Assert-SetupDefault ($script:applied.Count -eq 1 -and $script:review -eq 'changed|.log') 'another Wing ID is a different choice'
Test-WingSetupCase 'id-returned'
Assert-SetupDefault ($script:applied.Count -eq 2 -and !$script:review -and $script:choices['.txt'] -eq 'Old') 'a return to the initial choice after observing the submission stays'
Test-WingSetupCase 'background'
Assert-SetupDefault ($script:pages -eq 1 -and !$script:searches.Count -and $script:review -eq 'focus|.txt,.log') 'no retry after foreground loss'
Test-WingSetupCase 'away'
Assert-SetupDefault (!$script:pages -and !$script:applied.Count -and $script:review -eq 'focus|.txt,.log') 'do not launch over another app'
Test-WingSetupCase 'silent'
Assert-SetupDefault (!$script:pages -and !$script:review -and !$script:searches.Count) 'silent setup never opens Settings or a review'
foreach($scenario in 'wrong-picker','ambiguous','cancelled','dismiss','focus','input','changed'){
  Test-WingSetupCase $scenario
  Assert-SetupDefault ($script:pages -eq 1 -and $script:searches.Count -eq 1 -and !$script:saved.Count -and $script:review) "$scenario stops the entire pass"
  switch($scenario){
    'wrong-picker' {Assert-SetupDefault (!$script:selections -and $script:refused -like 'Windows chooser changed*') 'picker identity changed'}
    'ambiguous' {Assert-SetupDefault (!$script:selections -and $script:refused -like 'Cannot uniquely identify*') 'two items with the same name'}
    'cancelled' {Assert-SetupDefault ($script:selections -eq 1 -and $script:refused -like 'Choice changed, cancelled*') 'cancelled before confirmation'}
  }
}
Assert-SetupDefault ($script:review -eq 'changed|.log') 'the review excludes the newly selected editor'
Test-WingSetupCase 'switch-next'
Assert-SetupDefault ($script:applied.Count -eq 2 -and !$script:review -and $script:choices['.txt'] -eq 'User.Editor') 'a later user choice survives the retry boundary'

& {
  function Get-Item {return}
  $script:handlers=@{};$script:choices=@{'.txt'='Old';'.log'='User.Editor'}
  $report=Get-WingDefaultReport $cfg @('.txt','.log')
  Assert-SetupDefault ($report.Total -eq 2 -and $report.Pending -eq 2) 'setup review is limited to the original list'
  function Set-WingDefaults($entries){$script:manual=@($entries.Extension)}
  Invoke-WingDefaultAutomation $cfg @('.txt','.log')
  Assert-SetupDefault (($script:manual -join ',') -eq '.txt') 'a choice changed after the review opened stays'
  Invoke-WingDefaultAutomation $cfg
  Assert-SetupDefault ($script:manual.Count -eq 5) 'standalone manual review still offers all types'
  $script:choices=@{'.txt'='AchmageWing.photo';'.ini'='Old';'.log'='AchmageWing.note'}
  Invoke-WingDefaultAutomation $cfg @('.txt','.log','.ini') @('.txt','.log','.ini')
  Assert-SetupDefault (($script:manual -join ',') -eq '.log') 'a manual retry of a published ID still requires the exact target'
  $view=@{Summary=@{};Hint=@{};AutoButton=@{};CloseButton=@{};Rows=@()}
  foreach($KO in $false,$true){
    Set-WingDefaultReview $view $report 'input'
    $language=if($KO){'마우스.*설정 열기'}else{'Mouse.*open Settings'}
    Assert-SetupDefault ($view.AutoButton.Enabled -and $view.Hint.Text -match $language) 'localized reason and manual action'
  }
  & {
    function Get-WingTypeId {'IeumOffice.TextDocument'}
    function Read-Options {$cfg}
    function New-WingDefaultReview {
      $form=[pscustomobject]@{}
      $form|Add-Member ScriptMethod add_Shown {param($handler)}
      $form|Add-Member ScriptMethod ShowDialog {if(!$script:clicked){$script:clicked=$true;'Retry'}else{'Cancel'}}
      $form|Add-Member ScriptMethod Dispose {}
      $button=[pscustomobject]@{}
      $button|Add-Member ScriptMethod add_Click {param($handler)}
      @{Form=$form;Recheck=$button;Summary=@{};Hint=@{};AutoButton=@{};CloseButton=@{};Rows=@()}
    }
    $script:clicked=$false;$script:manual=@()
    $script:choices=@{'.txt'='IeumOffice.TextDocument';'.log'='Other.Editor'}
    $env:WING_DEFAULTS_REVIEW='handler|.txt,.log|.txt,.log'
    Show-WingDefaultReview $cfg
    Assert-SetupDefault (!$env:WING_DEFAULTS_REVIEW -and ($script:manual -join ',') -eq '.txt') 'the review receives the submitted native ID scope once and skips a new editor'
  }
}
& {
  $SetupWindow=0L
  function Set-WingDefaults($entries,$setup){$script:retryContext=$setup}
  Connect-WingDefaults $cfg
  Assert-SetupDefault (!$script:retryContext) 'finish outside interactive setup has no automatic retry'
}
Write-Output "Passed $script:checks Windows 11 setup default checks"
