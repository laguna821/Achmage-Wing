function Get-WingAppTitle([string]$tool){
  @{note='Wing Notepad';photo='Wing PhotoView';media='Wing Media Player';ieum='Wing IeumOffice'}[$tool]
}
function Get-WingOpenCommand([string]$tool){
  if($tool -eq 'ieum'){return '"'+$IeumExe+'" "%1"'}
  $file=Join-Path $Root ('launchers\'+(Get-WingAppTitle $tool)+'.exe')
  '"'+$file+'" "%1"'
}
function Set-WingOpenWith([string]$ext,[string]$id,[bool]$register){
  $user=[Microsoft.Win32.Registry]::CurrentUser
  $name="Software\Classes\$ext\OpenWithProgids"
  $key=if($register){$user.CreateSubKey($name)}else{$user.OpenSubKey($name,$true)}
  if(!$key){return}
  try{
    if($key.GetValueNames() -contains $id){
      if($key.GetValueKind($id) -ne 'None' -or $key.GetValue($id).Length -ne 0){return}
      if(!$register){$key.DeleteValue($id,$false)}
    }elseif($register){$key.SetValue($id,[byte[]]@(),[Microsoft.Win32.RegistryValueKind]::None)}
  }finally{$key.Dispose()}
}
function Get-WingTypeId([string]$tool,[string]$ext) {
  # A second ProgID for the same app can turn Windows' unambiguous fallback
  # into an app chooser. Reference the installed handler without changing it.
  if($tool -eq 'ieum'){
    $list=Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$ext\OpenWithProgids" -ErrorAction SilentlyContinue
    if($list){
      foreach($native in $list.GetValueNames()){
        if($native -notmatch '^IeumOffice\.[a-z0-9]+$'){continue}
        $handler=Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$native\shell\open\command" -ErrorAction SilentlyContinue
        if($handler -and $handler.GetValue('') -in @(('"'+$IeumExe+'" "%1"'),($IeumExe+' "%1"'))){return $native}
      }
    }
  }
  "AchmageWing.$tool"
}
function Test-WingOfferHandler([string]$tool,[string]$ext,[string]$id) {
  if($id -ine "AchmageWing.$tool"){return $false}
  if($tool -ne 'ieum'){return $true}
  $previous=Get-Item -LiteralPath "HKCU:\Software\Classes\$ext" -ErrorAction SilentlyContinue
  if($previous -and $previous.GetValue('') -and $previous.GetValue('') -ne $id -and !(Get-Choice $ext)){
    # Preserve a user's pre-existing extension handler, including templates.
    return $false
  }
  return $true
}
# The bundled WinRust Notepad previously registered WinRustText (common/src/assoc.rs).
# Restore only a missing registration for an existing choice. Never claim an extension.
function Get-WingTextClassRoot { 'HKCU:\Software\Classes\WinRustText' }
function Test-WingTextClassPresent { Test-Path -LiteralPath 'Registry::HKEY_CLASSES_ROOT\WinRustText' }
function Sync-WingTextClass($options){
  $path=Get-WingTextClassRoot
  $command=Get-WingOpenCommand 'note'
  $existing=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
  if(Test-WingFileTool $options 'note'){
    if($existing -or (Test-WingTextClassPresent)){return}
    if((Get-Choice '.txt') -ne 'WinRustText' -and (Get-Choice '.log') -ne 'WinRustText'){return}
    # The old class was shared by other extensions. Do not reroute any of them.
    foreach($ext in '.ini','.cfg','.env','.md','.markdown'){
      if((Get-Choice $ext) -eq 'WinRustText'){return}
    }
    if(!(Test-Path -LiteralPath (Join-Path $Root 'launchers\Wing Notepad.exe') -PathType Leaf)){return}
    [void](New-Item -Path $path -ErrorAction Stop)
    [void](New-ItemProperty -LiteralPath $path -Name 'AchmageWingOwner' -Value $command)
    [void](New-Item -Path "$path\shell\open\command" -Force)
    Set-Item -LiteralPath "$path\shell\open\command" -Value $command
    return
  }
  if(!$existing -or $existing.GetValue('AchmageWingOwner') -cne $command){return}
  # Preserve a later independent installation or any additional registrations.
  $expected=@{'shell'='open';'shell\open'='command';'shell\open\command'=''}
  if($existing.ValueCount -ne 1 -or $existing.SubKeyCount -ne 1 -or $existing.GetSubKeyNames()[0] -ine 'shell'){return}
  foreach($name in $expected.Keys){
    $key=Get-Item -LiteralPath "$path\$name" -ErrorAction SilentlyContinue
    if(!$key){return}
    if($expected[$name]){
      if($key.ValueCount -or $key.SubKeyCount -ne 1 -or $key.GetSubKeyNames()[0] -ine $expected[$name]){return}
    }elseif($key.SubKeyCount -or $key.ValueCount -ne 1 -or $key.GetValue('') -cne $command){return}
  }
  foreach($key in "$path\shell\open\command","$path\shell\open","$path\shell",$path){
    Remove-Item -LiteralPath $key -ErrorAction Stop
  }
}
# Older installs sent double-clicks to an already running Smooth window.
# Only migrate those exact commands, never a user-selected handler or ProgID.
function Repair-WingOpenCommands($options){
  if($options.associations -ne '1'){return}
  $changed=$false
  foreach($tool in 'media','note','photo'){
    if(!(Test-WingFileTool $options $tool)){continue}
    $path="HKCU:\Software\Classes\AchmageWing.$tool\shell\open\command"
    $key=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if(!$key -or $key.GetValue('') -ine ('"'+$Root+'\bar\smooth.exe" --wing '+$tool+' "%1"')){continue}
    $app=Join-Path $Root ('launchers\'+(Get-WingAppTitle $tool)+'.exe')
    if(![IO.File]::Exists($app)){continue}
    Set-Item -LiteralPath $path -Value (Get-WingOpenCommand $tool)
    $changed=$true
  }
  if($changed){Notify-WingShell}
}
function Register-Apps($c){
  $map=$FileTypes
  foreach($tool in $map.Keys){
    $id="AchmageWing.$tool"
    $classes="HKCU:\Software\Classes\$id"
    $cap="Software\Achmage\Wing\Capabilities\$tool"
    if(!(Test-WingFileTool $c $tool)){continue}
    $title=Get-WingAppTitle $tool
    $icon=if($tool -eq 'ieum'){"$IeumExe,0"}elseif($tool -eq 'photo'){"$Root\apps\photoview.exe,0"}else{"$Root\apps\wintools.exe,0"}
    foreach($key in "$classes\shell\open\command","$classes\Application","$classes\DefaultIcon","HKCU:\$cap\FileAssociations"){
      if(!(Test-Path -LiteralPath $key)){[void](New-Item -Path $key -Force)}
    }
    Set-Item -LiteralPath "$classes\shell\open\command" -Value (Get-WingOpenCommand $tool)
    Set-Item -LiteralPath "$classes\DefaultIcon" -Value $icon
    Set-Item -LiteralPath $classes -Value $title
    foreach($key in "$classes\Application","HKCU:\$cap"){
      [void](New-ItemProperty -LiteralPath $key -Name ApplicationName -Value $title -Force)
      [void](New-ItemProperty -LiteralPath $key -Name ApplicationIcon -Value $icon -Force)
    }
    [void](New-ItemProperty -LiteralPath "HKCU:\$cap" -Name ApplicationDescription -Value "Open with Achmage Wing $tool" -Force)
    foreach($ext in $map[$tool]){
      $typeId=Get-WingTypeId $tool $ext
      [void](New-ItemProperty -LiteralPath "HKCU:\$cap\FileAssociations" -Name $ext -Value $typeId -Force)
      Set-WingOpenWith $ext $id (Test-WingOfferHandler $tool $ext $typeId)
    }
    if(!(Test-Path 'HKCU:\Software\RegisteredApplications')){[void](New-Item -Path 'HKCU:\Software\RegisteredApplications')}
    $registered='HKCU:\Software\RegisteredApplications'
    [void](New-ItemProperty -LiteralPath $registered -Name $title -Value $cap -Force)
    if((Get-Item $registered).GetValue($id) -eq $cap){Remove-ItemProperty -LiteralPath $registered -Name $id}
  }
  Sync-WingTextClass $c
  Notify-WingShell
}
function Unregister-Apps($keep=@{}) {
  if(!(Test-WingFileTool $keep 'note')){Sync-WingTextClass $keep}
  foreach($tool in $FileTypes.Keys){
    if(Test-WingFileTool $keep $tool){continue}
    $id="AchmageWing.$tool"
    $cap="Software\Achmage\Wing\Capabilities\$tool"
    $registered=Get-Item -LiteralPath 'HKCU:\Software\RegisteredApplications' -ErrorAction SilentlyContinue
    if(!$registered){continue}
    $ours=@($id,(Get-WingAppTitle $tool))|Where-Object {$registered.GetValue($_) -eq $cap}
    if(!$ours){continue}
    $key=Get-Item -LiteralPath "HKCU:\Software\Classes\$id\shell\open\command" -ErrorAction SilentlyContinue
    if(!$key -or $key.GetValue('') -notin @(('"'+$Aw+'" '+$tool+' "%1"'),('"'+$Bar+'" --wing '+$tool+' "%1"'),(Get-WingOpenCommand $tool))){continue}
    foreach($ext in $FileTypes[$tool]){Set-WingOpenWith $ext $id $false}
    foreach($entry in $ours){Remove-ItemProperty -LiteralPath 'HKCU:\Software\RegisteredApplications' -Name $entry}
    Remove-Item -LiteralPath "HKCU:\Software\Classes\$id" -Recurse
    Remove-Item -LiteralPath "HKCU:\$cap" -Recurse
  }
  Notify-WingShell
}
function Test-WingDefaultAutomationSupported {
  try{return ([int](Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber -ErrorAction Stop) -ge 17763)}
  catch{return $false}
}
function Test-WingModernDefaultPage {
  # Windows 10 has a different chooser and no per-app Settings deep links.
  try{
    $build=Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber -ErrorAction Stop
    return ([int]$build -ge 22000)
  }catch{return $false}
}
# Windows Settings is the decision point for an existing user account.
# Group only unresolved extensions and use the machine registration where it exists.
function Get-WingDefaultGroups($rows,$nativeTypes) {
  $modern=(Test-WingDefaultAutomationSupported) -and (Test-WingModernDefaultPage)
  foreach($row in $rows){
    if(!$row.Pending.Count){continue}
    $title=Get-WingAppTitle $row.Tool
    if(!$modern){
      [pscustomobject]@{Name=$title;Types=$row.Pending;Uri='ms-settings:defaultapps'}
      continue
    }
    if($row.Tool -eq 'ieum'){
      $native=@($row.Pending|Where-Object {$_ -in $nativeTypes})
      $extra=@($row.Pending|Where-Object {$_ -notin $nativeTypes})
      if($native.Count){
        [pscustomobject]@{Name='IeumOffice';Types=$native;Uri='ms-settings:defaultapps?registeredAppMachine=IeumOffice'}
      }
      if($extra.Count){
        [pscustomobject]@{Name=(Local-Label 'IeumOffice · search by extension|이음오피스 · 확장자 검색');Types=$extra;Uri='ms-settings:defaultapps'}
      }
    }else{
      [pscustomobject]@{Name=$title;Types=$row.Pending;Uri=('ms-settings:defaultapps?registeredAppUser='+[Uri]::EscapeDataString($title))}
    }
  }
}
function Get-WingDefaultReport($cfg) {
  $native=@()
  $reg=Get-Item -LiteralPath 'HKLM:\Software\RegisteredApplications' -ErrorAction SilentlyContinue
  if($reg -and $reg.GetValue('IeumOffice') -eq 'Software\IeumOffice\Capabilities'){
    $cap=Get-Item -LiteralPath 'HKLM:\Software\IeumOffice\Capabilities\FileAssociations' -ErrorAction SilentlyContinue
    if($cap){$native=$cap.GetValueNames()}
  }
  $rows=@(Get-WingDefaultState $cfg)
  $groups=@(Get-WingDefaultGroups $rows $native)
  $count=0;$pending=0
  foreach($row in $rows){$count+=$row.Count;$pending+=$row.Pending.Count}
  [pscustomobject]@{Total=$count;Pending=$pending;Groups=$groups}
}
function Set-WingDefaultReview($view,$report) {
  $view.Summary.Text=if(!$report.Total){
    Local-Label 'No file types enabled|사용 중인 파일 연결이 없습니다'
  }else{
    (Local-Label '{0} of {1} set    ·    {2} remaining|{1}개 중 {0}개 연결됨    ·    {2}개 남음') -f ($report.Total-$report.Pending),$report.Total,$report.Pending
  }
  $modern=Test-WingDefaultAutomationSupported
  $view.Hint.Text=if($report.Pending -and !$modern){
    Local-Label 'Open Settings, select Choose default apps by file type, then recheck here.|설정 열기를 누르고 파일 형식별 기본 앱 선택에서 아래 확장자를 연결한 뒤 다시 확인하세요.'
  }elseif($report.Pending){
    Local-Label 'Apply the listed defaults in Windows Settings. Switching away stops automatic selection.|자동 연결을 누르면 아래 형식의 기본 앱을 Windows 설정에서 변경합니다. 다른 창으로 전환하면 중지됩니다.'
  }elseif($report.Total){
    Local-Label 'All enabled file types now open in the selected apps.|사용 중인 파일 형식이 모두 지정한 앱에 연결됐습니다.'
  }else{Local-Label 'Enable folder and file associations in Wing settings.|Wing 설정에서 폴더와 파일 연결을 켜세요.'}
  $view.AutoButton.Enabled=($modern -and $report.Pending -gt 0)
  $view.AutoButton.Visible=$modern
  $view.CloseButton.Text=if($report.Pending){Local-Label 'Later|나중에'}else{Local-Label 'Close|닫기'}
  for($i=0;$i -lt $view.Rows.Count;$i++){
    $item=$view.Rows[$i]
    $item.Panel.Visible=$i -lt $report.Groups.Count
    $item.Button.Tag=$null
    if($i -ge $report.Groups.Count){continue}
    $group=$report.Groups[$i]
    $item.Title.Text=$group.Name+'   ('+$group.Types.Count+')'
    $item.Types.Text=$group.Types -join '   '
    $item.Button.Tag=$group.Uri
  }
}
function New-WingDefaultReview {
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  [Windows.Forms.Application]::EnableVisualStyles()
  $form=New-Object Windows.Forms.Form
  $form.Text=Local-Label 'Achmage Wing · Windows defaults|Achmage Wing · Windows 기본 앱'
  $form.AutoScaleMode='Dpi';$form.StartPosition='CenterScreen';$form.FormBorderStyle='FixedDialog';$form.MaximizeBox=$false
  $form.Font=[Drawing.Font]::new('Segoe UI',10)
  $form.ClientSize=[Drawing.Size]::new(720,536)
  $summary=New-Object Windows.Forms.Label
  $summary.Font=[Drawing.Font]::new('Segoe UI',15,[Drawing.FontStyle]::Bold)
  $summary.SetBounds(22,17,675,37);$form.Controls.Add($summary)
  $hint=New-Object Windows.Forms.Label
  $hint.SetBounds(24,58,675,48);$form.Controls.Add($hint)
  $items=@(foreach($index in 0..3){
    $panel=New-Object Windows.Forms.Panel
    $panel.SetBounds(22,(106+91*$index),676,87);$form.Controls.Add($panel)
    $name=New-Object Windows.Forms.Label
    $name.Font=[Drawing.Font]::new($form.Font,[Drawing.FontStyle]::Bold)
    $name.SetBounds(2,1,520,25);$panel.Controls.Add($name)
    $types=New-Object Windows.Forms.Label
    $types.SetBounds(2,27,520,59);$panel.Controls.Add($types)
    $link=New-Object Windows.Forms.Button
    $link.SetBounds(535,12,136,37);$link.Text=Local-Label 'Open settings|설정 열기'
    $link.add_Click({
      if($this.Tag){
        try{Start-Process -FilePath $this.Tag}
        catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Achmage Wing')}
      }
    })
    $panel.Controls.Add($link)
    [pscustomobject]@{Panel=$panel;Title=$name;Types=$types;Button=$link}
  })
  $all=New-Object Windows.Forms.Button
  $all.Text=Local-Label 'All default apps|기본 앱 전체';$all.SetBounds(23,478,155,38)
  $all.add_Click({try{Start-Process -FilePath 'ms-settings:defaultapps'}catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Achmage Wing')}})
  $form.Controls.Add($all)
  $auto=New-Object Windows.Forms.Button
  $auto.Text=Local-Label 'Apply remaining defaults|남은 항목 자동 연결'
  $auto.SetBounds(190,478,227,38);$auto.DialogResult='Retry';$form.Controls.Add($auto)
  $again=New-Object Windows.Forms.Button
  $again.Text=Local-Label 'Recheck|다시 확인';$again.SetBounds(432,478,126,38);$form.Controls.Add($again)
  $close=New-Object Windows.Forms.Button
  $close.DialogResult='Cancel';$close.SetBounds(570,478,126,38);$form.Controls.Add($close)
  $form.CancelButton=$close
  [pscustomobject]@{Form=$form;Summary=$summary;Hint=$hint;Rows=$items;Recheck=$again;CloseButton=$close;AutoButton=$auto}
}
function Show-WingDefaultReview($options,[switch]$FirstRun,[switch]$AutoDefaults) {
  $run=$AutoDefaults.IsPresent -and (Test-WingDefaultAutomationSupported)
  do{
    $issue=$null
    if($run){
      try{Invoke-WingDefaultAutomation $options}
      catch{$issue=$_.Exception.Message;Write-Warning $issue}
    }
    $report=Get-WingDefaultReport $options
    if($FirstRun -and !$report.Pending){return}
    $view=New-WingDefaultReview
    try{
      Set-WingDefaultReview $view $report
      if($issue){
        $view.Hint.Text=Local-Label 'Stopped before finishing. Check the remaining items and retry or choose manually.|자동 연결이 중단됐습니다. 남은 항목을 확인한 뒤 다시 시도하거나 직접 선택하세요.'
      }
      $refresh={
        try{Set-WingDefaultReview $view (Get-WingDefaultReport (Read-Options))}
        catch{$view.Hint.Text=Local-Label 'Could not check associations. Try again.|기본 앱을 확인하지 못했습니다. 다시 확인을 눌러 주세요.'}
      }
      $view.Recheck.add_Click($refresh)
      $view.Form.add_Shown({$view.Form.add_Activated($refresh)})
      $run=($view.Form.ShowDialog() -eq 'Retry')
    }finally{$view.Form.Dispose()}
    if($run){$options=Read-Options}
  }while($run)
}
function Show-Settings($existing){
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  [Windows.Forms.Application]::EnableVisualStyles()
  $form=New-Object Windows.Forms.Form
  $form.Text='Achmage Wing'
  $form.AutoScaleMode='Dpi';$form.StartPosition='CenterScreen';$form.FormBorderStyle='FixedDialog';$form.MaximizeBox=$false
  $form.Font=[Drawing.Font]::new('Segoe UI',10)
  $form.ClientSize=[Drawing.Size]::new(664,589)
  $layout=Get-Layout
  $title=New-Object Windows.Forms.Label
  $title.Text='Achmage Wing     /     '+$layout
  $title.Font=[Drawing.Font]::new('Segoe UI',17,[Drawing.FontStyle]::Bold)
  $title.SetBounds(23,17,620,42);$form.Controls.Add($title)
  $subtitle=New-Object Windows.Forms.Label
  $subtitle.Text=Local-Label 'TXT and LOG use Notepad, Markdown uses IeumOffice when installed.|TXT·LOG는 WinRust 메모장으로, MD는 설치된 이음오피스로 연결합니다.'
  $subtitle.SetBounds(25,65,610,30);$form.Controls.Add($subtitle)
  $checks=@{};$i=0
  foreach($key in $Labels.Keys){
    $box=New-Object Windows.Forms.CheckBox
    $box.Text=Local-Label $Labels[$key]
    if($key -like 'key_*'){$box.Text+='  '+(Local-Label $Features[$i].detail)}
    $box.SetBounds((25+315*[int]([Math]::Floor($i/12))),(102+31*($i%12)),306,29)
    $box.Checked=(!$existing.ContainsKey($key) -or $existing[$key] -eq '1')
    $form.Controls.Add($box);$checks[$key]=$box;$i++
  }
  $automatic=New-Object Windows.Forms.CheckBox
  $automatic.Text=Local-Label 'Apply selected file associations in Windows Settings|선택한 기본 앱을 Windows 설정에서 자동 연결 (창 전환 시 중단)'
  $automatic.SetBounds(25,473,615,27)
  $canAuto=($Action -in 'configure','upgrade' -and (Test-WingDefaultAutomationSupported))
  $automatic.Visible=$canAuto
  $automatic.Checked=$canAuto
  $form.Controls.Add($automatic)
  $update={
    $automatic.Enabled=($canAuto -and $checks['associations'].Checked)
    foreach($key in $Needs.Keys){
      $allowed=$checks[$Needs[$key]].Checked
      if($key -in 'vertical','wheel' -and $layout -ne 'stacked'){$allowed=$false}
      $checks[$key].Enabled=$allowed
    }
  }
  foreach($name in ($Needs.Values|Sort-Object -Unique)){$checks[$name].add_CheckedChanged($update)}
  $checks['associations'].add_CheckedChanged($update)
  & $update
  $all=New-Object Windows.Forms.Button;$all.Text=Local-Label 'Select all|전체 선택'
  $all.SetBounds(25,503,98,38);$all.add_Click({foreach($cb in $checks.Values){$cb.Checked=$true}});$form.Controls.Add($all)
  $none=New-Object Windows.Forms.Button;$none.Text=Local-Label 'Clear all|선택 해제'
  $none.SetBounds(126,503,96,38);$none.add_Click({foreach($cb in $checks.Values){$cb.Checked=$false}});$form.Controls.Add($none)
  if($existing -and (Test-Path -LiteralPath "$Root\diet.ps1")){
    $review=New-Object Windows.Forms.Button;$review.Text=Local-Label 'Review|다이어트'
    $review.SetBounds(226,503,76,38)
    $saveRam=New-Object Windows.Forms.Button
    $saveRam.Text=Local-Label 'Power|절약'
    $saveRam.SetBounds(305,503,64,38)
    $saveRam.add_Click({Start-Process -FilePath $Aw -ArgumentList 'power panel' -WindowStyle Hidden})
    $form.Controls.Add($saveRam)
    $review.add_Click({Start-Process -FilePath $Aw -ArgumentList 'diet' -WindowStyle Hidden})
    $form.Controls.Add($review)
  }
  $cancel=New-Object Windows.Forms.Button;$cancel.Text=Local-Label 'Cancel|취소'
  $cancel.SetBounds(372,503,106,38);$cancel.DialogResult='Cancel';$form.Controls.Add($cancel)
  $ok=New-Object Windows.Forms.Button;$ok.Text=Local-Label 'Install and start|적용하고 시작'
  $ok.SetBounds(488,503,149,38);$ok.DialogResult='OK';$form.Controls.Add($ok)
  $form.AcceptButton=$ok;$form.CancelButton=$cancel
  $hint=New-Object Windows.Forms.Label;$hint.SetBounds(25,552,610,28)
  $hint.Text=Local-Label 'Argus replaces Task Manager for this PC. Search and Argus share one approval.|Argus는 이 PC의 작업 관리자를 대체합니다. 검색과 Argus는 한 번에 승인합니다.'
  $form.Controls.Add($hint)
  try{
    if($form.ShowDialog() -ne 'OK'){if($Action -in 'configure','upgrade'){exit 2};return}
    $autoRequested=($Action -in 'configure','upgrade' -and $automatic.Enabled -and $automatic.Checked)
    $c=@{layout=$layout}
    foreach($key in $Labels.Keys){$c[$key]=[string][int]($checks[$key].Checked -and $checks[$key].Enabled)}
  }finally{$form.Dispose()}
  if($Action -in 'configure','upgrade'){Initialize-WingCloudNames}
  Apply-Choices $c -AutoDefaults:$autoRequested
}
