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
  if(Test-Path -LiteralPath $file){
    $before=[IO.File]::ReadAllText($file)|ConvertFrom-Json
    if($before.root -ine $Root){throw 'Unknown shell route owner'}
    if($enable){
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
    foreach($row in $before.routes){
      $id=$row.id
      if(!$all.Contains($id)){throw 'Invalid shell route'}
      $k=Get-Item -LiteralPath "$base\$id" -ErrorAction SilentlyContinue
      if(!$k -or $k.GetValue('') -cne $all[$id]){continue}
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
    [IO.File]::Delete($file);Notify-WingShell
    return
  }
  if(!$enable){return}
  $rows=@()
  foreach($id in $all.Keys){
    $path="$base\$id"
    if(Test-Path -LiteralPath $path){continue}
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
function Sync-WingMachine([bool]$Maintenance,[bool]$Argus,[ValidateSet('keep','vendors-on','vendors-off')][string]$Vendor='keep',[ValidateSet('keep','normal','saver','extreme')][string]$Edge='keep'){
  $state=Get-WingTaskManagerState
  $keeper=if($Maintenance -and !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue)){'install'}else{'skip'}
  $route='keep'
  if($Argus){
    if(!$state.Ready){$route='enable'}
    elseif($state.Route){
      $expected=Get-WingSha256 "$Root\apps\Argus.exe"
      if(!(Get-Service -Name ArgusPrivileged -ErrorAction SilentlyContinue) -or
         (Get-WingSha256 "$($state.Folder)\argus-taskmgr-ui.exe") -ine $expected){$route='enable'}
    }
    if($state.Conflict){$route='keep'}
  }elseif($state.Route -or $state.Service){$route='restore'}
  if($keeper -ne 'skip' -or $route -ne 'keep' -or $Vendor -ne 'keep' -or $Edge -ne 'keep'){
    $exe=Join-Path $Root 'wing-setup.exe'
    $hash=([IO.File]::ReadAllText((Join-Path $Root 'inventory.json'))|ConvertFrom-Json).'wing-setup.exe'
    if(!$hash -or (Get-WingSha256 $exe) -ine $hash){throw 'Wing setup integrity check failed'}
    $caller=[Diagnostics.Process]::GetCurrentProcess()
    $params=@($keeper,$route,$state.Owner,$caller.Id,$caller.StartTime.ToFileTimeUtc())
    if($Vendor -ne 'keep' -or $Edge -ne 'keep'){$params+=@($Vendor,$Edge)}
    $run=Start-Process -FilePath $exe -Verb RunAs -WindowStyle Hidden -ArgumentList $params -PassThru
    try{$run.WaitForExit();if($run.ExitCode -ne 0){throw "Wing integration incomplete ($($run.ExitCode)). Run aw status."}}
    finally{$run.Dispose();$caller.Dispose()}
    $state=Get-WingTaskManagerState
  }
  if($Maintenance -and !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue)){throw 'Wing service missing'}
  if($Argus -and !$state.Ready){throw 'Task Manager registration unavailable. Existing handler retained.'}
  if(!$Argus -and ($state.Route -or $state.Service)){throw 'Task Manager restore pending. Retaining the installation.'}
}
function Enable-WingMaintenance([ValidateSet('keep','vendors-on')][string]$Vendor='keep') {
  if(!$cfg){throw 'No Wing profile'}
  $script:MachineIntegrated=$false
  try{Repair-WingOpenCommands $cfg}catch{Write-Warning $_.Exception.Message}
  $search=$cfg.files -eq '1' -and $cfg.name_index -eq '1' -and $cfg.menu -eq '1' -and $cfg.bar -eq '1'
  $ready=$false
  $modeFile=Join-Path $HomeDir 'power-mode'
  $edge='keep'
  if(!(Test-Path -LiteralPath $modeFile)){$edge='saver'}
  Sync-WingMachine $search ($cfg.argus -eq '1') $Vendor $edge
  if($search -and (Own-Process $Bar)){
    try{Initialize-WingCloudNames; & $Aw __probe; $ready=$LASTEXITCODE -eq 0}
    catch{Write-Warning $_.Exception.Message}
  }
  if($edge -eq 'saver'){& "$Root\power.ps1" -Action initialize | Out-Null}
  if($Vendor -eq 'vendors-on'){& "$Root\power.ps1" -Action record-vendors | Out-Null}
  $script:MachineIntegrated=$true
  if(!$search){return}
  if(!$ready){throw 'RustyFiles search not ready. Existing search retained.'}
  & $Aw __reduce
  if($LASTEXITCODE){throw 'Search migration failed. Check aw health.'}
}
function Install-WingKeeper {
  $service=Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue
  if(!$service){
    $owner=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $exe=Join-Path $Root 'wing-keeper.exe'
    $proc=Start-Process -FilePath $exe -Verb RunAs -WindowStyle Hidden -ArgumentList @('install',$owner) -PassThru -Wait
    if($proc.ExitCode -ne 0 -or !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue)){throw 'Wing service installation incomplete'}
  }
}
function Restore-WingMaintenance {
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
  $form.Text='Achmage Wing 1.5.0  ·  자원 관리'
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


# Retire only unchanged payload files at the expected sibling. Unknown files stay put.
function Complete-WingUpgrade {
  $old=$Root+'.wing-backup'
  if($Root -ine (Join-Path $env:LOCALAPPDATA 'Programs\Achmage Wing') -or !(Test-Path -LiteralPath "$old\inventory.json")){return}
  if((Get-Item -LiteralPath $old).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected previous install link'}
  $dirs=New-Object 'Collections.Generic.HashSet[string]'
  $files=@()
  $inv=[IO.File]::ReadAllText("$old\inventory.json")|ConvertFrom-Json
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
  foreach($d in ($dirs|Sort-Object Length -Descending)){
    if([IO.Directory]::Exists($d) -and ![IO.Directory]::GetFileSystemEntries($d).Length){[IO.Directory]::Delete($d)}
  }
}
