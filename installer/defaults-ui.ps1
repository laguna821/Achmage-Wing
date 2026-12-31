# Run only after the installation checkbox or the explicit review button.
# Coordinates and translated display labels alone never identify a target.
function Initialize-WingDefaultAutomation {
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
if('WingSettingsHost' -as [type]){return}
Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class WingDefaultUia {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h,out int p);

}
public static class WingSettingsHost {
 public delegate bool Enumerate(IntPtr h, IntPtr p);
 [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, Enumerate e, IntPtr p);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s,int n);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 public static string ClassName(IntPtr h) {var c=new StringBuilder(256); GetClassName(h,c,256);return c.ToString();}
 public static IntPtr[] Children(IntPtr h){var a=new List<IntPtr>();EnumChildWindows(h, (k,p)=>{a.Add(k);return true;},IntPtr.Zero);return a.ToArray();}
}
"@
}
function Test-WingPickerCaption([string]$caption,[string]$ext){
  $ext -cmatch '^\.[a-z0-9]{1,20}$' -and $caption -in @(
    "$ext 파일의 기본 앱 선택","Select a default app for $ext files","Choose a default app for $ext files")
}
function Test-WingPickerName([string]$name,[string]$title){
  $name -in @($title,"$title, 신규","$title, New")
}
function Get-WingPickerTitle([string]$tool,[string]$ext){
  if($tool -notin 'ieum','media','note','photo' -or $ext -notin $FileTypes[$tool]){throw 'Unsupported file type'}
  $id=Get-WingTypeId $tool $ext
  if($tool -eq 'ieum' -and $id -match '^IeumOffice\.[a-z0-9]+$'){return 'IeumOffice'}
  if($id -ne "AchmageWing.$tool"){throw 'Unexpected app registration'}
  $key=Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$id\shell\open\command" -ErrorAction SilentlyContinue
  if(!$key -or $key.GetValue('') -ine (Get-WingOpenCommand $tool)){throw "Application command changed ($tool)"}
  Get-WingAppTitle $tool
}
function Get-WingControl($parent,$id) {
  $parent.FindFirst($ts::Descendants,[System.Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty,$id))
}
function Get-WingControls($parent,$type){
  $parent.FindAll($ts::Descendants,[System.Windows.Automation.PropertyCondition]::new($ae::ControlTypeProperty,[System.Windows.Automation.ControlType]::$type))
}
function Get-WingForegroundHost([string]$processName,[string]$windowClass) {
  $top=[WingDefaultUia]::GetForegroundWindow()
  [int]$ownerId=0
  $null=[WingDefaultUia]::GetWindowThreadProcessId($top,[ref]$ownerId)
  $process=Get-Process -Id $ownerId -ErrorAction SilentlyContinue
  if(!$process -or $process.Name -ne $processName -or [WingSettingsHost]::ClassName($top) -cne $windowClass){return}
  $winPath=Join-Path $env:windir ("System32\"+$processName+".exe")
  if($process.Path -ne $winPath){return}
  $top
}
function Get-WingPicker {
  $top=Get-WingForegroundHost 'OpenWith' 'Open With'
  if(!$top){return}
  foreach($k in [WingSettingsHost]::Children($top)){
    if([WingSettingsHost]::ClassName($k) -ne 'Windows.UI.Input.InputSite.WindowClass'){continue}
    [int]$childId=0;[int]$parentId=0
    $null=[WingDefaultUia]::GetWindowThreadProcessId($k,[ref]$childId)
    $null=[WingDefaultUia]::GetWindowThreadProcessId($top,[ref]$parentId)
    if($parentId -ne $childId){continue}
    $surface=$ae::FromHandle($k)
    if((Get-WingControl $surface 'OpenWith_GroupedAppList')){return $surface}
  }
}
function Set-WingPickerSelection([string]$ext,[string]$title){
  $top=Get-WingForegroundHost 'OpenWith' 'Open With'
  $surface=Get-WingPicker
  if(!$surface){throw "Windows chooser not in front ($ext)"}
  $caption=(Get-WingControl $surface 'HeaderTextBlock').Current.Name
  if(!(Test-WingPickerCaption $caption $ext)){throw "Wrong chooser ($ext): $caption"}
  $list=Get-WingControl $surface 'OpenWith_GroupedAppList'
  $items=@(Get-WingControls $list 'ListItem'|Where-Object {Test-WingPickerName $_.Current.Name $title})
  if($items.Count -ne 1){throw "Cannot uniquely identify $title for $ext"}
  $item=$items[0]
  if($item.Current.IsOffscreen){$item.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView();Start-Sleep -Milliseconds 120}
  $selected=$item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
  $selected.Select()
  Start-Sleep -Milliseconds 140
  $button=Get-WingControl $surface 'OpenWith_SingleButton'
  if(!$selected.Current.IsSelected -or !(Test-WingPickerName $item.Current.Name $title) -or !$button.Current.IsEnabled -or $button.Current.Name -notin '기본값 설정','Set default' -or
    (Get-WingControl $surface 'HeaderTextBlock').Current.Name -ne $caption -or $top -ne [WingDefaultUia]::GetForegroundWindow()){throw "Choice changed, cancelled ($ext)"}
  $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Get-WingSettingsPage {
  $top=Get-WingForegroundHost 'ApplicationFrameHost' 'ApplicationFrameWindow'
  if(!$top){return}
  foreach($k in [WingSettingsHost]::Children($top)){
    if([WingSettingsHost]::ClassName($k) -ne 'Windows.UI.Core.CoreWindow' -or ![WingSettingsHost]::IsWindowVisible($k)){continue}
    [int]$ownerId=0;$null=[WingDefaultUia]::GetWindowThreadProcessId($k,[ref]$ownerId)
    if((Get-Process -Id $ownerId -ErrorAction SilentlyContinue).Path -ne "$env:windir\ImmersiveControlPanel\SystemSettings.exe"){continue}
    return $ae::FromHandle($k)
  }
}
function Invoke-WingChooserButton($button){
  if(!$button -or $button.Current.Name -notin @('기본 앱 선택','Choose a default','Choose a default app') -or !$button.Current.IsEnabled){throw 'Default app button not found'}
  if($button.Current.IsOffscreen -or $button.Current.BoundingRectangle.IsEmpty){
    $button.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
    Start-Sleep -Milliseconds 190
  }
  if(!(Get-WingSettingsPage)){throw 'Windows Settings lost focus'}
  $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  for($i=0;$i -lt 32;$i++){
    Start-Sleep -Milliseconds 100
    $pick=Get-WingPicker
    if($pick -and (Get-WingControl $pick 'OpenWith_SingleButton')){Start-Sleep -Milliseconds 160;return}
  }
  throw 'Windows did not display a default app chooser'
}
function Confirm-WingSelection($ext,$expected){
 for($i=0;$i -lt 34;$i++){
   Start-Sleep -Milliseconds 110
   if((Get-WingEffectiveApp $ext) -eq $expected -and (Get-WingSettingsPage)){return}
 }
 throw "No verified Windows association for $ext"
}
function Get-WingExtensionEntry($page){
 if(!$page -or !(Get-WingControl $page 'SettingsGroupDefaultAppsSetAny_GroupTitleTextBlock')){return}
 $box=@(Get-WingControls $page 'Edit'|Where-Object {$_.Current.Name -in '파일 형식 또는 링크 형식 입력','Enter a file type or link type'})
 if($box.Count -eq 1){return $box[0]}
}
function Enter-WingExtension($ext){
 $box=Get-WingExtensionEntry (Get-WingSettingsPage)
 if(!$box){throw 'Open the Default apps settings page'}
 $box.SetFocus()
 $value=$box.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
 $value.SetValue('')
 $value.SetValue($ext)
 Start-Sleep -Milliseconds 380
}
function Open-WingSearchedType($ext){
 Enter-WingExtension $ext
 for($t=0;$t -lt 16;$t++){
   $page=Get-WingSettingsPage
   if(!$page){throw 'Settings lost focus during file type search'}
   $group=Get-WingControl $page 'SystemSettings_DefaultApps_SetAnyDefaultDefaultAssociation_ButtonEntityItem'
   if(!$group){$group=Get-WingControl $page 'SystemSettings_DefaultApps_SetAnyDefaultChooseDefault_ButtonEntityItem'}
   if($group -and ($group.Current.Name -split ',')[0].Trim() -eq $ext){
     Invoke-WingChooserButton (Get-WingControl $group 'EntityItemButton')
     return
   }
   Start-Sleep -Milliseconds 125
 }
 throw "No exact match found for $ext"
}
function Open-WingDefaultPage {
  Start-Process -FilePath 'ms-settings:defaultapps'
  for($i=0;$i -lt 65;$i++){
    Start-Sleep -Milliseconds 130
    try{if(Get-WingExtensionEntry (Get-WingSettingsPage)){return}}catch [System.Windows.Automation.ElementNotAvailableException]{}
  }
  throw 'Windows Default apps did not open in the foreground'
}

function Invoke-WingDefaultAutomation($options){
  if(!(Test-WingDefaultAutomationSupported)){return}
  # The plan comes from the installed catalog and the user's enabled options only.
  # Stop on focus loss, ambiguous selection or a mismatched shell result.
  $todo=@(foreach($row in (Get-WingPreferredTypes $options)){
    foreach($ext in $row.Extensions){
      if((Get-WingEffectiveApp $ext) -ine $row.Executable){
        [pscustomobject]@{Tool=$row.Tool;Extension=$ext;Expected=$row.Executable}
      }
    }
  })
  if(!$todo.Count){return}
  $gate=[Threading.Mutex]::new($false,('Local\AchmageWing.DefaultApps.'+(Get-Scope)))
  try{$owned=$gate.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true}
  if(!$owned){$gate.Dispose();throw 'Another file association check is running'}
  try{
    Initialize-WingDefaultAutomation
    $ae=[System.Windows.Automation.AutomationElement]
    $ts=[System.Windows.Automation.TreeScope]
    if(!(Test-WingModernDefaultPage)){Invoke-Wing10Defaults $todo;return}
    Open-WingDefaultPage
    foreach($entry in $todo){
      $ext=$entry.Extension
      if((Get-WingEffectiveApp $ext) -ieq $entry.Expected){continue}
      if(!(Test-Path -LiteralPath $entry.Expected -PathType Leaf)){throw "Application missing ($ext)"}
      $title=Get-WingPickerTitle $entry.Tool $ext
      Open-WingSearchedType $ext
      Set-WingPickerSelection $ext $title
      Confirm-WingSelection $ext $entry.Expected
    }
  }finally{$gate.ReleaseMutex();$gate.Dispose()}
}
