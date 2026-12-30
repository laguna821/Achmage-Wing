# Run with Windows PowerShell 5.1. Registry operations are replaced before testing.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\installer\diet-engine.ps1')
$script:DietRoot=Join-Path ([IO.Path]::GetTempPath()) ('wing-diet-fixture-'+[guid]::NewGuid().ToString('N'))
$script:store=@{}
$script:fail=''
$script:writes=0
function Get-DietValue([string]$Path,[string]$Key){
  if($script:store.ContainsKey($Key)){return $script:store[$Key]}
  'missing'
}
function Test-DietKey([string]$Path){$true}
function Set-DietValue($Rule,[string]$Value){
  if(!$Rule.key -or $Rule.observe){throw 'Unexpected target'}
  if($script:fail -eq $Rule.id){throw 'Injected failure'}
  $script:writes++
  if($Value -eq 'missing'){$script:store.Remove($Rule.key)}
  else{$script:store[$Rule.key]=$Value}
}
function Add-DietExtraEvidence {}
function Get-DietUsage {
  [pscustomobject]@{count=0;oldest=[datetime]::UtcNow;last=@{};focus=@{};recent=@{}}
}
function Get-DietInventory {
  [pscustomobject]@{processes=@([pscustomobject]@{owner='widgets';ramMiB=18.5});startup=@([pscustomobject]@{name='Outlook'})}
}
function Assert-Diet($Check,[string]$Why){if(!$Check){throw $Why}}
function Assert-DietDenied([scriptblock]$Action,[string]$Why){
  $rejected=$false
  try{[void](& $Action)}catch{$rejected=$true}
  Assert-Diet $rejected $Why
}
try{
  $history=[pscustomobject]@{last=@{oldapp=[datetime]::UtcNow.AddDays(-100);modern=[datetime]::UtcNow};recent=@{modern=$true}}
  $fixture=[pscustomobject]@{observations=@([pscustomobject]@{name='oldapp';ramMiB=18});startup=@(
    [pscustomobject]@{name='Old client';program='oldapp.exe'}
    [pscustomobject]@{name='Modern';program='modern.exe'}
    [pscustomobject]@{name='Unknown';program='unseen.exe'}
    [pscustomobject]@{name='Logitech';program='logi.exe'}
  )}
  $ranked=@(Get-DietReviewList $fixture $history)
  Assert-Diet ($ranked[0].level -eq 'C' -and $ranked[0].name -eq 'Old client' -and $ranked[0].ramMiB -eq 18) 'Old activity was not ranked'
  Assert-Diet ($ranked.Where({$_.level -eq 'C'}).Count -eq 1 -and $ranked.Where({$_.selectable}).Count -eq 0) 'Insufficient evidence or automatic selection'
  Assert-Diet ($ranked.Where({$_.level -eq 'F'}).Count -eq 1) 'Peripheral not protected'
  $script:store.IsPrelaunchEnabled='1'
  $script:store.TaskbarDa='0'
  $s=Invoke-DietAction 'scan'
  Assert-Diet ($script:writes -eq 0) 'Scan mutated state'
  Assert-Diet ($s.review -match '^[a-f0-9]{64}$' -and $s.review -ceq (Invoke-DietAction 'report').review) 'Review ID'
  Assert-Diet ($s.items.Where({$_.id -eq 'widgets-prelaunch'})[0].selectable) 'Ready preference missing'
  Assert-Diet ($s.items.Where({$_.id -eq 'widgets-button'})[0].status -eq 'off') 'Already off'
  Assert-Diet ($s.inventory.observations[0].level -eq 'A') 'No-evidence app override'
  $pair='widgets-prelaunch,outlook-offer'
  Assert-DietDenied {Invoke-DietAction 'apply' $pair 'invalid'} 'Bad digest accepted'
  Assert-DietDenied {Invoke-DietAction 'apply' 'outlook-start' $s.review} 'Read-only mutation'
  Assert-DietDenied {Invoke-DietAction 'apply' 'widgets-button' $s.review} 'Off mutation'
  Assert-DietDenied {Invoke-DietAction 'apply' 'custom' $s.review} 'Unknown rule'
  Assert-DietDenied {Invoke-DietAction 'apply' 'widgets-prelaunch,widgets-prelaunch' $s.review} 'Duplicate rule'
  Assert-DietDenied {Invoke-DietAction 'apply' '' $s.review} 'Empty selection'
  $script:store.HideNewOutlookToggle='1'
  Assert-DietDenied {Invoke-DietAction 'apply' $pair $s.review} 'Changed preference'
  Assert-Diet ($script:writes -eq 0) 'Partial preflight'
  $script:store.Remove('HideNewOutlookToggle')
  $script:fail='outlook-offer'
  Assert-DietDenied {Invoke-DietAction 'apply' $pair $s.review} 'Failed write accepted'
  Assert-Diet ($script:store.IsPrelaunchEnabled -eq '1' -and @(Read-DietJournal).Count -eq 0) 'Compensation failed'
  $script:fail=''
  $r=Invoke-DietAction 'apply' $pair $s.review
  Assert-Diet ($r.applied.Count -eq 2 -and $script:store.IsPrelaunchEnabled -eq '0' -and $script:store.HideNewOutlookToggle -eq '1') 'Apply failed'
  $r=Invoke-DietAction 'apply' $pair $s.review
  Assert-Diet ($r.unchanged.Count -eq 2) 'Apply replay rewrote settings'
  $s2=Invoke-DietAction 'scan'
  Assert-Diet ($s2.ownedCount -eq 2 -and $s2.items.Where({$_.status -eq 'owned'}).Count -eq 2) 'Ownership not shown'
  $r=Invoke-DietAction 'restore' 'widgets-prelaunch'
  Assert-Diet ($r.remaining -eq 1 -and $script:store.IsPrelaunchEnabled -eq '1') 'Partial restore'
  $script:store.HideNewOutlookToggle='0'
  $r=Invoke-DietAction 'restore'
  Assert-Diet ($r.keptExternal.Count -eq 1 -and $script:store.HideNewOutlookToggle -eq '0') 'Manual change overwritten'
  $r=Invoke-DietAction 'restore'
  Assert-Diet ($r.restored.Count -eq 0 -and $r.remaining -eq 0) 'Restore not idempotent'
  $s3=Invoke-DietAction 'scan'
  $r=Invoke-DietAction 'apply' 'welcome-tips' $s3.review
  $r=Invoke-DietAction 'restore'
  Assert-Diet (!$script:store.ContainsKey('SubscribedContent-310093Enabled')) 'Original missing value not restored'
  $script:store.Enabled='1'
  $script:store.RotatingLockScreenOverlayEnabled='1'
  $s4=Invoke-DietAction 'scan'
  $batch='widgets-prelaunch,outlook-offer,welcome-tips,advertising-id,lock-offers'
  $res=Invoke-DietAction 'apply' $batch $s4.review
  Assert-Diet ($res.applied.Count -eq 5 -and $script:store.Enabled -eq '0' -and $script:store.RotatingLockScreenOverlayEnabled -eq '0') 'Five-setting batch'
  $undo=Invoke-DietAction 'restore'
  Assert-Diet ($undo.restored.Count -eq 5 -and $script:store.Enabled -eq '1' -and $script:store.RotatingLockScreenOverlayEnabled -eq '1') 'Five-setting restore'
  $doc=Get-DietScan
  $doc.utcTicks=[string][datetime]::UtcNow.AddDays(-2).Ticks
  $doc.PSObject.Properties.Remove('review')
  Write-DietObject 'scan.json' $doc
  Assert-DietDenied {Invoke-DietAction 'apply' 'welcome-tips' (Get-DietScan).review} 'Stale snapshot allowed'
  Write-DietObject 'owned.json' @{schema=1;entries=@(@{id='arbitrary';key='Shell';path='Run';after='1';before='0'})}
  Assert-DietDenied {Invoke-DietAction 'restore'} 'Untrusted journal accepted'
  'PASS diet scan, stale review, allowlist, preflight, rollback, replay, restore, changed settings and bad journal'
}finally{
  foreach($file in 'scan.json','action.lock','owned.json'){
    $path=Join-Path $script:DietRoot $file
    if([IO.File]::Exists($path)){[IO.File]::Delete($path)}
  }
  if([IO.Directory]::Exists($script:DietRoot)){[IO.Directory]::Delete($script:DietRoot,$false)}
}

# Exercise discovery separately from the only code that can write preferences.
& {
  . (Join-Path $PSScriptRoot '..\installer\diet-evidence.ps1')
  $now=[datetime]::UtcNow
  function Get-WingLaunchEvidence($Problems){
    @{dates=@{'helper.exe'=$now.AddHours(-1)};sources=@{bam='snapshot'}}
  }
  function Get-ScheduledTask {
    [pscustomobject]@{TaskName='Vendor helper';TaskPath='\';State='Ready';Actions=@(@{Execute='"C:\Vendor Tools\helper.exe" -background'})}
  }
  function Get-CimInstance([string]$ClassName,$Property,$ErrorAction){
    if($ClassName -eq 'Win32_Service'){
      [pscustomobject]@{Name='VendorSvc';PathName='"C:\Vendor Tools\common.exe"';StartMode='Auto';ProcessId=29}
    }
    if($ClassName -eq 'Win32_SystemDriver'){
      [pscustomobject]@{Name='VendorDevice';PathName='\SystemRoot\system32\drivers\vendor.sys';State='Running';StartMode='Auto'}
    }
  }
  $inv=[pscustomobject]@{
    installed=@(@{program='unused.exe';publisher='Vendor'},@{program='unseen.exe';publisher='Vendor'})
    startup=@(@{name='Autostart';program='helper.exe'})
    services=@(@{name='VendorSvc';pid=29},@{name='UsesSvc';pid=0;requires='VendorSvc'})
    processes=@(@{name='helper.exe';pid=20;parent='runner.exe';ramMiB=8;commitMiB=142;handles=123},
                @{name='helper.exe';pid=21;parent='helper.exe';ramMiB=4;commitMiB=11;handles=8})
  }
  $usage=@{recent=@{};last=@{helper=$now.AddDays(-100);unused=$now.AddDays(-91)}}
  $problems=New-Object 'System.Collections.Generic.List[string]'
  Add-WingEvidence $inv $usage $problems
  $r=@{}
  foreach($a in $inv.dependencyReview){$r[$a.name]=$a}
  Assert-Diet ($problems.Count -eq 0 -and $inv.drivers[0].image -eq 'vendor.sys') 'Driver evidence lost'
  $row=$r['helper.exe']
  Assert-Diet ($row.ramMiB -eq 12 -and $row.commitMiB -eq 153 -and $row.handles -eq 131) 'Double count or lost cost'
  Assert-Diet ($row.startedBy -like '*Autostart*Vendor helper*' -and $row.dependsOn -eq 'runner.exe') 'Startup linkage'
  Assert-Diet ($row.status -eq '사용 공백 · 실행됨' -and !$row.selectable) 'Background launch misclassified'
  Assert-Diet ($r['unused.exe'].status -eq '90일 이상' -and $r['unused.exe'].ramMiB -eq 0) 'Dormant app'
  Assert-Diet ($r['unseen.exe'].status -eq '근거 부족') 'Missing history is not inactivity'
  Assert-Diet ($r['common.exe'].status -eq '보호' -and $r['common.exe'].dependsOn -match 'UsesSvc') 'Reverse dependency'
  'PASS app and driver evidence, linked autostart, missing usage and shared service protection'
}
