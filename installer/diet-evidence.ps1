# Join by image identity for discovery only. No path, task name or process
# obtained here can be passed to a mutating command.
function Get-WingLocalImage([string]$Path) {
  if(!$Path){return ''}
  $image=[Environment]::ExpandEnvironmentVariables($Path).Trim()
  if($image -match '^\s*"?(.+?\.(?:exe|sys|dll|com))(?:"|,|\s|$)'){
    $name=($Matches[1] -split '[\\/]')[-1]
    if($name -match '^[^<>:"|?*]{1,170}$'){return $name.ToLowerInvariant()}
  }
  return ''
}
function Get-WingLaunchEvidence($Problems) {
  $activity=@{};$sources=@{}
  $sid=[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  foreach($svc in 'bam','dam'){
    $sources[$svc]='no-access'
    foreach($node in 'State\UserSettings','UserSettings'){
      try{
        $key=Get-Item -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$svc\$node\$sid" -ErrorAction Stop
        $sources[$svc]='read'
        foreach($path in $key.GetValueNames()){
          $image=Get-WingLocalImage $path
          $v=$key.GetValue($path)
          if(!$image -or $v -isnot [byte[]] -or $v.Length -lt 8){continue}
          try{$stamp=[datetime]::FromFileTimeUtc([BitConverter]::ToInt64($v,0))}catch{continue}
          if($stamp.Year -ge 2000 -and $stamp -le [datetime]::UtcNow -and $stamp -gt $activity[$image]){$activity[$image]=$stamp}
        }
      }catch{}
    }
  }
  try{
    foreach($pf in Get-ChildItem -LiteralPath "$env:SystemRoot\Prefetch" -File -Filter '*.pf' -ErrorAction Stop){
      if($pf.Name -match '^(.+\.exe)-[a-f0-9]{8}\.pf$'){
        $image=$Matches[1].ToLowerInvariant()
        if($pf.LastWriteTimeUtc -gt $activity[$image]){$activity[$image]=$pf.LastWriteTimeUtc}
      }
    }
    $sources.prefetch='read'
  }catch{$sources.prefetch='no-access'}
  # The local supplemental record contributes dates only, never actions or paths.
  $path=Join-Path $script:DietRoot 'execution-evidence.json'
  if([IO.File]::Exists($path) -and (Get-Item -LiteralPath $path).Length -lt 4MB){
    try{
      $more=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
      $age=[datetime]::UtcNow-([datetime]$more.at).ToUniversalTime()
      if($more.owner -eq $sid -and $more.version -eq 1 -and $age.TotalDays -ge 0 -and $age.TotalDays -le 7){
        foreach($row in $more.images.PSObject.Properties){
          if($row.Name -notmatch '^[^\\/:*?"<>|]{1,165}\.exe$'){continue}
          foreach($type in 'prefetch','bam','dam'){
            if(!$row.Value.$type){continue}
            $stamp=([datetime]$row.Value.$type).ToUniversalTime()
            if($stamp.Year -ge 2000 -and $stamp -le [datetime]::UtcNow -and $stamp -gt $activity[$row.Name]){$activity[$row.Name]=$stamp}
          }
        }
        foreach($type in 'prefetch','bam','dam'){
          if($more.coverage.$type -eq 'read' -and $sources[$type] -ne 'read'){$sources[$type]='snapshot'}
        }
        $sources.at=$more.at
      }
    }catch{[void]$Problems.Add('보충 실행 기록')}
  }
  [pscustomobject]@{dates=$activity;sources=$sources}
}
function Add-WingEvidence($Inventory,$Usage,$Problems) {
  $cut=[datetime]::UtcNow.AddDays(-90)
  $obs=Get-WingLaunchEvidence $Problems
  $timing=$obs.dates
  $registry=@{};$services=@{};$dependents=@{};$owners=@{};$byPid=@{}
  foreach($pr in $Inventory.processes){$byPid[[int]$pr.pid]=$pr}
  foreach($svc in $Inventory.services) {
    if($svc.pid){$owners[[int]$svc.pid]=@($owners[[int]$svc.pid])+@($svc.name)}
    foreach($k in ($svc.requires -split ',\s*')){
      if($k){$dependents[$k]=@($dependents[$k])+@($svc.name)}
    }
  }
  function Add-WingImage($Name,$Role,$Trigger,$Publisher){
    if(!$Name){return}
    $id=[string]$Name
    if(!$registry.ContainsKey($id)){
      $registry[$id]=[pscustomobject]@{name=$Name;roles=@();triggers=@();publishers=@();links=@();pids=@();ram=0.0;commit=0.0;handles=0L;cpu=0.0;io=0L;blocked=$false}
    }
    $row=$registry[$id]
    if($Role -and $Role -notin $row.roles){$row.roles+=$Role}
    if($Trigger -and $Trigger -notin $row.triggers){$row.triggers+=$Trigger}
    if($Publisher -and $Publisher -notin $row.publishers){$row.publishers+=$Publisher}
  }
  $devices=@{}
  try{
    foreach($device in Get-CimInstance Win32_PnPEntity -Property Name,Service,ConfigManagerErrorCode -ErrorAction Stop){
      if($device.Service -and $device.Name -and $device.ConfigManagerErrorCode -eq 0){
        $devices[$device.Service]=@($devices[$device.Service])+@($device.Name)
      }
    }
  }catch{[void]$Problems.Add('장치 연결')}
  $signed=@{}
  try{
    foreach($d in Get-CimInstance Win32_PnPSignedDriver -Property DeviceName,DriverProviderName,DriverVersion,DeviceClass,IsSigned -ErrorAction Stop){
      if($d.DeviceName){$signed[$d.DeviceName]=$d}
    }
  }catch{[void]$Problems.Add('장치 드라이버 버전')}
  $drivers=@(try{
    foreach($d in Get-CimInstance Win32_SystemDriver -Property Name,DisplayName,State,StartMode,PathName -ErrorAction Stop){
      $dev=@($devices[$d.Name]|Where-Object {$_}|Select-Object -Unique)
      $info=if($dev.Count){$signed[$dev[0]]}
      [pscustomobject]@{name=$d.Name;display=$d.DisplayName;image=(Get-WingLocalImage $d.PathName);state=$d.State;mode=$d.StartMode
        device=($dev -join ', ');publisher=$info.DriverProviderName;version=$info.DriverVersion;signed=$info.IsSigned;deviceClass=$info.DeviceClass
        action='장치 및 풀 태그 확인 · 자동 변경 금지'}
    }
  }catch{[void]$Problems.Add('커널 드라이버')})
  try{
    foreach($s in Get-CimInstance Win32_Service -Property Name,PathName,StartMode,ProcessId -ErrorAction Stop){
      $image=Get-WingLocalImage $s.PathName
      if(!$image -and $s.ProcessId){$image=$byPid[[int]$s.ProcessId].name}
      if($image){$services[$s.Name]=$image; Add-WingImage $image '서비스' ($s.Name+' / '+$s.StartMode) ''}
    }
  }catch{[void]$Problems.Add('서비스 실행 파일')}
  foreach($app in $Inventory.installed){Add-WingImage $app.program '설치됨' '' $app.publisher}
  foreach($s in $Inventory.startup){
    $image=$s.program
    if(!$image){$image=Get-WingLocalImage ($s.name+'.exe')}
    if($image){Add-WingImage $image '로그인' $s.name ''}
  }
  $taskPrograms=@{}
  try{
    foreach($t in Get-ScheduledTask -ErrorAction Stop){
      foreach($a in @($t.Actions)){
        $image=Get-WingLocalImage $a.Execute
        if(!$image){continue}
        $task=($t.TaskPath+$t.TaskName) -replace 'S-1-[0-9-]+','<user>'
        $taskPrograms[$task]=@($taskPrograms[$task])+@($image)
        if($t.State -ne 'Disabled'){Add-WingImage $image '예약' $task ''}
      }
    }
  }catch{[void]$Problems.Add('예약 작업 실행 파일')}
  foreach($v in $Inventory.processes){
    $image=$v.name
    if(!$image){continue}
    Add-WingImage $image '상주' '' ''
    $r=$registry[$image]
    $r.pids+=$v.pid;$r.ram+=[double]$v.ramMiB;$r.commit+=[double]$v.commitMiB
    $r.handles+=[long]$v.handles;$r.cpu+=[double]$v.cpu;$r.io+=[long]$v.ioBytesSec
    if($v.parent -and $v.parent -ine $image){$r.links+=$v.parent}
    if($image -ieq 'msedgewebview2.exe'){$r.links+=$v.owner}
    if($owners[[int]$v.pid]){$r.links+=$owners[[int]$v.pid]}
  }
  foreach($svc in $Inventory.services){
    $name=$services[$svc.name]
    if(!$name){continue}
    $r=$registry[$name]
    if($svc.requires){$r.links+=('필요 '+$svc.requires)}
    if($dependents[$svc.name]){$r.links+=('사용처 '+($dependents[$svc.name] -join ', '));$r.blocked=$true}
  }
  $locked='^(?:system|idle|registry|memory compression|secure system|smss|csrss|lsass|conhost|wininit|winlogon|explorer|searchhost|startmenuexperiencehost|textinputhost|sihost|dwm|svchost|services|rundll32|ntoskrnl|dllhost|msmpeng|securityhealth.*|nissrv|sgrmbroker|taskhostw|ctfmon|spoolsv|audiodg|runtimebroker|msedgewebview2|applicationframehost|serviceshell|trustedinstaller|wmi.*|msiexec|tiworker|shellexperiencehost|systemsettings|wudfhost|credential.*|fontdrvhost|smartscreen|.*broker|wlan.*|lsaiso|.*update.*|pwsh|cmd|powershell|pythonw?|node(_repl)?|tailscale.*|dropbox.*|googledrive.*|superwhisper|kakaotalk|codex.*|chatgpt|ieumoffice|hermes.*|.*reliability|achmage.*|vicinae.*|smooth|leopardwm.*|aw|wing.*|argus.*|rustyfiles|veraport.*|wizvera.*|delfino.*|nossvc|icert.*|nprotect.*|.*security.*|.*antivirus.*|.*cert.*|vpn.*|.*remote.*|.*authentication.*)(?:\.exe)?$'
  $support='^(?:musehub|snipaste|nvidia overlay|amdnoise.*|radeonsoftware|amdrsserv|onedrivestandaloneupdater|gamebar.*|xbox.*|acro.*sl|adobecollabsync|ccxprocess|alnotify|onenotem|ms-teams|teams|widget.*|outlook|olk|copilot|lg.*hub.*|logioptions.*)(?:\.exe)?$'
  $review=@(foreach($r in $registry.Values){
    $name=$r.name;$identity=Get-DietIdentity $name
    $last=$Usage.last[$identity]
    $recent=$Usage.recent.ContainsKey($identity)
    $launch=$timing[$name]
    $mode=$r.roles -join ' · '
    $auto=($r.roles -contains '로그인' -or $r.roles -contains '예약' -or $r.roles -contains '서비스')
    $cost=[math]::Round($r.ram,1)
    $weight=if($cost -gt 0){[math]::Min(100,[int]$cost)}else{0}
    $status='근거 부족';$action='추가 관찰'
    $why='보존된 실행 이력만으로 직접 사용 여부를 판단할 수 없습니다.'
    if($name -match $locked -or $r.blocked){
      $status='보호';$why='필수·공용·인증·동기화 또는 의존 기능이 있습니다.';$action='유지';$weight=-1
    }elseif($recent){
      $status='최근 사용 흔적';$why='최근 90일 안에 사용자 실행을 시사하는 기록이 있습니다.';$action='유지'
    }elseif($last -and $last -lt $cut -and ($r.pids.Count -or ($launch -and $launch -ge $cut))){
      $status='사용 공백 · 실행됨';$why='사용자 실행 기록은 90일 이상 지났지만 최근 프로세스가 시작됐습니다. 자동 실행 여부를 확인하세요.';$action='시작 경로와 기능 대조';$weight+=180
    }elseif($r.pids.Count -or ($launch -and $launch -ge $cut)){
      $status='실행 확인';$why='최근 실행 기록이 있지만 로그인 실행과 직접 사용은 구분되지 않습니다.';$action='사용 방식 확인'
    }elseif($last -and $last -lt $cut){
      $status='90일 이상';$why='마지막 사용자 실행 흔적이 90일보다 오래됐습니다.';$action='현재 기능과 실행 경로 확인';$weight+=200
    }
    if($status -notin '보호','최근 사용 흔적' -and ($name -match $support -or ($auto -and $r.pids.Count))){
      if($name -match $support){$action='사용처 확인 후 시작 옵션 검토';$weight+=120}
      if($r.roles -contains '서비스' -or $name -match 'logi|lg.*hub|amd|radeon|nvidia'){$action='장치·서비스 본체 유지, 부가 기능만 확인'}
    }
    $advice=switch -Regex ($name) {
      '^NVIDIA Overlay\.exe$' {'게임 녹화·오버레이 사용 여부 확인. 디스플레이 드라이버는 유지.'}
      '^(RadeonSoftware|AMDRSServ|AMDRSSrcExt|amdow)\.exe$' {'AMD 녹화·화면 표시 기능 검토. 그래픽·칩셋 드라이버와 구분.'}
      '^(lghub.*|logioptions.*)\.exe$' {'마우스 버튼·앱별 프로필과의 연결 확인 전 유지.'}
      '^TouchpointAnalyticsClientService\.exe$' {'HP 진단 정보 전송 설정 확인. 장치 제어와 구분.'}
      '^(sysinfocap|diagsCap|omenCap|networkCap|apphelperCap)\.exe$' {'HP 하드웨어 진단과 성능·팬 제어 사용 여부 확인.'}
      '^Snipaste\.exe$' {'Wing 캡처와 단축키·화면 고정 사용 여부 대조.'}
      '^MuseHub\.exe$' {'라이브러리 다운로드·업데이트가 없을 때 로그인 실행 검토.'}
      '^msedgewebview2\.exe$' {'공용 엔진은 유지. 실행 주체별 비용은 실행 앱별 집계에서 확인.'}
      default {''}
    }
    if($advice){$why+=' '+$advice}
    if(!$r.pids.Count -and $status -eq '90일 이상'){$action='현재 전용 RAM 절감 없음. 등록 경로만 검토'}
    $stamp=if($last){$last.ToLocalTime().ToString('yyyy-MM-dd')}else{''}
    $seen=if($launch){$launch.ToLocalTime().ToString('yyyy-MM-dd')}else{''}
    [pscustomobject]@{name=$name;role=$mode;status=$status;lastUse=$stamp;backgroundSeen=$seen;mode=$mode;ramMiB=$cost
      handles=$r.handles;cpu=$r.cpu;ioBytesSec=$r.io;commitMiB=[math]::Round($r.commit,1);pids=$r.pids;owner=$identity;publisher=$r.publishers -join ', ';action=$action
      startedBy=($r.triggers -join ', ');dependsOn=(($r.links|Where-Object {$_}|Sort-Object -Unique) -join ', ')
      reason=$why;weight=$weight;selectable=$false}
  })
  $Inventory | Add-Member -NotePropertyName dependencyReview -NotePropertyValue @($review|Sort-Object @{Expression='weight';Descending=$true},name)
  $Inventory | Add-Member -NotePropertyName drivers -NotePropertyValue $drivers
  $Inventory | Add-Member -NotePropertyName taskImages -NotePropertyValue $taskPrograms
  $Inventory | Add-Member -NotePropertyName evidenceSources -NotePropertyValue $obs.sources
}
