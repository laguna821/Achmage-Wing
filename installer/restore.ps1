# Reversible integration. UserChoice is read only, including when this script runs elevated.
$FileTypes=[ordered]@{note=@('.txt','.log');photo=@('.jpg','.jpeg','.png','.bmp');media=@('.mp4','.mp3','.wav')}
$TypeReceipt=Join-Path $HomeDir 'default-apps-before.json'
function Get-Choice([string]$Ext) {
  $base="HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Ext"
  foreach($sub in 'UserChoiceLatest\ProgId','UserChoice'){
    $item=Get-ItemProperty -LiteralPath "$base\$sub" -ErrorAction SilentlyContinue
    if($item.ProgId){return $item.ProgId}
  }
}
function Save-Choices {
  if(Test-Path -LiteralPath $TypeReceipt){return}
  $prior=@{}
  foreach($tool in $FileTypes.Keys){
    foreach($ext in $FileTypes[$tool]){$prior[$ext]=Get-Choice $ext}
  }
  Write-WingText $TypeReceipt ($prior|ConvertTo-Json -Compress)
}
function Get-DefaultsToRestore($keep=@{}) {
  $before=if(Test-Path -LiteralPath $TypeReceipt){[IO.File]::ReadAllText($TypeReceipt)|ConvertFrom-Json}
  foreach($tool in $FileTypes.Keys){
    if($keep.associations -eq '1' -and $keep[$tool] -eq '1'){continue}
    foreach($ext in $FileTypes[$tool]){
      if((Get-Choice $ext) -eq "AchmageWing.$tool"){
        $prior=if($before -and $before.$ext){$before.$ext}else{Local-Label 'Choose an app|앱 선택'}
        "$ext    $prior"
      }
    }
  }
}
function Confirm-DefaultSwitch($keep=@{}) {
  $pending=@(Get-DefaultsToRestore $keep)
  if(!$pending.Count){return}
  Add-Type -AssemblyName System.Windows.Forms
  $prompt=Local-Label 'Choose another app in Windows for these extensions, then retry. Previous choices are shown where known.|Windows 기본 앱에서 아래 확장자의 앱을 다시 선택한 후 재시도하세요. 기록된 이전 연결을 함께 표시합니다.'
  $nl=[Environment]::NewLine
  Start-Process 'ms-settings:defaultapps'
  while($pending.Count){
    $a=[Windows.Forms.MessageBox]::Show(($prompt+$nl+$nl+($pending -join $nl)),'Achmage Wing','RetryCancel','Information')
    if($a -ne 'Retry'){throw 'Default app selection is still pending. Wing remains installed.'}
    $pending=@(Get-DefaultsToRestore $keep)
  }
}
function Assert-RegistrationFree($cfg){
  if($cfg.associations -ne '1'){return}
  foreach($tool in $FileTypes.Keys){
    if($cfg[$tool] -ne '1'){continue}
    $id="AchmageWing.$tool"
    $cap="Software\Achmage\Wing\Capabilities\$tool"
    $value=(Get-ItemProperty -LiteralPath 'HKCU:\Software\RegisteredApplications' -Name $id -ErrorAction SilentlyContinue).$id
    $key=Get-Item -LiteralPath "HKCU:\Software\Classes\$id\shell\open\command" -ErrorAction SilentlyContinue
    if($value -eq $cap -and $key -and $key.GetValue('') -eq ('"'+$Aw+'" '+$tool+' "%1"')){continue}
    if($value -or (Test-Path -LiteralPath "HKCU:\$cap") -or (Test-Path -LiteralPath "HKCU:\Software\Classes\$id")){
      throw "Registration already exists: $id"
    }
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
function Remove-Integrations {
  Assert-AppsClosed
  Confirm-DefaultSwitch
  Stop-Session $false $true
  Wait-WingExit
  Assert-AppsClosed
  Unregister-Apps
  Clear-NameIndex
  Remove-WingPath
  foreach($p in $SettingsFile,$TypeReceipt){
    if(Test-Path -LiteralPath $p){[IO.File]::Delete($p)}
  }
  foreach($layout in 'single','side','stacked'){
    $f=Join-Path $HomeDir ('profile-'+$layout+'.toml')
    if(Test-Path -LiteralPath $f){[IO.File]::Delete($f)}
  }
}
