# User-session coordinator. Never elevate, record keystrokes or stop other sessions.
function Get-WingLoginCommand { '"'+(Join-Path $Root 'wing-session.exe')+'" start' }
function Get-WingSessionIds([string]$path) {
  $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
  foreach($p in @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($path)) -ErrorAction SilentlyContinue)){
    try{if($p.SessionId -eq $session -and $p.Path -ieq $path -and !$p.HasExited){$p.Id}}catch{}finally{$p.Dispose()}
  }
}
function Test-WingSignal([string]$name){
  try{
    $e=[Threading.EventWaitHandle]::OpenExisting('Local\AchmageWing.'+$name,[Security.AccessControl.EventWaitHandleRights]::Synchronize)
    try{return $e.WaitOne(0)}finally{$e.Dispose()}
  }catch{return $false}
}
function New-WingRescueSignal {
  [Threading.EventWaitHandle]::new($false,'ManualReset',('Local\AchmageWing.Rescue.'+(Get-Scope)))
}
function Request-WingRescue {
  $signal=New-WingRescueSignal
  try{[void]$signal.Set()}finally{$signal.Dispose()}
}
function Assert-WingStartActive {
  if($wingStartCancel -and $wingStartCancel.WaitOne(0)){
    throw [OperationCanceledException]::new((Local-Label 'Rescue cancelled Wing startup.|비상 복구로 Wing 시작을 취소했습니다.'))
  }
}
function Stop-WingGuard {
  $state=Join-Path $HomeDir 'session-active.json'
  if(!(Test-Path -LiteralPath $state)){return}
  [IO.File]::Delete($state)
  try{$ev=[Threading.EventWaitHandle]::OpenExisting('Local\AchmageWing.Guard.Stop.v1')}
  catch [Threading.WaitHandleCannotBeOpenedException]{return}
  try{[void]$ev.Set()}finally{$ev.Dispose()}
  for($i=0;$i -lt 40;$i++){
    try{$e=[Threading.EventWaitHandle]::OpenExisting('Local\AchmageWing.Guard.Stop.v1');$e.Dispose()}
    catch [Threading.WaitHandleCannotBeOpenedException]{return}
    Start-Sleep -Milliseconds 80
  }
  throw (Local-Label 'Wing is still stopping. Try again.|Wing이 아직 종료 중입니다. 다시 시도하세요.')
}
# A part that fails never takes the others with it. Its reason goes to setup.log.
function Invoke-WingPart($report,[string]$name,[scriptblock]$operation){
  Assert-WingStartActive
  try{& $operation | Out-Null;$report[$name]='ready'}
  catch{$report[$name]='failed';Write-WingStep ($name+': '+$_.Exception.Message)}
}
function Get-WingKeysPid {
  foreach($id in @(Get-WingSessionIds $Aw)){
    if(Test-WingSignal "Keys.Ready.$id"){return $id}
  }
}
function Start-WingKeys {
  if(!(Get-WingKeysPid)){
    $worker=Start-Process -FilePath $Aw -ArgumentList '__keys' -WindowStyle Hidden -PassThru
    try{
      for($i=0;$i -lt 110;$i++){
        if((Test-WingSignal "Keys.Ready.$($worker.Id)") -and !$worker.HasExited){return}
        if($worker.HasExited){break}
        Start-Sleep -Milliseconds 90
      }
    }finally{$worker.Dispose()}
    if(!(Get-WingKeysPid)){throw (Local-Label 'The shortcuts of Wing did not start.|Wing 단축키를 켜지 못했습니다.')}
  }
}
function Get-WingBarPid($c) {
  foreach($id in @(Get-WingSessionIds $Bar)){
    if(($c.menu -ne '1' -and $c.switcher -ne '1') -or (Test-WingSignal "Smooth.Keys.$id")){return $id}
  }
}
function Start-WingBar($c,$old) {
  if(!(Test-Path -LiteralPath $Bar -PathType Leaf)){throw (Local-Label 'The taskbar (Smooth) is missing.|작업 표시줄(Smooth) 파일이 없습니다.')}
  if($old.Running){Stop-Bar $old.Running}
  if($Action -in 'heal','repair' -and (Own-Process $Bar) -and !(Get-WingBarPid $c)){
    # Only a confirmed missing hook warrants restarting our own bar.
    Stop-Bar $Bar
  }
  if(!(Own-Process $Bar)){
    try{Start-Process -FilePath $Bar}catch{Restore-Previous $old;throw}
  }
  # Right after signing in, everything else competes for the disk. A taskbar that is only slow
  # must not count as broken: the repair would close it and start over.
  for($i=0;$i -lt 200;$i++){
    Start-Sleep -Milliseconds 100
    if(Get-WingBarPid $c){
      if($c.login -eq '1' -and $old.Smooth -and (Get-RunValue 'Smooth') -eq $old.Smooth){Set-RunValue 'Smooth' ''}
      return
    }
    if($i -ge 20 -and !(Own-Process $Bar)){break}
  }
  if(!(Own-Process $Bar)){Restore-Previous $old}
  throw (Local-Label 'The taskbar (Smooth) did not get ready.|작업 표시줄(Smooth)이 준비되지 않았습니다.')
}
function Start-WingDesktop($c){
  if(!(Own-Process $Desktop)){
    $same=[Diagnostics.Process]::GetCurrentProcess().SessionId
    if(@(Get-Process leopardwm -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq $same}).Count){throw (Local-Label 'Another LeopardWM is running. Close it and repair Wing.|다른 LeopardWM이 실행 중입니다. 종료한 뒤 Wing을 복구하세요.')}
    Write-WingText $env:WING_PROFILE (Profile-Text $c)
    # LeopardWM stays, with every handle that it gets from here. With its output in a pipeline,
    # this line would end when the user signs out.
    $launch=Start-Process -FilePath $Lwm -ArgumentList 'run' -WindowStyle Hidden -PassThru
    try{$up=$launch.WaitForExit(30000) -and $launch.ExitCode -eq 0}finally{$launch.Dispose()}
    if(!$up -or !(Own-Process $Desktop)){throw (Local-Label 'The window manager (LeopardWM) did not start.|창 관리자(LeopardWM)를 켜지 못했습니다.')}
  }
  $active=(& $Lwm query hotkeys | Out-String)
  if($LASTEXITCODE -ne 0 -or $active -match '(?m)^\s*Issues:'){throw (Local-Label 'Another program uses a shortcut of the window manager.|다른 프로그램이 창 관리 단축키를 사용하고 있습니다.')}
  foreach($key in [regex]::Matches((Profile-Text $c),'(?m)^"([^"]+)"\s*=')){
    if($active.IndexOf($key.Groups[1].Value,[StringComparison]::OrdinalIgnoreCase) -lt 0){throw ('Missing window binding '+$key.Groups[1].Value)}
  }
}
function Start-WingGuard($c,$report){
  $ids=@()
  if($report.keys -eq 'ready'){$ids+=@(Get-WingKeysPid)}
  if($report.bar -eq 'ready'){$ids+=@(Get-WingBarPid $c)}
  if($report.wm -eq 'ready'){$ids+=@(Get-WingSessionIds $Desktop)}
  $retry=($report.keys -eq 'failed' -or $report.bar -eq 'failed' -or $report.wm -eq 'failed')
  $plan=@{pids=@($ids);retry=$retry;session=[Diagnostics.Process]::GetCurrentProcess().SessionId;scope=(Get-Scope)}
  Write-WingText (Join-Path $HomeDir 'session-active.json') ($plan|ConvertTo-Json -Compress)
  if(!$ids.Count -and !$retry){return}
  if($Action -eq 'heal'){return}
  $proc=Start-Process -FilePath $Aw -ArgumentList '__guard' -WindowStyle Hidden -PassThru
  try{
    for($i=0;$i -lt 100;$i++){
      try{$e=[Threading.EventWaitHandle]::OpenExisting('Local\AchmageWing.Guard.Stop.v1');$e.Dispose();return}
      catch [Threading.WaitHandleCannotBeOpenedException]{}
      if($proc.HasExited){break}
      Start-Sleep -Milliseconds 100
    }
    throw (Local-Label 'The automatic repair did not start.|자동 복구를 켜지 못했습니다.')
  }finally{$proc.Dispose()}
}
function Start-Session($c){
  if(!$c.layout -or $c.scope -ne (Get-Scope)){throw (Local-Label 'There are no Wing settings for this Windows account.|이 Windows 계정의 Wing 설정이 없습니다.')}
  # Rescue can run without the configuration lock. Keep its signal alive until this start exits.
  $wingStartCancel=New-WingRescueSignal
  try{Start-WingParts $c}finally{$wingStartCancel.Dispose()}
}
function Start-WingParts($c){
  if($Action -ne 'heal'){Stop-WingGuard}
  $layout=Get-Layout
  if($layout -ne $c.layout){$c.layout=$layout;Write-Options $c}
  Use-Environment $c
  $report=[ordered]@{}
  $script:SessionResult=$report
  Invoke-WingPart $report recovery {Save-Original}
  if($c.login -eq '1'){
    Invoke-WingPart $report login {
      $run=Get-RunValue 'AchmageWing'
      if($run -and !(Test-WingStartup $run)){throw 'Conflicting startup command'}
      if($run -ne (Get-WingLoginCommand)){Set-RunValue 'AchmageWing' (Get-WingLoginCommand)}
    }
  }
  # Neither the Start menu nor a file association is a prerequisite for an input agent.
  if($c.wm -eq '1'){Invoke-WingPart $report wm {Start-WingDesktop $c}}
  if($c.bar -eq '1'){
    Invoke-WingPart $report bar {
      if($report.recovery -ne 'ready'){throw (Local-Label 'The taskbar before Wing is not on record. It was left alone.|이전 작업 표시줄을 기록하지 못해 그대로 두었습니다.')}
      Start-WingBar $c (Read-Original)
    }
  }elseif($report.recovery -eq 'ready'){Invoke-WingPart $report previous {Restore-Previous (Read-Original)}}
  if(@('key_files','key_shot','key_record','key_monitor','key_rescue')|Where-Object {$c[$_] -eq '1'}){
    Invoke-WingPart $report keys {Start-WingKeys}
  }
  Invoke-WingPart $report monitor {Start-WingGuard $c $report}
  if($Action -ne 'heal'){
    Invoke-WingPart $report folders {Set-WingFolders $c}
    Invoke-WingPart $report shell {Sync-WingShellRoutes ($c.associations -eq '1' -and $c.files -eq '1')}
    Invoke-WingPart $report shortcuts {Sync-WingVicinae $c}
  }else{
    $prev=Read-WingRecord (Join-Path $HomeDir 'session-report.json')
    foreach($key in 'folders','shell','shortcuts','apps','machine','defaults','search'){
      if($prev.$key){$report[$key]=$prev.$key}
    }
  }
  Assert-WingStartActive
  Save-WingReport $report
}
function Save-WingReport($report){
  Write-WingText (Join-Path $HomeDir 'session-report.json') ($report|ConvertTo-Json -Compress)
}
function Invoke-WingHeal {
  $ticket=Read-WingRecord (Join-Path $HomeDir 'session-active.json')
  if($ticket -and $ticket.scope -eq (Get-Scope) -and $ticket.session -eq [Diagnostics.Process]::GetCurrentProcess().SessionId){Start-Session $cfg}
}
# What an administrator approves once. Another program in the place of Task Manager is left alone.
function Test-WingApprovalOpen($c) {
  $task=Get-WingTaskManagerState
  ($c.argus -eq '1' -and !$task.Conflict -and (!$task.Ready -or
    ((Test-WingTaskManagerOld $task) -and !(Test-WingSeparateService $task)))) -or
    ((Test-WingSearch $c) -and !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue))
}
# Another program that keeps Task Manager is no failure. Wing Check shows it.
function Get-WingMachineResult($c) {
  if($c.argus -eq '1'){
    $task=Get-WingTaskManagerState
    if(!$task.Ready -or (Test-WingTaskManagerOld $task)){return 'pending'}
  }
  'ready'
}
function Connect-WingSearch($report) {
  if(!(Test-WingSearch $cfg) -or !(Get-Service -Name AchmageWingMaintenance -ErrorAction SilentlyContinue)){return}
  Invoke-WingPart $report search {Enable-WingSearch}
  if([IO.File]::Exists((Join-Path $HomeDir 'search-pending'))){$report.search='pending'}
}
function Repair-WingSession {
  if(!$cfg.layout -or $cfg.scope -ne (Get-Scope)){throw (Local-Label 'There are no Wing settings for this Windows account. Run setup again.|이 Windows 계정의 Wing 설정이 없습니다. 설치 파일을 다시 실행하세요.')}
  Start-Session $cfg
  $report=$script:SessionResult
  if($cfg.associations -eq '1'){
    Invoke-WingPart $report apps {
      Assert-RegistrationFree $cfg
      Save-Choices
      Register-Apps $cfg
    }
  }
  if($Action -eq 'repair'){
    Invoke-WingPart $report path {Add-WingPath}
    if($cfg.associations -eq '1' -and (Get-WingDefaultReport $cfg).Pending){$report.defaults='pending'}
    # Nobody may have been at the screen to answer the approval during setup.
    if(Test-WingApprovalOpen $cfg){
      Invoke-WingPart $report machine {Enable-WingMaintenance}
      if($report.machine -eq 'ready'){$report.machine=Get-WingMachineResult $cfg}
      Connect-WingSearch $report
    }else{$report.machine=Get-WingMachineResult $cfg}
  }
  Save-WingReport $report
  if($Action -eq 'repair'){Show-WingCheck}
}
# The part of setup that involves the user.
function Complete-WingInstall {
  $report=[ordered]@{}
  $saved=Read-WingRecord (Join-Path $HomeDir 'session-report.json')
  if($saved){foreach($entry in $saved.psobject.Properties){$report[$entry.Name]=$entry.Value}}
  # The approval comes first, while the user is still looking at setup. Without it, everything
  # that needs no administrator is set up all the same.
  $problem=$null
  try{Enable-WingMaintenance;$report.machine=Get-WingMachineResult $cfg}
  catch{$report.machine='failed';$problem=$_}
  if($cfg.associations -eq '1'){
    if($report.apps -ne 'failed' -and (Test-WingAutoDefaults $cfg)){
      Invoke-WingPart $report selection {Connect-WingDefaults $cfg}
    }
    try{
      $report.defaults=if((Get-WingDefaultReport $cfg).Pending){'pending'}else{'ready'}
    }catch{$report.defaults='failed'}
  }
  Connect-WingSearch $report
  Save-WingReport $report
  # Setup shows this reason and offers another try.
  if($problem){throw $problem}
  if($report.Values -contains 'failed'){Show-WingCheck}
}
function Show-WingCheck {
  if(!$Silent){Start-Process -FilePath (Join-Path $Root 'WingCheck.exe')}
}
