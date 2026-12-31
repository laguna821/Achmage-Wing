# Reversible integration. UserChoice is read only, including when this script runs elevated.
# RustyFiles and Smooth read the same lists from features.json.
function ConvertTo-WingExtensions($names){
  foreach($name in $names){
    if($name -cnotmatch '^[a-z0-9]{1,20}$'){throw 'Invalid file extension'}
    '.'+$name
  }
}
$FileTypes=[ordered]@{}
foreach($tool in 'note','photo','media'){
  $FileTypes[$tool]=@(ConvertTo-WingExtensions ($Features|Where-Object key -eq $tool).extensions)
}
$officeCatalog=($Features|Where-Object key -eq 'associations').ieumOffice
$FileTypes['ieum']=@(ConvertTo-WingExtensions $officeCatalog.extensions)
# Installed for every user of this PC, or for this user only.
$IeumExe=Join-Path $env:ProgramFiles 'IeumOffice\IeumOffice.exe'
$officeForUser=Join-Path $env:LOCALAPPDATA 'Programs\IeumOffice\IeumOffice.exe'
if(![IO.File]::Exists($IeumExe) -and [IO.File]::Exists($officeForUser)){$IeumExe=$officeForUser}
function Get-WingOfficeVersion {
  $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($IeumExe)
  [version]::new($v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart)
}
# IeumOffice opens the whole list from 0.14.4 on. An older one opens only what it registered.
function Get-WingOfficeTypes {
  if((Get-WingOfficeVersion) -ge [version]'0.14.4'){return $FileTypes['ieum']}
  $own=foreach($hive in 'HKLM:','HKCU:'){
    $key=Get-Item -LiteralPath "$hive\Software\IeumOffice\Capabilities\FileAssociations" -ErrorAction SilentlyContinue
    if($key){$key.GetValueNames()}
  }
  $FileTypes['ieum']|Where-Object {$_ -in $own}
}
function Test-WingFileTool($cfg,[string]$tool) {
  if($cfg.associations -ne '1'){return $false}
  if($tool -eq 'ieum'){return [IO.File]::Exists($IeumExe)}
  return ($cfg[$tool] -eq '1')
}
# The app of each type before Wing, and the choice that Wing made in its place.
$TypeReceipt=Join-Path $HomeDir 'default-apps-before.json'
$ChoiceReceipt=Join-Path $HomeDir 'default-apps-set.json'
# An earlier app that did not exist is null. 1.4.0 and 1.5.0 saved {} in its place.
function Read-WingReceipt([string]$file){
  $map=Read-WingRecord $file -Map
  if(!$map){return @{}}
  foreach($name in @($map.Keys)){if($map[$name] -isnot [string]){$map[$name]=$null}}
  $map
}
function Get-Choice([string]$Ext) {
  # (HKCU: goes through every neighbour of a missing key, which took 0.15 s for each type)
  $base="HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Ext"
  foreach($sub in 'UserChoiceLatest\ProgId','UserChoice'){
    $id=[Microsoft.Win32.Registry]::GetValue("$base\$sub",'ProgId',$null)
    if($id){return $id}
  }
}
function Save-Choices {
  # When upgrading, never replace the pre-install value of an existing type,
  # including an explicitly missing value. Add only newly supported types.
  $prior=Read-WingReceipt $TypeReceipt
  $changed=$false
  foreach($tool in $FileTypes.Keys){
    if($tool -eq 'ieum' -and ![IO.File]::Exists($IeumExe)){continue}
    foreach($ext in $FileTypes[$tool]){
      if($prior.Contains($ext)){continue}
      # Without a choice of the user, note the app that Windows opens anyway. A choice from an
      # earlier installation of Wing says nothing about the app before it.
      $id=Get-Choice $ext
      if(!$id -or $id -like 'AchmageWing.*'){$id=Get-WingEffectiveId $ext}
      if($id -like 'AchmageWing.*'){$id=$null}
      $prior[$ext]=if($id){$id}else{$null}
      $changed=$true
    }
  }
  if($changed){Write-WingText $TypeReceipt ($prior|ConvertTo-Json -Compress)}
}
function Save-WingChoices($extensions) {
  $made=Read-WingReceipt $ChoiceReceipt
  foreach($ext in $extensions){$made[$ext]=[string](Get-Choice $ext)}
  if($made.Count){Write-WingText $ChoiceReceipt ($made|ConvertTo-Json -Compress)}
}
# Types that still open where Wing put them. A choice that the user made later stays.
function Get-WingOwnChoices($keep=@{}) {
  $before=Read-WingReceipt $TypeReceipt
  $made=Read-WingReceipt $ChoiceReceipt
  foreach($tool in $FileTypes.Keys){
    if(Test-WingFileTool $keep $tool){continue}
    foreach($ext in $FileTypes[$tool]){
      $id=Get-Choice $ext
      if($id -eq "AchmageWing.$tool" -or ($tool -eq 'ieum' -and $id -like 'IeumOffice.*' -and $id -eq $made[$ext])){
        [pscustomobject]@{Extension=$ext;Id=$before[$ext]}
      }
    }
  }
}
# Recheck ownership and the saved target after every pause. Never extend an earlier list.
function Get-WingPendingRestore($entries,$keep){
  $targets=@{}
  foreach($entry in $entries){$targets[$entry.Extension]=$entry.Id}
  Get-WingOwnChoices $keep|Where-Object {
    $_.Id -and $targets[$_.Extension] -eq $_.Id -and !(Test-WingDefault $_)
  }
}
function Show-WingPendingRestore($entries,[bool]$retry){
  Add-Type -AssemblyName System.Windows.Forms
  $types=$entries.Extension -join ', '
  $message=Local-Label "Windows did not restore the previous apps for these file types.|다음 형식의 이전 기본 앱을 복원하지 못했습니다."
  $message+=[Environment]::NewLine+$types+[Environment]::NewLine+[Environment]::NewLine
  if($retry){
    $message+=Local-Label 'Try these types once more? Choose No to finish removing Wing. You can change the apps later in Settings > Apps > Default apps.|남은 형식을 한 번 더 복원할까요? 아니요를 선택하면 제거를 마칩니다. 나중에 설정 > 앱 > 기본 앱에서 변경할 수 있습니다.'
    return [Windows.Forms.MessageBox]::Show($message,'Achmage Wing','YesNo','Question','Button2') -eq 'Yes'
  }
  $message+=Local-Label 'Removal will finish. Choose the apps in Settings > Apps > Default apps.|제거를 마칩니다. 설정 > 앱 > 기본 앱에서 사용할 앱을 선택하세요.'
  [void][Windows.Forms.MessageBox]::Show($message,'Achmage Wing','OK','Information')
}
# After Wing unregisters, most types return by themselves. A failed choice must not prevent removal.
function Restore-WingChoices($keep=@{}) {
  $todo=@(Get-WingOwnChoices $keep|Where-Object {$_.Id -and !(Test-WingDefault $_)})
  if(!$todo.Count -or $Silent){return}
  Write-WingStep "Returning $($todo.Count) file types to their earlier apps. App chooser windows open for a moment.|파일 형식 $($todo.Count)개를 이전 앱으로 되돌립니다. 앱 선택 창이 잠깐씩 열립니다."
  try{Set-WingDefaults $todo;return}
  catch{Write-WingStep ((Local-Label 'Windows picks the app for these types from now on|이 형식은 Windows 기본값으로 열립니다')+': '+$_.Exception.Message)}
  if(!$ReviewRemoval){return}
  try{
    if((Get-WingDefaultMethod) -ne 'settings'){return}
    $left=@(Get-WingPendingRestore $todo $keep)
    if(!$left.Count -or !(Show-WingPendingRestore $left $true)){return}
    $left=@(Get-WingPendingRestore $left $keep)
    if(!$left.Count){return}
    try{Set-WingDefaults $left}catch{Write-WingStep $_.Exception.Message}
    $left=@(Get-WingPendingRestore $left $keep)
    if($left.Count){Show-WingPendingRestore $left $false}
  }catch{Write-WingStep $_.Exception.Message}
}
function Assert-RegistrationFree($cfg){
  if($cfg.associations -ne '1'){return}
  foreach($tool in $FileTypes.Keys){
    if(!(Test-WingFileTool $cfg $tool)){continue}
    $id="AchmageWing.$tool"
    $cap="Software\Achmage\Wing\Capabilities\$tool"
    $registered=Get-Item -LiteralPath 'HKCU:\Software\RegisteredApplications' -ErrorAction SilentlyContinue
    foreach($name in $id,(Get-WingAppTitle $tool)){
      $current=if($registered){$registered.GetValue($name)}
      if($null -ne $current -and $current -ne $cap){throw "Registration already exists: $name"}
    }
    if(!(Test-WingOwnClass $tool)){throw "Registration already exists: $id"}
  }
}
function Wait-WingExit {
  for($i=0;$i -lt 50;$i++){
    $owned=@(Get-Inventory | Where-Object Name -In 'smooth','leopardwm','leopardwm-watchdog','lwm','leopardwm-cli')
    if(!$owned.Count){return}
    Start-Sleep -Milliseconds 100
  }
  throw 'Desktop processes are still active. Wing files retained.'
}
function Clear-NameIndex {
  $files=Join-Path $HomeDir 'files'
  $index=Join-Path $files 'index'
  foreach($dir in $HomeDir,$files,$index){
    if(!(Test-Path -LiteralPath $dir -PathType Container)){return}
    if(([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Unexpected link in index path.'}
  }
  foreach($file in Get-ChildItem -LiteralPath $index -File -Force){
    if($file.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
    if($file.Name -eq 'left-out.txt' -or $file.Name -match '^[^\\/:]+\.rf(idx|pos|pos\.tmp)$'){
      [IO.File]::Delete($file.FullName)
    }
  }
  if(!(Get-ChildItem -LiteralPath $index -Force)){[IO.Directory]::Delete($index)}
}
# Files that Wing made, one pattern for each folder. Settings of its apps and unknown files stay.
$WingRecords=[ordered]@{
  ''='^(health|session-(report|active)|login-samples|explorer-(trend|guard|live)|ram-guard|benchmark|care-dropbox-last|memory-(decision|request)|stacked-lab-state)\.json$|^(maintenance(\.old)?|keys)\.log$|^(maintenance\.paused|handoff\.pending|care\.lock|care-dropbox\.enabled|search-pending|defaults-once|power-mode(\.previous)?|power-user\.json\.previous|power\.lock|setup-error\.txt)$'
  'history'='^(raw-\d{4}|hour-\d{3}|summary|live|baseline|auto-baseline|after-boot|explorer-live)\.json$'
  'benchmarks'='^\d+\.json$'
  'files'='^(rustyfiles\.log|foldersizes\.bin|gpu-device-ms)$'
  'files\thumbcache'='^[0-9a-f]{32}\.rft$'
}
function Clear-WingRecords($records=$WingRecords) {
  foreach($name in $records.Keys){
    $folder=if($name){Join-Path $HomeDir $name}else{$HomeDir}
    if(!(Test-Path -LiteralPath $folder -PathType Container) -or ([IO.File]::GetAttributes($folder) -band [IO.FileAttributes]::ReparsePoint)){continue}
    foreach($file in @(Get-ChildItem -LiteralPath $folder -File -Force -Recurse:($name -eq 'files\thumbcache'))){
      if($file.Name -match $records[$name] -and !($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){[IO.File]::Delete($file.FullName)}
    }
    if($name){Clear-WingEmpty $folder}
  }
}
# Windows does not delete the working folder of a running program. Empty, it is in nobody's way.
function Remove-WingEmpty([string]$folder) {
  if([IO.Directory]::Exists($folder) -and ![IO.Directory]::GetFileSystemEntries($folder).Length){try{[IO.Directory]::Delete($folder)}catch{}}
}
function Clear-WingEmpty([string]$folder) {
  foreach($sub in @(Get-ChildItem -LiteralPath $folder -Directory -Force -Recurse|Sort-Object {$_.FullName.Length} -Descending|ForEach-Object FullName)+$folder){Remove-WingEmpty $sub}
}
function Clear-WingAppSettings {
  if(![IO.Directory]::Exists($HomeDir) -or ([IO.File]::GetAttributes($HomeDir) -band [IO.FileAttributes]::ReparsePoint)){return}
  $settings=[ordered]@{
    'smooth'=@('config.toml','screen.json','taskbar.txt','update.json')
    'files'=@('settings.toml','tags.json','layouts.json','folder_history.json','arrivals.json')
    'argus\roaming\dev.argus.taskmanager'=@('settings.json','preferences.json')
  }
  foreach($name in $settings.Keys){
    $folder=$HomeDir
    foreach($part in $name.Split('\')){
      $folder=Join-Path $folder $part
      if(![IO.Directory]::Exists($folder) -or ([IO.File]::GetAttributes($folder) -band [IO.FileAttributes]::ReparsePoint)){$folder=$null;break}
    }
    if(!$folder){continue}
    foreach($leaf in $settings[$name]){
      $file=Join-Path $folder $leaf
      if([IO.File]::Exists($file) -and !([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint)){[IO.File]::Delete($file)}
    }
    while($folder -ne $HomeDir -and ![IO.Directory]::GetFileSystemEntries($folder).Length){
      try{[IO.Directory]::Delete($folder)}catch [IO.IOException]{break}
      $folder=[IO.Path]::GetDirectoryName($folder)
    }
  }
}
# Keep setup.log when a failed setup rolls back. Uninstall.exe deletes it on success.
function Clear-WingHome([bool]$all) {
  if($all){Clear-WingAppSettings}
  foreach($folder in $HomeDir,(Split-Path $HomeDir -Parent)){Remove-WingEmpty $folder}
}
function Remove-Integrations {
  Write-WingStep 'Restoring the earlier desktop.|이전 바탕 화면으로 되돌립니다.'
  Assert-AppsClosed
  # Ask for the approval before anything changes. Refusing it leaves Wing as it was.
  $vendor=if(Test-Path -LiteralPath (Join-Path $HomeDir 'vendors.enabled')){'vendors-off'}else{'keep'}
  $edge='keep'
  $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  if((Get-ItemProperty -LiteralPath 'HKLM:\Software\Achmage\WingIntegrations' -ErrorAction SilentlyContinue)."EdgeMode_$sid"){$edge='normal'}
  Sync-WingMachine $false $false $vendor $edge
  if($vendor -eq 'vendors-off'){[IO.File]::Delete((Join-Path $HomeDir 'vendors.enabled'))}
  if(Test-Path -LiteralPath (Join-Path $HomeDir 'power-mode')){& "$Root\power.ps1" -Action restore-user | Out-Null}
  if (Test-Path -LiteralPath (Join-Path $HomeDir 'diet')) {
    & $Aw diet restore --json | Out-Null
    if ($LASTEXITCODE) {throw 'Diet recovery incomplete. The installed app and recovery records were kept.'}
  }
  Stop-Session $false $true
  if(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue){
    & $Aw __remove
    if($LASTEXITCODE){throw 'Wing maintenance removal incomplete'}
  }
  Wait-WingExit
  Assert-AppsClosed
  Unregister-Apps
  Restore-WingChoices
  Clear-NameIndex
  $cloudMarker=Join-Path $HomeDir 'wing-cloud-11.json'
  $cloudSettings=Join-Path $HomeDir 'files\settings.toml'
  if([IO.File]::Exists($cloudMarker)){
    # Wing writes no other line than this one, so its record need not be readable.
    $line="index_clouds = ['"+(Join-Path $env:USERPROFILE 'Dropbox')+"']"
    if([IO.File]::Exists($cloudSettings)){
      $text=[IO.File]::ReadAllText($cloudSettings)
      if(($text -split '\r?\n') -ccontains $line){Write-WingText $cloudSettings ($text.Replace($line,'index_clouds = []'))}
    }
    [IO.File]::Delete($cloudMarker)
  }
  Remove-WingPath
  foreach($p in $SettingsFile,$TypeReceipt,$ChoiceReceipt){
    if(Test-Path -LiteralPath $p){[IO.File]::Delete($p)}
  }
  foreach($layout in 'single','side','stacked'){
    $f=Join-Path $HomeDir ('profile-'+$layout+'.toml')
    if(Test-Path -LiteralPath $f){[IO.File]::Delete($f)}
  }
  Clear-WingRecords
}

# One receipt per install. Only unclaimed file-system verbs are eligible.
# A third-party handler or a later user edit always wins.
function Notify-WingShell {
  if(!('Wing.ShellChange' -as [type])){
    Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; namespace Wing { public static class ShellChange { [DllImport("shell32.dll")] public static extern void SHChangeNotify(uint e,uint f,IntPtr a,IntPtr b); } }'
  }
  [Wing.ShellChange]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
}
function Get-FolderBase { 'HKCU:\Software\Classes' }
function Remove-WingDefault([string]$keyPath){
  if(!$keyPath.StartsWith('HKCU:\Software\', [StringComparison]::OrdinalIgnoreCase)){throw 'Unexpected shell key'}
  $handle=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($keyPath.Substring(6),$true)
  if($handle){try{$handle.DeleteValue('',$false)}finally{$handle.Dispose()}}
}
function Get-OldFolderCommand { '"'+$Bar+'" --wing files "%1\."' }
function Get-FolderCommand { '"'+(Join-Path $Root 'launchers\Wing Files.exe')+'" "%1\."' }
function Repair-WingFolders($receipt,$saved){
  $current=Get-FolderCommand
  if($saved.command -cnotin @($current,(Get-OldFolderCommand))){throw 'Unexpected folder ownership'}
  $base=Get-FolderBase
  $changed=$false;$conflict=$false
  foreach($row in $saved.entries){
    if($row.class -cnotin 'Directory','Drive'){throw 'Unrecognized folder route'}
    $shell="$base\$($row.class)\shell"
    $path="$shell\open\command"
    $verb=Get-Item -LiteralPath $shell -ErrorAction SilentlyContinue
    $cmd=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if(($verb -and $verb.GetValue('') -notin @($null,'','open',$row.before)) -or
       ($cmd -and ($cmd.GetValue('') -notin @($null,'',$saved.command,$current) -or $cmd.GetValue('DelegateExecute')))){
      $conflict=$true;continue
    }
    if(!$cmd -or !$cmd.GetValue('')){
      $machine=Get-Item -LiteralPath "HKLM:\Software\Classes\$($row.class)\shell\open\command" -ErrorAction SilentlyContinue
      if($machine -and $machine.GetValue('')){$conflict=$true;continue}
    }
    if(!$cmd){New-WingKey $path}
    if(!$cmd -or $cmd.GetValue('') -cne $current){Set-Item -LiteralPath $path -Value $current;$changed=$true}
    if(!$verb -or $verb.GetValue('') -cne 'open'){Set-Item -LiteralPath $shell -Value 'open';$changed=$true}
  }
  if($saved.command -cne $current){$saved.command=$current;Write-WingText $receipt ($saved|ConvertTo-Json -Depth 5 -Compress)}
  if($changed){Notify-WingShell}
  if($conflict){Write-Warning 'Kept a folder action changed outside Wing'}
}
function Set-WingFolders($c) {
  if($c.associations -ne '1' -or $c.files -ne '1'){Undo-WingFolders;return}
  if(!(Test-Path -LiteralPath "$Root\launchers\Wing Files.exe" -PathType Leaf) -or !(Test-Path -LiteralPath "$Root\files\rustyfiles.exe" -PathType Leaf)){throw 'Missing Wing folder handler'}
  $receipt=Join-Path $HomeDir 'folder-owner.json'
  $saved=Read-WingRecord $receipt
  if($saved){Repair-WingFolders $receipt $saved;return}
  $command=Get-FolderCommand
  $base=Get-FolderBase
  $owned=@()
  foreach($cls in 'Directory','Drive'){
    $path="$base\$cls\shell"
    $key=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    $before=if($key){$key.GetValue('',$null)}else{$null}
    $mine=Get-Item -LiteralPath "$path\open\command" -ErrorAction SilentlyContinue
    if($mine -and $mine.GetValue('') -cin @($command,(Get-OldFolderCommand))){
      # Our own entry whose record is lost. What was there before is no longer known.
      if(($before -and $before -ne 'open') -or $mine.GetValue('DelegateExecute')){continue}
      $owned+=[ordered]@{class=$cls;hadDefault=$false;before=$null;hadShell=$false;hadClass=$false}
      continue
    }
    if($before -and $before -notin 'none','open'){continue}
    if(Test-Path -LiteralPath "$path\open"){continue}
    $machine=Get-Item -LiteralPath "HKLM:\Software\Classes\$cls\shell" -ErrorAction SilentlyContinue
    if($machine -and ($machine.GetValue('','') -notin '','open','none' -or $machine.GetSubKeyNames() -contains 'open')){continue}
    $owned+=[ordered]@{class=$cls;hadDefault=($null -ne $before);before=$before;hadShell=($null -ne $key);hadClass=(Test-Path -LiteralPath "$base\$cls")}
  }
  if(!$owned.Count){return}
  Write-WingText $receipt (@{command=$command;entries=$owned}|ConvertTo-Json -Depth 4 -Compress)
  try{
    foreach($row in $owned){
      $path="$base\$($row.class)\shell"
      New-WingKey "$path\open\command"
      Set-Item -LiteralPath "$path\open\command" -Value $command
      Set-Item -LiteralPath $path -Value 'open'
    }
    Notify-WingShell
  }catch{Undo-WingFolders;throw}
}
# The exact command says what belongs to Wing. The record only adds what was there before.
function Undo-WingFolders {
  $receipt=Join-Path $HomeDir 'folder-owner.json'
  $saved=Read-WingRecord $receipt
  $ours=@((Get-FolderCommand),(Get-OldFolderCommand))
  $base=Get-FolderBase
  $changed=$false
  foreach($cls in 'Directory','Drive'){
    $path="$base\$cls\shell"
    $cmd=Get-Item -LiteralPath "$path\open\command" -ErrorAction SilentlyContinue
    if(!$cmd -or $cmd.GetValue('') -cnotin $ours){continue}
    $changed=$true
    $row=@($saved.entries|Where-Object {$_.class -ceq $cls})[0]
    $key=Get-Item -LiteralPath $path
    if($key.GetValue('') -ceq 'open'){
      # 1.4.0 and 1.5.0 saved {} for a value that did not exist. As text it is empty.
      if($row.hadDefault -and [string]$row.before -in '','none','open'){Set-Item -LiteralPath $path -Value ([string]$row.before)}
      else{ Remove-WingDefault $path }
    }
    Remove-WingDefault "$path\open\command"
    $prune=@("$path\open\command","$path\open")
    if(!$row.hadShell){$prune+=$path}
    if(!$row.hadClass){$prune+="$base\$cls"}
    foreach($leaf in $prune){
      $k=Get-Item -LiteralPath $leaf -ErrorAction SilentlyContinue
      if($k -and !$k.SubKeyCount -and !$k.ValueCount){Remove-Item -LiteralPath $leaf -Confirm:$false}
    }
  }
  if([IO.File]::Exists($receipt)){[IO.File]::Delete($receipt)}
  if($changed){Notify-WingShell}
}
