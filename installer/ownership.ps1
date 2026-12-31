# The Windows account chooses default apps. Only registrations owned by this install are reversible here.
$PathReceipt=Join-Path $HomeDir 'path-owner.json'
# New-Item goes through every neighbour of a missing key, and fails when another program deletes one
# of them at that moment.
function New-WingKey([string]$path){[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($path.Substring(6)).Dispose()}
function Get-UserPath {
  $key=Get-Item -LiteralPath 'HKCU:\Environment' -ErrorAction SilentlyContinue
  if($key){return $key.GetValue('Path',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)}
}
function Set-UserPath($value){
  if($null -eq $value){
    Remove-ItemProperty -LiteralPath 'HKCU:\Environment' -Name Path -ErrorAction Stop
  }else{
    New-WingKey 'HKCU:\Environment'
    $key=Get-Item -LiteralPath 'HKCU:\Environment'
    $kind=if($key.GetValueNames() -contains 'Path'){$key.GetValueKind('Path').ToString()}else{'ExpandString'}
    [void](New-ItemProperty -LiteralPath 'HKCU:\Environment' -Name Path -Value $value -PropertyType $kind -Force)
  }
}
function Add-WingPath {
  $old=Get-UserPath
  if(($old -split ';') -contains $Root){return}
  $next=if($old){$old+';'+$Root}else{$Root}
  Write-WingText $PathReceipt (@{root=$Root;original=$old;installed=$next}|ConvertTo-Json -Compress)
  Set-UserPath $next
}
function Remove-WingPath {
  if(!(Test-Path -LiteralPath $PathReceipt)){return}
  $record=Read-WingRecord $PathReceipt
  if($record -and $record.root -ne $Root){return}
  $value=Get-UserPath
  if($record -and $value -ceq $record.installed){$next=$record.original}
  elseif(($value -split ';') -contains $Root){$next=(($value -split ';')|Where-Object {$_ -ne $Root}) -join ';'}
  else{$next=$value}
  if($value -cne $next){Set-UserPath $next}
  [IO.File]::Delete($PathReceipt)
}
function Get-WingOpenApps {
  @(Get-Inventory|Where-Object Name -NotIn 'wing-session','smooth','leopardwm','leopardwm-watchdog','lwm','leopardwm-cli','pwsh')
}
# Asks each window to close, as its own close button would. An app with unsaved work puts up its
# own question and stays. A capture or a recording is never interrupted.
function Close-WingApps {
  $asked=@{}
  for($i=0;$i -lt 40;$i++){
    $open=@(Get-WingOpenApps|Where-Object Name -NE 'wing-capture')
    if(!$open.Count){return}
    foreach($app in $open){
      $p=Get-Process -Id $app.Pid -ErrorAction SilentlyContinue
      if(!$p){continue}
      try{
        $window=$p.MainWindowHandle
        if($window -ne [IntPtr]::Zero -and !$asked[$window]){
          $asked[$window]=$true
          [void]$p.CloseMainWindow()
        }
      }catch{}finally{$p.Dispose()}
    }
    Start-Sleep -Milliseconds 125
  }
}
function Assert-AppsClosed {
  Close-WingApps
  if((Test-Path -LiteralPath "$Root\wing-keeper.exe") -and (Own-Process "$Root\files\rustyfiles.exe")){
    # The RustyFiles UI thread checks for windows and running file operations.
    # A visible or busy instance always blocks replacement.
    $null=& $Aw search '::wing-retire-idle'
    for($i=0;$i -lt 24 -and (Own-Process "$Root\files\rustyfiles.exe");$i++){Start-Sleep -Milliseconds 125}
  }
  $open=@(Get-WingOpenApps)
  if($open.Count){
    throw ((Local-Label 'Save your work and close these Wing apps|작업을 저장하고 다음 Wing 앱을 닫아 주세요')+': '+(($open.Name|Select-Object -Unique) -join ', '))
  }
}
function Convert-WingSelection([string]$bits,[string]$layout){
  if($layout -notin 'single','side','stacked' -or $bits.Length -ne $Features.Count -or $bits -cnotmatch '^[01]+$'){throw 'Invalid feature selection'}
  $c=@{layout=$layout}
  for($i=0;$i -lt $Features.Count;$i++){$c[$Features[$i].key]=[string]$bits[$i]}
  foreach($f in $Features){
    if(($f.needs -and $c[$f.needs] -ne '1') -or ($f.stacked -and $layout -ne 'stacked')){$c[$f.key]='0'}
  }
  return $c
}
# Setup without questions: the stored choices, or every feature that fits this PC.
function Install-Wing {
  Write-WingStep 'Connecting the taskbar, shortcuts, file manager and apps.|작업 표시줄, 단축키, 파일 관리자와 앱을 연결합니다.'
  # A feature that the earlier version did not have yet starts out on, as in the settings window.
  $bits=foreach($f in $Features){if($cfg.layout -and $cfg.ContainsKey($f.key)){[int]($cfg[$f.key] -eq '1')}else{1}}
  $c=Convert-WingSelection (-join $bits) (Get-Layout)
  if(!$cfg.layout){$c.defaults='auto'}
  Apply-Choices $c
}
function Apply-Choices($c) {
  # Setup goes on when one part fails, and reports it at the end.
  $install=$Action -in 'install','configure'
  if(!$install){Assert-RegistrationFree $c}
  elseif($c.files -eq '1' -and $c.name_index -eq '1'){Initialize-WingCloudNames}
  $previous=Read-Options
  # Whether Wing may set the default apps of Windows: auto or ask.
  if(!$c.defaults -and $previous.defaults){$c.defaults=$previous.defaults}
  $saved=if(Test-Path -LiteralPath $SettingsFile){[IO.File]::ReadAllText($SettingsFile)}
  if(!$install -and $c.associations -eq '1'){Save-Choices}
  # Keep the original receipt across an in-place settings change. Starting
  # the standalone downloaded Smooth here can trigger a Windows warning.
  $restart=(Test-Path -LiteralPath $OriginalFile) -and $previous.bar -eq '1' -and $c.bar -eq '1'
  # The stage step has already stopped the session of an upgrade.
  if($Action -ne 'install' -and (Test-Path -LiteralPath $OriginalFile)){Stop-Session $false (!$restart)}
  $pathBefore=Test-Path -LiteralPath $PathReceipt
  try{
    Write-Options $c
    if(!$install){Add-WingPath}
    Start-Session $c
    if($install){
      Invoke-WingPart $script:SessionResult path {Add-WingPath}
      Invoke-WingPart $script:SessionResult apps {
        Assert-RegistrationFree $c
        if($c.associations -eq '1'){Save-Choices}
        Unregister-Apps $c
        Restore-WingChoices $c
        if($c.associations -eq '1'){Register-Apps $c}
      }
      Save-WingReport $script:SessionResult
    }else{
      Unregister-Apps $c
      Restore-WingChoices $c
      if($c.associations -eq '1'){Register-Apps $c}
    }
  }catch{
    $cause=$_
    # The way back goes on, and the user sees why setup failed, not why the way back was incomplete.
    if(Test-Path -LiteralPath $OriginalFile){try{Stop-Session $false $true}catch{Write-WingStep $_.Exception.Message}}
    Unregister-Apps $previous
    if($cause.Exception -is [OperationCanceledException]){$restart=$false}
    if($saved){
      Write-WingText $SettingsFile $saved
      if($previous.associations -eq '1'){Register-Apps $previous}
      if($restart -and !$install){Start-Session $previous}
    }elseif(Test-Path -LiteralPath $SettingsFile){[IO.File]::Delete($SettingsFile)}
    if(!$pathBefore){Remove-WingPath}
    if(!$saved -and (Test-Path -LiteralPath $TypeReceipt)){[IO.File]::Delete($TypeReceipt)}
    throw $cause
  }
  # Setup sets the default apps later, in its finish step.
  if($install){return}
  # A declined or unavailable Settings page must not undo a successful change.
  if($c.associations -eq '1' -and ($previous.associations -ne '1' -or
      @('note','photo','media').Where({$c[$_] -eq '1' -and $previous[$_] -ne '1'}).Count)){
    try{Show-WingDefaultReview $c -FirstRun}
    catch{
      Add-Type -AssemblyName System.Windows.Forms
      [void][Windows.Forms.MessageBox]::Show((Local-Label 'Wing is installed. Run aw defaults to review file types.|Wing이 설치됐습니다. aw defaults로 기본 앱을 다시 확인하세요.'),'Achmage Wing')
    }
  }
}
