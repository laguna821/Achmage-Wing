# Configuration runs in the signed-in session. Only the fixed SCM installer requests elevation.
function Get-WingShellRoutes {
  $exe='"'+(Join-Path $Root 'launchers\Wing Files.exe')+'" '
  [ordered]@{
    'Folder\shell\open\command'=($exe+'"%1"')
    'Folder\shell\explore\command'=($exe+'"%1"')
    'CLSID\{20D04FE0-3AEA-1069-A2D8-08002B30309D}\shell\open\command'=($exe+'shell:MyComputerFolder')
    'CLSID\{645FF040-5081-101B-9F08-00AA002F954E}\shell\open\command'=($exe+'shell:RecycleBinFolder')
  }
}
function Sync-WingShellRoutes([bool]$enable){
  $file=Join-Path $HomeDir 'wing-shell-11.json'
  $base=Get-FolderBase
  $all=Get-WingShellRoutes
  $before=Read-WingRecord $file
  if($before -and $before.root -ine $Root){throw 'Unknown shell route owner'}
  if($enable -and $before){
    $changed=$false
    foreach($row in $before.routes){
      $id=$row.id
      if(!$all.Contains($id)){throw 'Invalid shell route'}
      $path="$base\$id"
      $k=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
      if($k -and ($k.GetValue('') -or $k.GetValue('DelegateExecute'))){continue}
      $w=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($path.Substring(6))
      try{
        if(!$w.GetValue('') -and !$w.GetValue('DelegateExecute')){
          $w.SetValue('',$all[$id]);$w.SetValue('DelegateExecute','');$changed=$true
        }
      }finally{$w.Dispose()}
    }
    if($changed){Notify-WingShell}
    return
  }
  if(!$enable){
    # The exact command says what belongs to Wing, also when the record is lost.
    $rows=if($before){$before.routes}else{foreach($id in $all.Keys){@{id=$id;created=4}}}
    $changed=[IO.File]::Exists($file)
    foreach($row in $rows){
      $id=$row.id
      if(!$all.Contains($id)){throw 'Invalid shell route'}
      $k=Get-Item -LiteralPath "$base\$id" -ErrorAction SilentlyContinue
      if(!$k -or $k.GetValue('') -cne $all[$id]){continue}
      $changed=$true
      $k.Close()
      $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey(("$base\$id").Substring(6),$true)
      try{
        if($k.GetValue('') -ceq $all[$id]){
          $k.DeleteValue('', $false)
          if($k.GetValue('DelegateExecute',$null) -ceq ''){$k.DeleteValue('DelegateExecute',$false)}
        }
      }finally{$k.Close()}
      $path="$base\$id"
      for($n=0;$n -lt [math]::Min(4,[int]$row.created);$n++){
        $k=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
        if(!$k -or $k.ValueCount -or $k.SubKeyCount){break}
        $k.Close();Remove-Item -LiteralPath $path -Confirm:$false
        $path=Split-Path $path -Parent
      }
    }
    if([IO.File]::Exists($file)){[IO.File]::Delete($file)}
    if($changed){Notify-WingShell}
    return
  }
  $rows=@()
  foreach($id in $all.Keys){
    $path="$base\$id"
    $k=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if($k -and $k.GetValue('') -ceq $all[$id]){$rows+=@{id=$id;created=4}}
    if($k){continue}
    $n=0
    while($path -ne $base -and !(Test-Path -LiteralPath $path) -and $n -lt 4){
      $n++;$path=Split-Path $path -Parent
    }
    $rows+=@{id=$id;created=$n}
  }
  Write-WingText $file (@{root=$Root;routes=$rows}|ConvertTo-Json -Depth 5)
  try{
    foreach($row in $rows){
      $id=$row.id
      if(Test-Path -LiteralPath "$base\$id"){continue}
      $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey(("$base\$id").Substring(6))
      try{$k.SetValue('',$all[$id]);$k.SetValue('DelegateExecute','')}finally{$k.Close()}
    }
    Notify-WingShell
  }catch{Sync-WingShellRoutes $false;throw}
}
function Initialize-WingCloudNames {
  $file=Join-Path $HomeDir 'files\settings.toml'
  $db=Join-Path $env:USERPROFILE 'Dropbox'
  if(!(Test-Path -LiteralPath $db -PathType Container) -or $db.Contains("'")){return}
  if(!(Test-Path -LiteralPath $file)){ Write-WingText $file "index_clouds = []" }
  $text=[IO.File]::ReadAllText($file)
  if($text -notmatch '(?m)^index_clouds = \[\]\r?$'){return}
  $marker=Join-Path $HomeDir 'wing-cloud-11.json'
  if(Test-Path -LiteralPath $marker){return}
  $entry="index_clouds = ['"+$db+"']"
  Write-WingText $marker (@{line=$entry}|ConvertTo-Json)
  Write-WingText $file ($text.Replace('index_clouds = []',$entry))
}
function Get-WingTaskManagerState {
  $owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  $mark=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Achmage\WingIntegrations' -ErrorAction SilentlyContinue
  $key='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\taskmgr.exe'
  $handler=(Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).Debugger
  $path=Join-Path $env:ProgramFiles 'Argus Privileged'
  $ours=$mark.TaskManagerOwner -eq $owner
  $managed=$mark.ArgusServiceOwner -eq $owner
  $matchesRoute=$handler -ieq ('"'+$path+'\argus-taskmgr-launcher.exe" --task-manager')
  $present=$matchesRoute -and [IO.File]::Exists("$path\argus-taskmgr-launcher.exe") -and [IO.File]::Exists("$path\argus-taskmgr-ui.exe")
  $label=if($present){if($ours){'Argus (Wing)'}else{'Argus (external)'}}elseif($handler){'other or incomplete'}else{'Windows'}
  [pscustomobject]@{Owner=$owner;Route=$ours;Service=$managed;Ready=$present;Folder=$path;Label=$label;Conflict=([bool]$handler -and !$matchesRoute)}
}
# Wing can own the Task Manager route while another installation owns the service.
function Test-WingSeparateService($state) {
  $state.Route -and !$state.Service -and [bool](Get-Service -Name ArgusPrivileged -ErrorAction SilentlyContinue)
}
# An old UI behind Ctrl+Alt+Del or a missing service still needs attention.
function Test-WingTaskManagerOld($state) {
  $state.Ready -and $state.Route -and
    (!(Get-Service -Name ArgusPrivileged -ErrorAction SilentlyContinue) -or
     (Get-WingSha256 "$($state.Folder)\argus-taskmgr-ui.exe") -ine (Get-WingSha256 "$Root\apps\Argus.exe"))
}
# Windows puts the approval prompt in front only for the window that the user is working in.
# This script has no window of its own, and a prompt behind the taskbar is easily missed.
function Start-WingElevated([string]$File,[object[]]$Arguments) {
  if(!('Wing.Front' -as [type])){
    Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; namespace Wing { public static class Front { [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); } }'
  }
  $info=[Diagnostics.ProcessStartInfo]::new($File,($Arguments -join ' '))
  $info.Verb='runas';$info.UseShellExecute=$true;$info.WindowStyle='Hidden'
  $info.ErrorDialog=$true
  $info.ErrorDialogParentHandle=[Wing.Front]::GetForegroundWindow()
  try{[Diagnostics.Process]::Start($info)}
  catch [ComponentModel.Win32Exception]{
    if($_.Exception.NativeErrorCode -ne 1223){throw}
    throw (Local-Label 'The administrator approval was declined.|관리자 승인을 받지 못했습니다.')
  }
}
function Get-WingSetupProblem([int]$code) {
  switch($code){
    5 {Local-Label 'The approval came from another Windows account. Sign in with an administrator account.|다른 Windows 계정으로 승인했습니다. 관리자 계정으로 로그인한 뒤 다시 시도하세요.'}
    13 {Local-Label 'The setup files are damaged. Download the installer again.|설치 파일이 손상됐습니다. 설치 파일을 다시 내려받으세요.'}
    21 {Local-Label 'Another Windows account already uses the Task Manager integration.|다른 Windows 계정이 이미 작업 관리자 연결을 사용하고 있습니다.'}
    22 {Local-Label 'Another program replaces Task Manager. It was left alone.|다른 프로그램이 작업 관리자를 대신하고 있어 그대로 두었습니다.'}
    23 {Local-Label 'Argus was installed separately. Its service was left alone.|따로 설치한 Argus가 있어 서비스를 그대로 두었습니다.'}
    32 {Local-Label 'The vendor startup items could not be changed.|제조사 자동 실행 항목을 바꾸지 못했습니다.'}
    default {(Local-Label 'The administrator step did not finish.|관리자 설정을 마치지 못했습니다.')+" ($code)"}
  }
}
# Gives back 21, 22 or 23 when another account or program already has Task Manager. It keeps it, and
# everything else of this step is done all the same.
function Sync-WingMachine([bool]$Maintenance,[bool]$Argus,[ValidateSet('keep','vendors-on','vendors-off')][string]$Vendor='keep',[ValidateSet('keep','normal','saver','extreme')][string]$Edge='keep'){
  $state=Get-WingTaskManagerState
  $keeper=if($Maintenance -and !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue)){'install'}else{'skip'}
  $route='keep'
  $left=$null
  if($Argus){
    if($state.Conflict){$left=22}
    elseif(!$state.Ready){$route='enable'}
    elseif(Test-WingTaskManagerOld $state){
      if(Test-WingSeparateService $state){$left=23}else{$route='enable'}
    }
  }elseif($state.Route -or $state.Service){$route='restore'}
  if($keeper -ne 'skip' -or $route -ne 'keep' -or $Vendor -ne 'keep' -or $Edge -ne 'keep'){
    $exe=Join-Path $Root 'wing-setup.exe'
    $hash=(Read-WingRecord (Join-Path $Root 'inventory.json')).'wing-setup.exe'
    if(!$hash -or (Get-WingSha256 $exe) -ine $hash){throw (Get-WingSetupProblem 13)}
    $caller=[Diagnostics.Process]::GetCurrentProcess()
    $params=@($keeper,$route,$state.Owner,$caller.Id,$caller.StartTime.ToFileTimeUtc())
    if($Vendor -ne 'keep' -or $Edge -ne 'keep'){$params+=@($Vendor,$Edge)}
    Write-WingStep 'Windows asks for one administrator approval. Choose Yes.|Windows가 관리자 승인을 한 번 묻습니다. "예"를 눌러 주세요.'
    $run=$null
    try{
      $run=Start-WingElevated $exe $params
      $run.WaitForExit()
      if($run.ExitCode -in 21,22,23){$left=$run.ExitCode}
      elseif($run.ExitCode -ne 0){throw (Get-WingSetupProblem $run.ExitCode)}
    }finally{if($run){$run.Dispose()};$caller.Dispose()}
    $state=Get-WingTaskManagerState
  }
  if($Maintenance -and !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue)){throw (Local-Label 'The Wing service was not installed.|Wing 서비스가 설치되지 않았습니다.')}
  # A pre-existing launcher can still be present when the update was declined by the helper.
  if($Argus -and $left){return $left}
  if($Argus -and !$state.Ready){throw (Get-WingSetupProblem 31)}
  if(!$Argus -and ($state.Route -or $state.Service)){throw (Local-Label 'The Windows Task Manager is not restored yet.|Windows 작업 관리자를 아직 되돌리지 못했습니다.')}
}
# The one step of setup that needs an administrator.
function Enable-WingMaintenance([ValidateSet('keep','vendors-on')][string]$Vendor='keep') {
  if(!$cfg){throw 'No Wing profile'}
  try{Repair-WingOpenCommands $cfg}catch{Write-Warning $_.Exception.Message}
  $edge=if(Test-Path -LiteralPath (Join-Path $HomeDir 'power-mode')){'keep'}else{'saver'}
  $left=Sync-WingMachine (Test-WingSearch $cfg) ($cfg.argus -eq '1') $Vendor $edge
  if($left){Write-WingStep (Get-WingSetupProblem $left)}
  if($edge -eq 'saver'){& "$Root\power.ps1" -Action initialize | Out-Null}
  if($Vendor -eq 'vendors-on'){& "$Root\power.ps1" -Action record-vendors | Out-Null}
}
function Test-WingSearch($c) {$c.files -eq '1' -and $c.name_index -eq '1' -and $c.menu -eq '1' -and $c.bar -eq '1'}
# Windows Search stops only after RustyFiles has found a test file. The first index of a large disk
# takes minutes. Setup waits for a moment only: the resident part of Wing tries again.
function Enable-WingSearch {
  $pending=Join-Path $HomeDir 'search-pending'
  if([IO.File]::Exists($pending)){[IO.File]::Delete($pending)}
  if(Own-Process $Bar){
    Write-WingStep 'Checking the file name index.|파일 이름 색인을 확인합니다.'
    Initialize-WingCloudNames
    & $Aw __reduce
    if(!$LASTEXITCODE){return}
  }
  [IO.File]::WriteAllText($pending,'1')
  Write-WingStep 'The file name index is not ready yet. Windows Search stays on until it is, and Wing switches over by itself.|파일 이름 색인이 아직 준비되지 않았습니다. 그때까지 Windows 검색을 그대로 쓰고, 준비되면 Wing이 알아서 전환합니다.'
}
function Install-WingKeeper {
  $service=Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue
  if(!$service){
    $owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $exe=Join-Path $Root 'wing-keeper.exe'
    $run=Start-WingElevated $exe @('install',$owner)
    try{$run.WaitForExit();$code=$run.ExitCode}finally{$run.Dispose()}
    if($code -ne 0 -or !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue)){throw (Get-WingSetupProblem $code)}
  }
}
function Restore-WingMaintenance {
  if([IO.File]::Exists("$HomeDir\search-pending")){[IO.File]::Delete("$HomeDir\search-pending")}
  if(Test-Path -LiteralPath "$HomeDir\search-owner.json"){
    & $Aw restore search
    if($LASTEXITCODE){throw 'Search restore pending. Kept recovery files.'}
  }
}
function Show-WingDashboard {
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  [Windows.Forms.Application]::EnableVisualStyles()
  $form=New-Object Windows.Forms.Form
  $form.Text=[string](& $Aw --version)+'  ·  자원 관리'
  $form.StartPosition='CenterScreen'; $form.AutoScaleMode='Dpi'
  $form.Font=New-Object Drawing.Font('Malgun Gothic',10)
  $form.ClientSize=New-Object Drawing.Size(790,650)
  $form.MinimumSize=$form.Size
  $view=New-Object Windows.Forms.RichTextBox
  $view.SetBounds(18,16,754,465);$view.ReadOnly=$true;$view.BackColor=$form.BackColor;$view.BorderStyle='None';$view.DetectUrls=$false
  $view.Anchor='Top,Bottom,Left,Right';$form.Controls.Add($view)
  $msg=New-Object Windows.Forms.Label;$msg.SetBounds(18,592,754,44);$msg.Anchor='Bottom,Left,Right';$form.Controls.Add($msg)
  $script:work=$null
  function Refresh-WingReport {
    if($script:work -and $script:work.HasExited){
      $msg.Text=if($script:work.ExitCode){'완료하지 못했습니다. 설치와 정리 기록을 확인하세요.'}else{'완료했습니다.'}
      $script:work.Dispose();$script:work=$null
    }
    $snapshot=Join-Path $HomeDir 'health.json'
    if(!(Test-Path -LiteralPath $snapshot)){return}
    try{$s=[IO.File]::ReadAllText($snapshot)|ConvertFrom-Json}catch{return}
    $lines=@(
      ('현재 사용량    '+[DateTimeOffset]::FromUnixTimeSeconds($s.time).LocalDateTime.ToString('HH:mm:ss'))
      ('PC 전체     CPU {0}%     사용 RAM {1:N0} MiB     여유 RAM {2:N0} MiB' -f $s.system_cpu_pct,$s.used_mib,$s.available_mib)
      ('Wing         CPU {0}%     전용 RAM {1:N1} MiB     커밋 {2:N1} MiB     핸들 {3:N0}' -f $s.wing_cpu_pct,($s.wing_private_kib/1024),($s.wing_commit_kib/1024),$s.wing_handles)
      ''
      foreach($p in $s.wing){ '  {0}    #{1}    {2} MiB    CPU {3}%    핸들 {4}' -f $p.app,$p.pid,$p.private_mib,$p.cpu_pct,$p.handles }
      ''
      ('Windows 탐색기    {0}개    커밋 {1:N0} MiB    핸들 {2:N0}' -f $s.explorer_count,$s.explorer_commit_mib,$s.explorer_handles)
      if($s.retirement){
        ('보조 호스트    관찰 {0}개    이번 실행에서 정리 {1}개    자동 정리 {2}' -f $s.retirement.tracking,$s.retirement.retired,$(if($s.retirement.suspended){'보호 중'}elseif($s.retirement.enabled){'켜짐'}else{'꺼짐'}))
      }
      foreach($key in 'WSearch','Everything','PcaSvc'){
        $item=$s.services.$key
        $mode=if($item.start -eq 4){'사용 안 함'}elseif($item.state -eq 4){'실행 중'}elseif($item.state -eq 1){'중지됨'}else{'미설치 또는 확인 불가'}
        "$key    $mode"
      }
      if($s.pca_references){
        ('호환성 진단    서로 다른 참조 {0:N0}개    비활성 추정 하한 {1:N0}개    RAM {2:N1} MiB' -f $s.pca_references.unique,$s.pca_references.inactive_estimate,($s.pca_private_kib/1024))
      }
      if(!$s.services.AchmageWingMaintenance.state){
        '탐색기는 현재 계정에서 정리합니다. PcaSvc 복구를 켜려면 호환성 복구 설정을 선택하세요.'
      }
      if($s.search_scope -eq 'user'){'현재 계정의 Everything 자동 시작 해제됨'}
      $s.maintenance.last_result
      $s.maintenance.last_failure
      if(Test-Path "$HomeDir\benchmark.json"){
        $b=[IO.File]::ReadAllText("$HomeDir\benchmark.json")|ConvertFrom-Json
        ('최근 150초 중앙값    Wing {0:N1} MiB    Windows 전체 {1:N0} MiB' -f ($b.wing_private_kib/1024),$b.used_mib)
      }
      '최근 정리 기록'
      if(Test-Path "$HomeDir\maintenance.log"){Get-Content "$HomeDir\maintenance.log" -Tail 5 -Encoding UTF8}
    )
    $view.Text=$lines -join [Environment]::NewLine
  }
  $x=18
  $y=492
  foreach($pair in @(@('메모리 절약','power panel'),@('시스템 다이어트','diet'),@('메모리 추세','insights'),@('안전 정리','optimize'),@('150초 측정','benchmark'),@('검색 복원','restore search'),@('자동 정리 끄기','__pause-health'),@('자동 정리 켜기','__resume-health'),@('Argus','monitor'),@('사용자 정리','optimize user'),@('관리자 설정 완료','finish'),@('호환성 복구 설정','finish-pca'))){
    if($x -gt 760){$x=18;$y+=45}
    $b=New-Object Windows.Forms.Button;$b.Text=$pair[0];$b.Tag=$pair[1];$b.SetBounds($x,$y,122,37);$x+=126;$b.Anchor='Bottom,Left'
    $b.add_Click({
       if($script:work -and !$script:work.HasExited){return}
       if($this.Tag -eq 'finish-pca'){
         $answer=[Windows.Forms.MessageBox]::Show('관리자 승인 후 비활성 참조가 지속될 때 호환성 서비스만 재시작합니다. 검색 서비스 설정은 유지됩니다. 계속할까요?', 'Achmage Wing', 'YesNo', 'Question')
         if($answer -ne 'Yes'){return}
       }
       if($this.Tag -eq 'finish'){
           $answer=[Windows.Forms.MessageBox]::Show('선택한 Argus 작업 관리자와 자동 복구를 설정합니다. Wing 검색을 사용하면 Windows Search와 Everything을 중지하므로 Outlook 및 Windows 검색에 영향이 있을 수 있습니다. 계속할까요?', 'Achmage Wing', 'YesNo', 'Question')
         if($answer -ne 'Yes'){return}
       }
       $script:work=Start-Process -FilePath $Aw -ArgumentList $this.Tag -WindowStyle Hidden -PassThru
       $msg.Text=$this.Text+' 진행 중'
    });$form.Controls.Add($b)
  }
  $timer=New-Object Windows.Forms.Timer;$timer.Interval=2000
  $timer.add_Tick({Refresh-WingReport})
  Refresh-WingReport;$timer.Start()
  try{[void]$form.ShowDialog()}finally{$timer.Dispose();$form.Dispose()}
}


# Retire only unchanged payload files at the expected siblings. Unknown files stay put.
function Complete-WingUpgrade {
  $live=Join-Path $env:LOCALAPPDATA 'Programs\Achmage Wing'
  if($Root -ine $live){return}
  Clear-WingFolder ($live+'.wing-backup')
  foreach($n in 1..9){Clear-WingFolder ($live+".wing-left-$n")}
}
function Clear-WingFolder([string]$old) {
  $inv=Read-WingRecord "$old\inventory.json"
  if(!$inv){return}
  if((Get-Item -LiteralPath $old).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected previous install link'}
  $dirs=New-Object 'Collections.Generic.HashSet[string]'
  $files=@()
  foreach($item in $inv.psobject.Properties){
    if($item.Name -match '(^[\\/]|:|(^|[\\/])\.\.([\\/]|$))'){throw 'Unsafe prior inventory'}
    $path=[IO.Path]::GetFullPath((Join-Path $old $item.Name))
    if(!$path.StartsWith($old+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Unexpected prior inventory'}
    if(![IO.File]::Exists($path)){continue}
    $p=$path
    while($p -ne $old){
      if([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link in previous payload'}
      $p=[IO.Path]::GetDirectoryName($p)
      [void]$dirs.Add($p)
    }
    if((Get-WingSha256 $path) -ieq $item.Value){$files+=$path}
  }
  foreach($f in $files){[IO.File]::Delete($f)}
  foreach($leaf in 'Uninstall.exe','inventory.json','WingCheck.exe'){
    $p=Join-Path $old $leaf
    if([IO.File]::Exists($p) -and !([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint)){[IO.File]::Delete($p)}
  }
  foreach($d in ($dirs|Sort-Object Length -Descending)){Remove-WingEmpty $d}
}
# True for a folder that holds a whole installation.
function Test-WingFolder([string]$folder) {
  $inventory=Read-WingRecord "$folder\inventory.json"
  if(!$inventory){return $false}
  !@($inventory.psobject.Properties.Name|Where-Object {![IO.File]::Exists((Join-Path $folder $_))}).Count
}
# Windows does not rename the working folder of a running program, and an app that was opened from
# the taskbar of 1.5.0 has the folder of Wing. What is in the folder moves all the same.
function Move-WingFolder([string]$from,[string]$to) {
  try{[IO.Directory]::Move($from,$to);return}catch{}
  [void][IO.Directory]::CreateDirectory($to)
  foreach($path in [IO.Directory]::GetFiles($from)){[IO.File]::Move($path,(Join-Path $to ([IO.Path]::GetFileName($path))))}
  foreach($path in [IO.Directory]::GetDirectories($from)){Move-WingFolder $path (Join-Path $to ([IO.Path]::GetFileName($path)))}
  Remove-WingEmpty $from
}
# Frees the names that setup needs. What an earlier run left there never stops this one.
function Clear-WingWay([string]$live) {
  foreach($old in ($live+'.wing-backup'),$live){
    # A complete installation is not in the way. Setup replaces it.
    if(![IO.Directory]::Exists($old) -or ($old -eq $live -and (Test-WingFolder $old))){continue}
    Clear-WingFolder $old
    if([IO.Directory]::Exists($old)){Clear-WingEmpty $old}
    # Setup fills an empty folder that an app still holds.
    if(![IO.Directory]::Exists($old) -or !@(Get-ChildItem -LiteralPath $old -File -Force -Recurse).Count){continue}
    $n=1
    while([IO.Directory]::Exists($live+".wing-left-$n")){$n++}
    try{Move-WingFolder $old ($live+".wing-left-$n")}
    catch{throw ((Local-Label "Another program is using $old. Close it and run setup again.|다른 프로그램이 $old 폴더의 파일을 사용하고 있습니다. 그 프로그램을 닫고 설치 파일을 다시 실행하세요.")+' '+$_.Exception.Message)}
    Write-WingStep "Files that do not belong to Wing were moved to $live.wing-left-$n|Wing에 속하지 않는 파일은 $live.wing-left-$n 폴더로 옮겼습니다."
  }
}
# A previous copy can leave files that the new inventory cannot identify. Keep them outside the payload.
function Get-WingStageFiles([string]$folder){
  foreach($item in Get-ChildItem -LiteralPath $folder -Force -ErrorAction Stop){
    if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link in staging folder'}
    if($item.PSIsContainer){Get-WingStageFiles $item.FullName}else{$item}
  }
}
function Clear-WingStage([string]$stage) {
  if(!$stage.EndsWith('.wing-next',[StringComparison]::OrdinalIgnoreCase) -or ([IO.File]::GetAttributes($stage) -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid staging folder'}
  $files=@(Get-WingStageFiles $stage)
  $names=@(([IO.File]::ReadAllText("$stage\inventory.json")|ConvertFrom-Json).psobject.Properties.Name).Replace('/','\')
  $live=$stage.Substring(0,$stage.Length-'.wing-next'.Length)
  $n=1
  while(Test-Path -LiteralPath "$live.wing-left-$n"){$n++}
  $saved=$false
  foreach($file in $files){
    $name=$file.FullName.Substring($stage.Length+1)
    if($name -in $names -or $name -in 'inventory.json','Uninstall.exe','WingCheck.exe'){continue}
    $to=Join-Path "$live.wing-left-$n" $name
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
    [IO.File]::Move($file.FullName,$to)
    $saved=$true
  }
  if($saved){Write-WingStep "Extra setup files were kept in $live.wing-left-$n|설치 목록에 없는 파일은 $live.wing-left-$n 폴더에 보관했습니다."}
  Clear-WingEmpty $stage
}
