# Windows 10 has a virtualized per-extension list. Use only the signed-in
# user's visible Windows Settings page, never offsets, keystrokes or UserChoice writes.
function Test-Wing10FileRow([string]$text,[string]$ext){
  $ext -cmatch '^\.[a-z0-9]{1,20}$' -and $text.Trim() -match ('^'+[regex]::Escape($ext)+'(?:$|[,\s])')
}
function Get-Wing10Page {
  $page=Get-WingSettingsPage
  if(!$page){throw 'Windows Settings is no longer in front'}
  $page
}
function Invoke-Wing10Element($element){
  if(!$element -or !$element.Current.IsEnabled){throw 'Windows control unavailable'}
  if($element.Current.IsOffscreen){
    $element.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
    Start-Sleep -Milliseconds 120
  }
  $page=Get-Wing10Page
  if($page.Current.ProcessId -ne $element.Current.ProcessId -or $element.Current.IsOffscreen){throw 'Settings focus changed'}
  $element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Open-Wing10Types {
  Start-Process 'ms-settings:defaultapps'
  $names=@('Choose default apps by file type','파일 형식별 기본 앱 선택','파일 유형별 기본 앱 선택')
  for($i=0;$i -lt 50;$i++){
    Start-Sleep -Milliseconds 160
    $page=Get-WingSettingsPage
    if(!$page){continue}
    $links=@(foreach($type in 'Hyperlink','Button'){
      Get-WingControls $page $type | Where-Object {$_.Current.Name -in $names}
    })
    if($links.Count -eq 1){Invoke-Wing10Element $links[0];return}
    if($links.Count -gt 1){throw 'Ambiguous Windows file type page'}
  }
  throw 'Windows did not expose the file type settings link'
}
function Get-Wing10List {
  $page=Get-Wing10Page
  $found=@(Get-WingControls $page 'List'|Where-Object {
    !$_.Current.IsOffscreen -and @((Get-WingControls $_ 'ListItem')|Where-Object {$_.Current.Name -match '^\.[a-zA-Z0-9_-]+'}).Count -gt 0
  })
  if($found.Count -eq 1){return $found[0]}
  if($found.Count -gt 1){throw 'Ambiguous Windows defaults list'}
  # Some builds put the extension in a Text child of a nameless ListItem.
  $found=@(Get-WingControls $page 'List'|Where-Object {
    !$_.Current.IsOffscreen -and @((Get-WingControls $_ 'Text')|Where-Object {$_.Current.Name -match '^\.[a-zA-Z0-9_-]+$'}).Count -gt 0
  })
  if($found.Count -eq 1){return $found[0]}
}
function Get-Wing10RowButton($list,[string]$ext){
  $rows=@(Get-WingControls $list 'ListItem'|Where-Object {
    !$_.Current.IsOffscreen -and ((Test-Wing10FileRow $_.Current.Name $ext) -or
      @((Get-WingControls $_ 'Text')|Where-Object {$_.Current.Name -ieq $ext}).Count -eq 1)
  })
  if(!$rows.Count){return}
  if($rows.Count -ne 1){throw "Ambiguous file type ($ext)"}
  $buttons=@(Get-WingControls $rows[0] 'Button'|Where-Object {$_.Current.IsEnabled})
  if($buttons.Count -ne 1){throw "No unique file type button ($ext)"}
  $buttons[0]
}
function Set-Wing10Choice($button,$entry){
  $ext=$entry.Extension
  if(!(Test-Path -LiteralPath $entry.Expected -PathType Leaf)){throw "Missing target for $ext"}
  $title=Get-WingPickerTitle $entry.Tool $ext
  if((Get-WingEffectiveApp $ext) -ieq $entry.Expected){return}
  Invoke-Wing10Element $button
  for($k=0;$k -lt 25;$k++){
    Start-Sleep -Milliseconds 120
    $page=Get-Wing10Page
    $choices=@(Get-WingControls $page 'ListItem'|Where-Object {
      !$_.Current.IsOffscreen -and $_.Current.IsEnabled -and (Test-WingPickerName $_.Current.Name $title)
    })
    if($choices.Count -gt 1){throw "Ambiguous app name for $ext"}
    if($choices.Count -ne 1){continue}
    $picker=[System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($choices[0])
    if(!$picker -or $picker.Current.ControlType -ne [System.Windows.Automation.ControlType]::List){throw 'Unknown app list'}
    if(@(Get-WingControls $picker 'ListItem'|Where-Object {$_.Current.Name -match '^\.'}).Count){throw 'Unexpected type list'}
    if((Get-WingPickerTitle $entry.Tool $ext) -cne $title){throw 'App identity changed'}
    $null=Get-Wing10Page
    $pattern=$null
    if($choices[0].TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){$pattern.Invoke()}
    elseif($choices[0].TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pattern)){$pattern.Select()}
    else{throw "Unsupported app chooser ($ext)"}
    Confirm-WingSelection $ext $entry.Expected
    return
  }
  throw "Windows needs your choice ($ext)"
}
function Invoke-Wing10Defaults($todo){
  Open-Wing10Types
  $pending=@{}
  foreach($item in $todo){$pending[$item.Extension]=$item}
  $list=$null
  for($n=0;$n -lt 65 -and !$list;$n++){Start-Sleep -Milliseconds 180;$list=Get-Wing10List}
  if(!$list){throw 'File type list unavailable'}
  $scroll=$null
  $canScroll=$list.TryGetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern,[ref]$scroll)
  if($canScroll -and $scroll.Current.VerticallyScrollable){$scroll.SetScrollPercent(-1,0);Start-Sleep -Milliseconds 180}
  $limit=[Diagnostics.Stopwatch]::StartNew()
  for($pageNo=0;$pageNo -lt 200 -and $limit.Elapsed.TotalSeconds -lt 95;$pageNo++){
    $list=Get-Wing10List
    if(!$list){throw 'Settings list changed'}
    $labels=@(Get-WingControls $list 'ListItem'|Where-Object {!$_.Current.IsOffscreen}|ForEach-Object {($_.Current.Name -split '[,\s]')[0]})
    $labels+=@(Get-WingControls $list 'Text'|Where-Object {!$_.Current.IsOffscreen}|ForEach-Object {$_.Current.Name})
    foreach($ext in @($labels|Where-Object {$_ -and $pending.ContainsKey($_)}|Select-Object -Unique)){
      $button=Get-Wing10RowButton (Get-Wing10List) $ext
      if(!$button){continue}
      Set-Wing10Choice $button $pending[$ext]
      $pending.Remove($ext)
      if(!$pending.Count){return}
    }
    if(!$canScroll -or !$scroll.Current.VerticallyScrollable -or $scroll.Current.VerticalScrollPercent -ge 100){break}
    $null=Get-Wing10Page
    $scroll.Scroll([System.Windows.Automation.ScrollAmount]::NoAmount,[System.Windows.Automation.ScrollAmount]::LargeIncrement)
    Start-Sleep -Milliseconds 120
  }
  if($pending.Count){throw 'Some Windows file types require confirmation'}
}
