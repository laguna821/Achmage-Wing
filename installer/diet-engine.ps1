# Current-user, fixed registry targets only. The inventory is never a source of commands.
$script:DietRoot=Join-Path $env:LOCALAPPDATA 'Achmage\Wing\diet'
$script:DietCV='Software\Microsoft\Windows\CurrentVersion'
function Get-DietHash([string]$Text){
  $h=[Security.Cryptography.SHA256]::Create()
  try{([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}
}
function Write-DietObject([string]$Name,$Value){
  [void][IO.Directory]::CreateDirectory($script:DietRoot)
  $dst=Join-Path $script:DietRoot $Name
  $tmp=$dst+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
  try{
    [IO.File]::WriteAllText($tmp,($Value|ConvertTo-Json -Depth 10 -Compress),[Text.UTF8Encoding]::new($false))
    if([IO.File]::Exists($dst)){[IO.File]::Replace($tmp,$dst,[NullString]::Value)}else{[IO.File]::Move($tmp,$dst)}
  }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function Get-DietScan {
  $path=Join-Path $script:DietRoot 'scan.json'
  if(![IO.File]::Exists($path)){throw '아직 검사 기록이 없습니다. aw diet scan 명령으로 먼저 검사하세요.'}
  $raw=[IO.File]::ReadAllText($path)
  $scan=ConvertFrom-Json -InputObject $raw
  if($scan.schema -ne 1){throw '검사 기록 버전이 다릅니다. 다시 검사하세요.'}
  $scan|Add-Member -NotePropertyName review -NotePropertyValue (Get-DietHash $raw)
  $scan
}
function Get-DietCatalog {
  $cv=$script:DietCV
  $adv="$cv\Explorer\Advanced"
  $office='Software\Microsoft\Office\16.0\Outlook'
  # Only named current-user preferences. No command, package, task, process or service changes.
  @(
    @{id='widgets-prelaunch';level='A';label='위젯 미리 실행';path="$cv\Dsh";key='IsPrelaunchEnabled';target='0';app='widgets';impact='로그인 시 미리 실행을 끕니다. Win+W로 열 수 있으며 Windows 버전에 따라 일부 프로세스가 남을 수 있습니다.'}
    @{id='widgets-button';level='A';label='작업 표시줄 날씨·위젯';path=$adv;key='TaskbarDa';target='0';app='widgets';impact='기본 작업 표시줄에서 아이콘을 숨깁니다. 호스트는 따로 확인합니다.'}
    @{id='copilot-button';level='A';label='Copilot 단추';path=$adv;key='ShowCopilotButton';target='0';app='copilot';impact='기존 작업 표시줄 단추만 숨깁니다. 별도 앱과 브라우저는 유지합니다.'}
    @{id='outlook-offer';level='A';label='새 Outlook 전환 안내';path="$office\Options\General";key='HideNewOutlookToggle';target='1';app='outlook';when=$office;impact='클래식 Outlook의 새 버전 전환 단추를 숨깁니다. 메일, 계정과 Office 업데이트는 유지합니다.'}
    @{id='start-suggestions';level='D';label='시작 메뉴의 앱 추천';path=$adv;key='Start_IrisRecommendations';target='0';impact='Windows 시작 메뉴의 제품 추천을 줄입니다. 손쉬운 실행 목록은 유지합니다.'}
    @{id='welcome-tips';level='D';label='업데이트 후 Windows 환영 화면';path="$cv\ContentDeliveryManager";key='SubscribedContent-310093Enabled';target='0';when="$cv\ContentDeliveryManager";impact='업데이트 뒤 새로운 기능 소개를 숨깁니다. 보안과 업데이트 알림은 유지합니다.'}
    @{id='setup-tips';level='D';label='기기 설정 마무리 제안';path="$cv\UserProfileEngagement";key='ScoobeSystemSettingEnabled';target='0';impact='로그인 시 마무리 제안을 숨깁니다.'}
    @{id='search-highlights';level='D';label='Windows 검색 하이라이트';path="$cv\SearchSettings";key='IsDynamicSearchBoxEnabled';target='0';impact='검색창의 추천 콘텐츠를 줄입니다. RustyFiles 검색은 유지합니다.'}
    @{id='advertising-id';level='D';label='앱의 광고 ID 사용';path="$cv\AdvertisingInfo";key='Enabled';target='0';impact='광고 개인 설정을 끕니다. 다시 켜면 광고 ID가 바뀔 수 있습니다.'}
    @{id='lock-offers';level='D';label='잠금 화면의 팁';path="$cv\ContentDeliveryManager";key='RotatingLockScreenOverlayEnabled';target='0';impact='잠금 화면의 팁과 제안을 숨깁니다. 잠금 및 인증 기능은 그대로 둡니다.'}
    @{id='outlook-start';level='A';label='Outlook 자동 시작';app='outlook';observe='Outlook';impact='Outlook의 로그인 실행 여부를 확인합니다. 변경은 Windows 시작 앱에서 가능합니다.'}
    @{id='copilot-start';level='A';label='Copilot 자동 시작';app='copilot';observe='Copilot';impact='Copilot의 로그인 항목을 확인합니다. 브라우저와 Microsoft 365는 유지합니다.'}
    @{id='adobe-collab';level='F';label='Adobe Acrobat 공동 작업 도우미';app='adobe';observe='Adobe Acrobat Synchronizer';impact='공동 작업과 동기화 보호를 위해 유지합니다.'}
    @{id='musehub-start';level='D';label='MuseHub 로그인 항목';app='musehub';observe='MuseHub';impact='시작 앱 등록 여부를 표시합니다. 인증 서비스는 유지합니다.'}
  )
}
function Get-DietValue([string]$Path,[string]$Key){
  $r=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Path)
  if(!$r){return 'missing'}
  try{
    if($r.GetValueNames() -notcontains $Key){return 'missing'}
    $v=$r.GetValue($Key,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    switch([string]$r.GetValueKind($Key)){
      'DWord' {if($v -in 0,1){return [string]$v}}
    }
    'unsupported'
  }finally{$r.Dispose()}
}
function Test-DietKey([string]$Path){
  $r=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Path)
  if(!$r){return $false}
  $r.Dispose()
  $true
}
function Get-DietSource($Rule){
  Get-DietHash ($Rule.id+'|'+$Rule.path+'|'+$Rule.key+'|'+$Rule.target)
}
function Get-DietRuleState($Rule,$Inventory){
  $source=Get-DietSource $Rule
  if($Rule.observe){
    $registered=@($Inventory.startup|Where-Object {$_.name -like ('*'+$Rule.observe+'*')})
    $status=if($Rule.level -eq 'F'){'protected'}elseif($registered.Count){'manual'}else{'unavailable'}
    return [pscustomobject]@{status=$status;before='readonly';source=$source}
  }
  $current=Get-DietValue $Rule.path $Rule.key
  $status='ready'
  if($current -eq $Rule.target){$status='off'}
  elseif($current -eq 'missing' -and (!$Rule.when -or !(Test-DietKey $Rule.when))){$status='unavailable'}
  elseif($current -notin '0','1','missing'){$status='unknown'}
  [pscustomobject]@{status=$status;before=$current;source=$source}
}
function Set-DietValue($Rule,[string]$Value){
  $r=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($Rule.path)
  try{
    if($Value -eq 'missing'){$r.DeleteValue($Rule.key,$false)}
    elseif($Value -in '0','1'){
      $r.SetValue($Rule.key,[int]$Value,[Microsoft.Win32.RegistryValueKind]::DWord)
    }else{throw '정의되지 않은 설정 형식입니다.'}
  }finally{$r.Dispose()}
  if((Get-DietValue $Rule.path $Rule.key) -ne $Value){throw ('설정 검증 실패  '+$Rule.label)}
}
function Read-DietJournal {
  $file=Join-Path $script:DietRoot 'owned.json'
  if([IO.File]::Exists($file)){
    $log=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
    if($log.schema -ne 1 -or $null -eq $log.entries){throw '이전 복원 기록을 읽을 수 없습니다. 설정을 유지했습니다.'}
    $log.entries
  }
}
function Resolve-DietSelection([string]$Selection,$Catalog){
  $ids=@($Selection.Split(',')|ForEach-Object {$_.Trim()})
  if(!$Selection -or ($ids -contains '') -or @($ids|Sort-Object -Unique).Count -ne $ids.Count){throw '적용할 항목의 ID를 쉼표로 구분해 한 번씩 선택하세요.'}
  foreach($id in $ids){
    $rule=@($Catalog|Where-Object {$_.id -ceq $id})
    if($rule.Count -ne 1){throw "지원하지 않는 항목 $id"}
    $rule[0]
  }
}
function Restore-DietSelection([string]$Selection){
  $catalog=Get-DietCatalog
  $entries=@(Read-DietJournal)
  $ids=if($Selection){@(Resolve-DietSelection $Selection $catalog|ForEach-Object {$_.id})}else{@($entries|ForEach-Object {$_.id})}
  $kept=@();$restored=@();$changed=@();$failed=@()
  foreach($entry in $entries){
    if($entry.id -notin $ids){$kept+=$entry;continue}
    try{
      $rule=@($catalog|Where-Object {$_.id -ceq $entry.id})[0]
      if(!$rule -or $rule.observe -or $entry.before -notin 'missing','0','1' -or $entry.after -ne $rule.target -or $entry.before -eq $entry.after){throw 'Invalid journal'}
      $now=Get-DietValue $rule.path $rule.key
      if($now -eq $entry.before){$restored+=$rule.id;continue}
      if($now -ne $entry.after -or (Get-DietSource $rule) -ne $entry.source){$changed+=$rule.id;continue}
      Set-DietValue $rule $entry.before
      $restored+=$rule.id
    }catch{$failed+=$entry.id;$kept+=$entry}
  }
  if($entries.Count){Write-DietObject 'owned.json' @{schema=1;entries=$kept}}
  if($failed.Count){throw ('복원 미완료  '+($failed -join ', '))}
  [pscustomobject]@{restored=$restored;keptExternal=$changed;remaining=$kept.Count}
}
function Invoke-DietApply([string]$Selection,[string]$Review){
  $scan=Get-DietScan
  if($Review -cne $scan.review -or $Review -notmatch '^[0-9a-f]{64}$'){throw '검토한 검사 결과와 일치하지 않습니다. 다시 확인하세요.'}
  $age=[datetime]::UtcNow.Ticks - [long]$scan.utcTicks
  if($age -lt 0 -or $age -gt [timespan]::FromHours(24).Ticks){throw '24시간이 지난 검사입니다. 다시 검사하세요.'}
  $entries=@(Read-DietJournal)
  $rules=@(Resolve-DietSelection $Selection (Get-DietCatalog))
  $pending=@();$already=@()
  foreach($r in $rules){
    $saved=@($scan.items|Where-Object {$_.id -ceq $r.id})
    $owned=@($entries|Where-Object {$_.id -eq $r.id})
    if($r.observe){throw '읽기 전용 항목입니다.'}
    $s=Get-DietRuleState $r
    if($saved.Count -ne 1 -or !$saved[0].selectable){throw ('검토 항목에 없는 설정입니다. '+$r.id)}
    if($owned.Count -eq 1 -and $owned[0].after -eq $s.before -and $owned[0].source -eq $s.source){$already+=$r.id;continue}
    if($owned.Count -or $s.status -ne 'ready' -or $saved[0].before -ne $s.before -or $saved[0].source -ne $s.source){throw ('검사 후 변경된 설정입니다. '+$r.label)}
    $target=$r.target

    $pending+=[pscustomobject]@{id=$r.id;before=$s.before;after=$target;source=$s.source}
  }
  if($pending.Count){
    # Save the recovery record before the first mutation. Interrupted batches can be undone.
    Write-DietObject 'owned.json' @{schema=1;entries=@($entries+$pending)}
    try{
      foreach($e in $pending){
        $rule=($rules|Where-Object {$_.id -eq $e.id})
        if((Get-DietValue $rule.path $rule.key) -ne $e.before -or (Get-DietSource $rule) -ne $e.source){throw '검사 후 설정이 변경됐습니다.'}
        Set-DietValue $rule $e.after
      }
    }catch{
      $cause=$_.Exception.Message
      [void](Restore-DietSelection (($pending|ForEach-Object {$_.id}) -join ','))
      throw ('이번 변경을 복원했습니다. '+$cause)
    }
  }
  [pscustomobject]@{applied=@($pending|ForEach-Object {$_.id});unchanged=$already;review=$Review;verifyNextLogin=$true}
}

function Get-DietIdentity([string]$Name){
  switch -Regex ($Name){
    '^(widgets|widgetservice|microsoftwindows\.client\.webexperience|microsoft\.bingweather)([.!]|$)' {'widgets';return}
    '^(olk|outlook|microsoft\.outlook(?:forwindows)?)([.!_]|$)' {'outlook';return}
    '^(copilot|microsoft\.copilot)([.!_]|$)' {'copilot';return}
    '^adobecollabsync(\.|$)' {'adobe';return}
    '^musehub(\.|$)' {'musehub';return}
    '^nvidia (share|overlay)(\.|$)' {'nvidia-overlay';return}
    '^(radeonsoftware|amdrsserv)(\.|$)' {'radeon-ui';return}
    '^(gamebar|xboxgamebar|microsoft\.xboxgamingoverlay)' {'gamebar';return}
    '^(onedrive|microsoft\.onedrive)' {'onedrive';return}
    '^(msteams|ms-teams|teams|microsoftteams)([.!]|$)' {'teams';return}
    default {($Name -replace '\.exe$','').ToLowerInvariant()}
  }
}
function Get-DietUsage {
  $last=@{};$focus=@{};$recent=@{};$count=0;$oldest=[datetime]::UtcNow
  $cutoff=$oldest.AddDays(-90)
  $alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
  $rotated='NOPQRSTUVWXYZABCDEFGHIJKLMnopqrstuvwxyzabcdefghijklm'
  $root="HKCU:\$script:DietCV\Explorer\UserAssist"
  foreach($parent in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)){
    $key=$parent.OpenSubKey('Count')
    if(!$key){continue}
    try{
      foreach($n in $key.GetValueNames()){
        $bytes=$key.GetValue($n)
        if($bytes -isnot [byte[]] -or $bytes.Length -ne 72){continue}
        try{$when=[datetime]::FromFileTimeUtc([BitConverter]::ToInt64($bytes,60))}catch{continue}
        if($when.Year -lt 2000 -or $when -gt [datetime]::UtcNow){continue}
        $leaf=($n -split '\\')[-1]
        $chars=$leaf.ToCharArray()
        for($i=0;$i -lt $chars.Length;$i++){
          $j=$alphabet.IndexOf($chars[$i])
          if($j -ge 0){$chars[$i]=$rotated[$j]}
        }
        $plain=($chars -join '') -replace '\.lnk$',''
        if($plain -match '^([a-zA-Z0-9._-]+)_[a-z0-9]{10,}!'){$plain=$Matches[1]}
        $identity=Get-DietIdentity $plain
        if(!$identity){continue}
        $count++
        if($when -lt $oldest){$oldest=$when}
        if(!$last.ContainsKey($identity) -or $when -gt $last[$identity]){$last[$identity]=$when}
        if($when -ge $cutoff){
          $recent[$identity]=$true
          if([BitConverter]::ToUInt32($bytes,8) -gt 0 -and [BitConverter]::ToUInt32($bytes,12) -ge 1000){$focus[$identity]=$true}
        }
      }
    }finally{$key.Dispose()}
  }
  [pscustomobject]@{last=$last;focus=$focus;recent=$recent;count=$count;oldest=$oldest}
}
function Get-DietLastSeen($Usage,[string]$App){
  if($App -and $Usage.last.ContainsKey($App)){return $Usage.last[$App].ToLocalTime().ToString('yyyy-MM-dd')}
  ''
}
function Get-DietProcesses($Usage,$Problems){
  $raw=@(Get-CimInstance -ClassName Win32_Process -Property ProcessId,ParentProcessId,Name,CreationDate,HandleCount -ErrorAction Stop)
  $index=@{};$stats=@{}
  foreach($p in $raw){$index[[int]$p.ProcessId]=$p}
  try{
    foreach($r in Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Property IDProcess,WorkingSetPrivate,PrivateBytes,PercentProcessorTime,IODataBytesPersec -ErrorAction Stop){
      if($r.IDProcess){$stats[[int]$r.IDProcess]=$r}
    }
  }catch{[void]$Problems.Add('프로세스 성능 카운터')}
  foreach($p in $raw){
    if(!$p.ProcessId){continue}
    $identity=Get-DietIdentity $p.Name
    $owner=$identity;$parent=$index[[int]$p.ParentProcessId]
    if($parent -and $parent.CreationDate -gt $p.CreationDate){$parent=$null}
    if($identity -eq 'msedgewebview2'){
      $owner='unknown-webview';$q=$p
      for($depth=0;$depth -lt 20;$depth++){
        $next=$index[[int]$q.ParentProcessId]
        if(!$next -or !$q.CreationDate -or !$next.CreationDate -or $next.CreationDate -gt $q.CreationDate){break}
        if($next.Name -ine 'msedgewebview2.exe'){$owner=Get-DietIdentity $next.Name;break}
        $q=$next
      }
    }
    $m=$stats[[int]$p.ProcessId]
    $ram=$null;$commit=$null
    if($m){
      $ram=[math]::Round(([double]$m.WorkingSetPrivate/1MB),2)
      $commit=[math]::Round(([double]$m.PrivateBytes/1MB),2)
    }
    [pscustomobject]@{name=$p.Name;pid=[int]$p.ProcessId;parent=$parent.Name;owner=$owner;ramMiB=$ram;commitMiB=$commit;handles=$p.HandleCount;cpu=$m.PercentProcessorTime;ioBytesSec=$m.IODataBytesPersec;lastSeen=(Get-DietLastSeen $Usage $owner)}
  }
}
function Get-DietProgram([string]$Command){
  if($Command -match '^\s*"?([^"]+?\.exe)(?:"|,|\s|$)'){
    try{return [IO.Path]::GetFileName($Matches[1])}catch{}
  }
  ''
}
function Get-DietInventory($Usage,$Problems){
  $apps=@(foreach($path in 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'){
    foreach($a in Get-ItemProperty -Path $path -ErrorAction SilentlyContinue){
      if($a.DisplayName -and !$a.SystemComponent){
        [pscustomobject]@{name=[string]$a.DisplayName;publisher=[string]$a.Publisher;version=[string]$a.DisplayVersion;program=(Get-DietProgram $a.DisplayIcon);scope=($path -split ':')[0]}
      }
    }
  })
  $appx=@(try{
    foreach($x in Get-AppxPackage -ErrorAction Stop){
      [pscustomobject]@{name=$x.Name;version=[string]$x.Version;framework=[bool]$x.IsFramework;protected=[bool]$x.NonRemovable;lastSeen=(Get-DietLastSeen $Usage (Get-DietIdentity $x.Name))}
    }
  }catch{[void]$Problems.Add('패키지 앱')})
  $services=@(try{
    $deps=@{}
    foreach($d in Get-Service -ErrorAction SilentlyContinue){try{$deps[$d.Name]=@($d.ServicesDependedOn|ForEach-Object {$_.ServiceName}) -join ', '}catch{}}
    foreach($s in Get-CimInstance Win32_Service -Property Name,DisplayName,State,StartMode,ProcessId -ErrorAction Stop){
      [pscustomobject]@{name=$s.Name;display=$s.DisplayName;state=$s.State;mode=$s.StartMode;pid=$s.ProcessId;requires=$deps[$s.Name]}
    }
  }catch{[void]$Problems.Add('서비스')})
  $startup=@(try{
    foreach($s in Get-CimInstance Win32_StartupCommand -Property Name,Location,Command -ErrorAction Stop){
      [pscustomobject]@{name=$s.Name;program=(Get-DietProgram $s.Command);location=($s.Location -replace 'S-1-[0-9-]+','<user>');lastSeen=(Get-DietLastSeen $Usage (Get-DietIdentity $s.Name))}
    }
  }catch{[void]$Problems.Add('시작 프로그램')})
  $tasks=@(try{
    foreach($t in Get-ScheduledTask -ErrorAction Stop){
      [pscustomobject]@{name=$t.TaskName;state=[string]$t.State;source=$t.TaskPath;triggers=(@($t.Triggers|ForEach-Object {$_.CimClass.CimClassName -replace '^MSFT_Task|Trigger$',''}) -join ', ')}
    }
  }catch{[void]$Problems.Add('예약 작업')})
  $links=@(foreach($type in 'FileExts','UrlAssociations'){
    $path=if($type -eq 'FileExts'){"HKCU:\$script:DietCV\Explorer\FileExts"}else{"HKCU:\$script:DietCV\Shell\Associations\UrlAssociations"}
    foreach($k in Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue){
      $h=$k.OpenSubKey('UserChoice')
      if($h){try{[pscustomobject]@{name=$k.PSChildName;type=$type;handler=$h.GetValue('ProgId')}}finally{$h.Dispose()}}
    }
  })
  $extensions=@(foreach($root in 'HKCU:','HKLM:'){
    foreach($part in 'Shell Extensions\Approved','Explorer\ShellIconOverlayIdentifiers','Explorer\SyncRootManager'){
      $reg=Get-Item -LiteralPath "$root\$script:DietCV\$part" -ErrorAction SilentlyContinue
      if($reg){
        foreach($id in $reg.GetValueNames()){if($id){[pscustomobject]@{name=$id;type=$part;scope=$root}}}
        foreach($id in $reg.GetSubKeyNames()){[pscustomobject]@{name=($id -replace 'S-1-[0-9-]+','<user>');type=$part;scope=$root}}
      }
    }
  })
  $processes=@(Get-DietProcesses $Usage $Problems)
  [pscustomobject]@{installed=$apps;packages=$appx;startup=$startup;tasks=$tasks;services=$services;processes=$processes;associations=$links;extensions=$extensions}
}
function Get-DietReviewList($Inventory,$Usage){
  $seen=@{}
  foreach($group in $Inventory.observations){$seen[$group.name]=$group}
  $rows=@(foreach($kind in 'startup','installed','packages'){
    foreach($row in $Inventory.$kind){
      if(!$row.name){continue}
      $ids=@(Get-DietIdentity $row.name)
      if($row.program){$ids+=Get-DietIdentity $row.program}
      $matches=@($ids|Where-Object {$Usage.last.ContainsKey($_)}|Sort-Object {$Usage.last[$_]} -Descending)
      $recent=($matches.Count -gt 0 -and $Usage.recent.ContainsKey($matches[0]))
      $last=if($matches.Count){Get-DietLastSeen $Usage $matches[0]}else{''}
      $owner=@($ids|Where-Object {$seen.ContainsKey($_)})[0]
      $level='E';$reason='기록 부족'
      if($recent){$reason='최근 90일 실행 흔적'}
      elseif($last){$reason='90일 이상 지난 실행 기록';if($kind -eq 'startup' -or $owner){$level='C'}}
      if($row.framework -or $row.protected -or $ids -match 'defender|winlogon|security|credential|auth|driver|certific|tailscale|dropbox|sync|codex|node|superwhisper|logi|lghub|veraport|delfino|wing|nvidia|radeon|software protection|windowsupdate|microsoft\.net|visual c\+\+|antivirus|remote|accessibility|inputmethod|keyboar|보안|인증'){
        $level='F';$reason='보호 또는 공유 구성 요소'
      }elseif($ids -match '^(copilot|widgets|outlook)$'){$level='A';$reason='직접 지정한 미사용 기능'}
      elseif($ids -match '^(gamebar|musehub|ccxprocess|teams|microsoft\.bingsearch)$' -and $level -eq 'E'){$level='D'}
      $ram=if($owner){$seen[$owner].ramMiB}else{$null}
      [pscustomobject]@{name=$row.name;level=$level;source=$kind;lastSeen=$last;reason=$reason;ramMiB=$ram;program=$row.program;selectable=$false}
    }
  })
  $rows|Sort-Object @{Expression={'ACBDEF'.IndexOf([string]$_.level)}},@{Expression={$_.ramMiB};Descending=$true},name
}
function Add-DietExtraEvidence($Inventory,$Usage,$Problems){
  $path=Join-Path $PSScriptRoot 'diet-evidence.ps1'
  if(Test-Path -LiteralPath $path){
    try{
      . $path
      [void](Add-WingEvidence $Inventory $Usage $Problems)
    }catch{[void]$Problems.Add('추가 의존성 조사  '+$_.Exception.Message)}
  }
}
function New-DietScan {
  $issues=New-Object 'System.Collections.Generic.List[string]'
  $usage=Get-DietUsage
  if(!$usage.count){[void]$issues.Add('실행 기록')}
  $inventory=Get-DietInventory $usage $issues
  $owned=@(Read-DietJournal)
  $items=@(foreach($r in Get-DietCatalog){
    $s=Get-DietRuleState $r $inventory
    $status=$s.status
    $prev=@($owned|Where-Object {$_.id -eq $r.id})
    if($prev.Count){$status=if($prev[0].after -eq $s.before -and $prev[0].source -eq $s.source){'owned'}else{'changed'}}
    $app=[string]$r.app
    $sum=@($inventory.processes|Where-Object {$_.owner -eq $app -and $null -ne $_.ramMiB})
    $ram=if($sum.Count){[math]::Round(($sum|Measure-Object -Property ramMiB -Sum).Sum,1)}elseif($app -and !$issues.Contains('프로세스 성능 카운터')){0}else{$null}
    [pscustomobject]@{id=$r.id;level=$r.level;label=$r.label;status=$status;selectable=($status -eq 'ready');before=$s.before;source=$s.source;impact=$r.impact;ramMiB=$ram;lastSeen=(Get-DietLastSeen $usage $app);recent=$usage.recent.ContainsKey($app);focusHint=$usage.focus.ContainsKey($app)}
  })
  $inventory|Add-Member -NotePropertyName observations -NotePropertyValue @(
    foreach($g in $inventory.processes|Group-Object owner|Sort-Object Name){
      $app=$g.Name
      $level='E'
      if($app -in 'widgets','copilot','outlook'){$level='A'}
      elseif($app -in 'explorer','searchindexer','searchhost','taskmgr','notepad'){$level='B'}
      elseif($app -match '^(gamebar|musehub|radeon-ui|nvidia-overlay|teams|ccxprocess)$'){
        $level=if(!$usage.recent.ContainsKey($app) -and $usage.last.ContainsKey($app)){'C'}else{'D'}
      }elseif($app -match 'defend|winlogon|lsass|smss|svchost|system|security|credential|auth|tailscale|^(dropbox|codex|node|superwhisper|csrss|services|msmpeng|dwm|textinputhost|lghub.*|logi.*|veraport.*|delfino.*)$'){$level='F'}
      $metrics=@($g.Group|Where-Object {$null -ne $_.ramMiB})
      $ram=if($metrics.Count){[math]::Round(($metrics|Measure-Object ramMiB -Sum).Sum,1)}else{$null}
      [pscustomobject]@{name=$app;level=$level;ramMiB=$ram;processes=$g.Count;lastSeen=(Get-DietLastSeen $usage $app);recent=$usage.recent.ContainsKey($app);focusHint=$usage.focus.ContainsKey($app)}
    }
  )
  $inventory|Add-Member -NotePropertyName reviewList -NotePropertyValue @(Get-DietReviewList $inventory $usage)
  Add-DietExtraEvidence $inventory $usage $issues
  $now=[datetime]::UtcNow
  $doc=[ordered]@{schema=1;createdUtc=$now.ToString('s')+'Z';utcTicks=[string]$now.Ticks;windowDays=90;historyEntries=$usage.count;oldestEvidence=$(if($usage.count){$usage.oldest.ToString('yyyy-MM-dd')});issues=$issues.ToArray();items=$items;inventory=$inventory;ownedCount=$owned.Count}
  Write-DietObject 'scan.json' $doc
  Get-DietScan
}

function Invoke-DietAction([string]$Action,[string]$Selection,[string]$Review){
  [void][IO.Directory]::CreateDirectory($script:DietRoot)
  try{$guard=[IO.File]::Open((Join-Path $script:DietRoot 'action.lock'),'OpenOrCreate','ReadWrite','None')}
  catch{throw '다른 검사가 진행 중이거나 저장 폴더를 열 수 없습니다.'}
  try{
    switch($Action){
      'scan' {New-DietScan}
      'report' {Get-DietScan}
      'apply' {Invoke-DietApply $Selection $Review}
      'restore' {Restore-DietSelection $Selection}
      default {throw '명령이 올바르지 않습니다.'}
    }
  }finally{$guard.Dispose()}
}
