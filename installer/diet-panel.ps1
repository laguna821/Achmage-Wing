Add-Type -AssemblyName System.Windows.Forms,System.Drawing
function New-DietPanel {
  [Windows.Forms.Application]::EnableVisualStyles()
  $form=New-Object Windows.Forms.Form
  $form.Text='Achmage Wing  ·  시스템 다이어트'
  $form.StartPosition='CenterScreen'
  $form.Font=[Drawing.Font]::new('Segoe UI',10)
  $form.BackColor=[Drawing.Color]::White
  $form.AutoScaleMode='Dpi'
  $form.AutoScaleDimensions=[Drawing.SizeF]::new(96,96)
  $form.MinimumSize=[Drawing.Size]::new(684,460)
  $form.ClientSize=[Drawing.Size]::new(1070,698)
  $layout=New-Object Windows.Forms.TableLayoutPanel
  $layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=5
  $layout.Padding=[Windows.Forms.Padding]::new(16)
  [void]$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
  foreach($size in 'AutoSize','AutoSize','Percent','AutoSize','AutoSize'){
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new($size,100))
  }
  $form.Controls.Add($layout)
  $caption=New-Object Windows.Forms.Label
  $caption.Text='시스템 다이어트';$caption.AutoSize=$true
  $caption.Font=[Drawing.Font]::new($form.Font.FontFamily,16,[Drawing.FontStyle]::Bold)
  $caption.ForeColor=[Drawing.Color]::FromArgb(26,44,78)
  $layout.Controls.Add($caption,0,0)
  $summary=New-Object Windows.Forms.Label
  $summary.AutoSize=$true;$summary.Dock='Fill'
  $summary.Margin=[Windows.Forms.Padding]::new(3,6,3,10)
  $summary.Text='설정과 시작 항목을 읽는 중입니다.'
  $layout.Controls.Add($summary,0,1)
  $tabs=New-Object Windows.Forms.TabControl
  $tabs.Dock='Fill'
  $layout.Controls.Add($tabs,0,2)
  $grids=@{}
  foreach($key in 'items','inventory'){
    $tab=New-Object Windows.Forms.TabPage
    $tab.Text=if($key -eq 'items'){'   변경 검토   '}else{'   전체 조사   '}
    $tab.BackColor=[Drawing.Color]::White;$tabs.TabPages.Add($tab)
    $grid=New-Object Windows.Forms.DataGridView
    $grid.Dock='Fill';$grid.BackgroundColor=[Drawing.Color]::White
    $grid.BorderStyle='None';$grid.RowHeadersVisible=$false
    $grid.SelectionMode='FullRowSelect';$grid.MultiSelect=$false
    $grid.AllowUserToAddRows=$false;$grid.AllowUserToDeleteRows=$false
    $grid.AllowUserToResizeRows=$false;$grid.AllowUserToOrderColumns=$false
    $grid.ColumnHeadersHeightSizeMode='AutoSize'
    $grid.AutoSizeColumnsMode='Fill'
    $grid.RowTemplate.Height=$form.Font.Height+14
    $grid.EnableHeadersVisualStyles=$false
    $grid.ColumnHeadersDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(235,241,249)
    $grid.ColumnHeadersDefaultCellStyle.Padding=[Windows.Forms.Padding]::new(4)
    $grid.GridColor=[Drawing.Color]::FromArgb(229,234,242)
    $grid.DefaultCellStyle.SelectionBackColor=[Drawing.Color]::FromArgb(216,235,255)
    $grid.DefaultCellStyle.SelectionForeColor=[Drawing.Color]::FromArgb(17,47,86)
    $grid.DefaultCellStyle.Padding=[Windows.Forms.Padding]::new(3)
    $grid.AlternatingRowsDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(249,251,254)
    $grids[$key]=$grid
    $tab.Controls.Add($grid)
    if($key -eq 'items'){
      $check=New-Object Windows.Forms.DataGridViewCheckBoxColumn
      $check.Name='select';$check.HeaderText='선택';$check.MinimumWidth=54;$check.FillWeight=7
      [void]$grid.Columns.Add($check)
      foreach($col in @(@('title','항목',27),@('status','상태',15),@('ram','앱 MiB',10),@('last','실행 흔적',13),@('impact','영향과 범위',36))){
        $i=$grid.Columns.Add($col[0],$col[1])
        $grid.Columns[$i].ReadOnly=$true;$grid.Columns[$i].FillWeight=$col[2];$grid.Columns[$i].MinimumWidth=76
      }
      $grid.AutoSizeRowsMode='AllCells'
      $grid.Columns['impact'].DefaultCellStyle.WrapMode='True'
      $grid.Columns['title'].DefaultCellStyle.WrapMode='True'
    }else{
      $grid.ReadOnly=$true
      $picker=New-Object Windows.Forms.ComboBox
      $picker.DropDownStyle='DropDownList';$picker.Dock='Top'
      $tab.Controls.Add($picker)
    }
  }
  $hint=New-Object Windows.Forms.Label
  $hint.AutoSize=$true;$hint.Dock='Fill';$hint.Margin=[Windows.Forms.Padding]::new(3,8,3,7)
  $hint.ForeColor=[Drawing.Color]::FromArgb(64,84,105)
  $hint.Text="최근 90일 기록은 실행 단서입니다. 앱 메모리는 중복 표시될 수 있어 절감량으로 합산하지 마세요."
  $layout.Controls.Add($hint,0,3)
  $buttons=New-Object Windows.Forms.FlowLayoutPanel
  $buttons.FlowDirection='RightToLeft';$buttons.Dock='Fill';$buttons.AutoSize=$true
  $layout.Controls.Add($buttons,0,4)
  $ctrl=@{}
  foreach($spec in @(@('apply','선택 적용'),@('scan','다시 검사'),@('restore','전체 복원'),@('startup','Windows 시작 앱'))){
    $btn=New-Object Windows.Forms.Button
    $btn.Text=$spec[1];$btn.AutoSize=$true;$btn.Padding=[Windows.Forms.Padding]::new(10,4,10,4)
    if($spec[0] -eq 'apply'){
      $btn.FlatStyle='Flat';$btn.BackColor=[Drawing.Color]::FromArgb(28,83,161);$btn.ForeColor=[Drawing.Color]::White
    }else{$btn.UseVisualStyleBackColor=$true}
    $buttons.Controls.Add($btn);$ctrl[$spec[0]]=$btn
  }
  $area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $form.MaximumSize=[Drawing.Size]::new($area.Width,$area.Height)
  [pscustomobject]@{
    form=$form;summary=$summary;review=$grids.items;detail=$grids.inventory;picker=$picker;buttons=$ctrl;tabs=$tabs;hint=$hint
    keys=[ordered]@{dependencyReview='앱별 의존성';drivers='드라이버';reviewList='90일 사용 검토';observations='실행 앱별 집계';installed='설치 앱';packages='패키지';startup='로그인 실행';tasks='예약 작업';services='서비스와 의존성';processes='프로세스';associations='파일과 URL 연결';extensions='셸 확장과 동기화 공급자'}
    data=$null;pending=$null;worker=$null;mode='';notice='';busy=$false
  }
}
function Set-DietInventoryView($Ui){
  if(!$Ui.data -or $Ui.picker.SelectedIndex -lt 0){return}
  $name=@($Ui.keys.Keys)[$Ui.picker.SelectedIndex]
  $grid=$Ui.detail;$grid.Rows.Clear();$grid.Columns.Clear()
  $rows=@($Ui.data.inventory.$name)
  if(!$rows.Count -or $null -eq $rows[0]){return}
  $titles=@{backgroundSeen='실행 기록';pids='PID 목록';image='실행 이미지';device='장치';deviceClass='장치 종류';signed='서명';role='역할';status='상태';lastUse='사용자 실행 단서';startedBy='실행 주체';dependsOn='의존 관계';action='권장 처리';weight='우선순위';name='이름';program='실행 파일';level='등급';source='출처';reason='분류 근거';lastSeen='실행 흔적';ramMiB='전용 MiB';commitMiB='커밋 MiB';owner='소속';processes='개수';recent='최근 90일';focusHint='포커스 단서';publisher='제작사';version='버전';scope='범위';location='등록 위치';display='표시명';mode='시작 방식';requires='필요 서비스';state='상태';triggers='실행 조건';handler='연결 프로그램';type='종류';parent='부모';handles='핸들';ioBytesSec='입출력 B/s';protected='보호';framework='공유 구성'}
  $fields=@($rows[0].PSObject.Properties.Name|Where-Object {$_ -ne 'selectable'})
  if($name -eq 'dependencyReview'){$fields=@('name','status','ramMiB','action','lastUse','reason','startedBy','dependsOn','commitMiB','handles','cpu','ioBytesSec','role','pids','owner','backgroundSeen','publisher','weight')}
  foreach($f in $fields){
    $heading=if($titles[$f]){$titles[$f]}else{$f}
    $i=$grid.Columns.Add($f,$heading)
    $grid.Columns[$i].MinimumWidth=if($f -in 'name','reason','program','display','action','triggers','startedBy','dependsOn','requires','handler'){172}else{83}
  }
  $grid.SuspendLayout()
  try{
    foreach($row in $rows){
      $vals=[object[]]::new($fields.Count)
      for($i=0;$i -lt $fields.Count;$i++){
        $v=$row.($fields[$i])
        if($v -is [Array]){$v=$v -join ', '}
        if($v -is [bool]){$v=if($v){'예'}else{'아니요'}}
        $vals[$i]=$v
      }
      [void]$grid.Rows.Add($vals)
    }
  }finally{$grid.ResumeLayout()}
}
function Set-DietReview($Ui,$Data){
  $Ui.data=$Data
  $status=@{ready='선택 가능';off='이미 꺼짐';unavailable='해당 설정 없음';owned='Wing 적용';changed='외부 변경';unknown='확인 필요';protected='보호';manual='직접 검토'}
  $grid=$Ui.review;$grid.Rows.Clear();$ready=0
  foreach($r in $Data.items){
    $ram=if($null -ne $r.ramMiB){$r.ramMiB}else{'–'}
    $last=if($r.lastSeen){$r.lastSeen}else{'–'}
    $i=$grid.Rows.Add([object[]]@($false,$r.label,$status[$r.status],$ram,$last,$r.impact))
    $row=$grid.Rows[$i];$row.Tag=$r
    if(!$r.selectable){
      $row.Cells[0].ReadOnly=$true
      $row.DefaultCellStyle.ForeColor=[Drawing.Color]::FromArgb(93,107,125)
    }else{$ready++}
  }
  $Ui.picker.Items.Clear()
  foreach($k in $Ui.keys.Keys){$n=if($null -eq $Data.inventory.$k){0}else{@($Data.inventory.$k).Count};[void]$Ui.picker.Items.Add("$($Ui.keys[$k])    $n")}
  $Ui.picker.SelectedIndex=if($Data.inventory.dependencyReview){0}else{2}
  $note=if($Data.issues.Count){"    확인 제한  $($Data.issues -join ', ')"}else{''}
  $unavailable=@($Data.inventory.evidenceSources.PSObject.Properties|Where-Object {$_.Value -eq 'no-access'}|ForEach-Object {$_.Name})
  if($unavailable.Count){$note+='   ·   읽기 제한  '+($unavailable -join ', ')}
  $Ui.summary.Text="$($Ui.notice)선택 가능 $ready   ·   Wing 적용 기록 $($Data.ownedCount)   ·   실행 기록 $($Data.historyEntries)건$note"
  $Ui.notice=''
}
function Start-DietPanelWork($Ui,[string]$Mode,[string]$Ids=''){
  if($Ui.busy){return}
  $Ui.busy=$true;$Ui.mode=$Mode
  foreach($btn in $Ui.buttons.Values){$btn.Enabled=$false}
  $Ui.review.Enabled=$false
  $Ui.summary.Text=if($Mode -eq 'scan'){'실행 기록과 백그라운드 항목을 확인하고 있습니다.'}else{'선택한 설정과 복원 기록을 확인하고 있습니다.'}
  $worker=[PowerShell]::Create()
  $Ui.worker=$worker
  $scriptBlock={
    param($engine,$action,$ids,$review)
    $ErrorActionPreference='Stop';$ProgressPreference='SilentlyContinue'
    . $engine
    Invoke-DietAction $action $ids $review
  }
  [void]$worker.AddScript($scriptBlock.ToString()).AddArgument((Join-Path $PSScriptRoot 'diet-engine.ps1')).AddArgument($Mode).AddArgument($Ids).AddArgument([string]$Ui.data.review)
  $Ui.pending=$worker.BeginInvoke()
}
function Complete-DietPanelWork($Ui){
  if(!$Ui.busy -or !$Ui.pending.IsCompleted){return}
  $next=$false
  try{
    $out=$Ui.worker.EndInvoke($Ui.pending)[-1]
    if($Ui.mode -eq 'scan'){Set-DietReview $Ui $out}
    else{
      $Ui.notice=if($Ui.mode -eq 'apply'){"적용 $($out.applied.Count)건. 다음 로그인에서 효과를 확인하세요.    "}else{"복원 $($out.restored.Count)건 · 외부 변경 유지 $($out.keptExternal.Count)건    "}
      $next=$true
    }
  }catch{
    $Ui.data=$null
    $Ui.summary.Text='확인 필요    '+$_.Exception.GetBaseException().Message
  }finally{
    $Ui.worker.Dispose();$Ui.worker=$null;$Ui.pending=$null;$Ui.busy=$false
    $Ui.review.Enabled=$true
    $Ui.buttons.scan.Enabled=$true;$Ui.buttons.startup.Enabled=$true
    $Ui.buttons.restore.Enabled=(!$Ui.data -or $Ui.data.ownedCount -gt 0)
    $Ui.buttons.apply.Enabled=($null -ne $Ui.data)
  }
  if($next){Start-DietPanelWork $Ui 'scan'}
}
function Show-DietPanel {
  $ui=New-DietPanel
  $timer=New-Object Windows.Forms.Timer
  $timer.Interval=200
  $timer.Add_Tick({Complete-DietPanelWork $ui})
  $ui.picker.Add_SelectedIndexChanged({Set-DietInventoryView $ui})
  $ui.tabs.Add_SelectedIndexChanged({
    $ui.hint.Text=if($ui.tabs.SelectedIndex -eq 0){'최근 90일 실행 단서와 앱별 점유량입니다. 중복 행을 더하지 마세요.'}else{'A 지정  ·  B 중복 가능  ·  C 장기 미사용 후보  ·  D 보조 기능  ·  E 판단 유보  ·  F 보호. 이 목록은 조회 전용입니다.'}
  })
  $ui.buttons.scan.Add_Click({Start-DietPanelWork $ui 'scan'})
  $ui.buttons.startup.Add_Click({
    $page=[Diagnostics.ProcessStartInfo]::new('ms-settings:startupapps');$page.UseShellExecute=$true
    try{[void][Diagnostics.Process]::Start($page)}catch{$ui.summary.Text='Windows 시작 앱 설정을 열 수 없습니다.'}
  })
  $ui.buttons.apply.Add_Click({
    [void]$ui.review.EndEdit()
    $selected=@($ui.review.Rows|Where-Object {$_.Tag.selectable -and $_.Cells[0].Value -eq $true}|ForEach-Object {$_.Tag})
    if(!$selected.Count){$ui.tabs.SelectedIndex=0;$ui.summary.Text='변경할 항목을 먼저 선택하세요.';return}
    $message="선택한 설정만 바꿉니다. 실행 중인 앱은 종료하지 않습니다."+[Environment]::NewLine+[Environment]::NewLine+($selected.label -join [Environment]::NewLine)
    if([Windows.Forms.MessageBox]::Show($ui.form,$message,'선택한 설정 적용','OKCancel','Question') -eq 'OK'){Start-DietPanelWork $ui 'apply' ($selected.id -join ',')}
  })
  $ui.buttons.restore.Add_Click({
    if([Windows.Forms.MessageBox]::Show($ui.form,'Wing이 바꾼 다이어트 설정을 되돌립니다. 직접 바꾼 값은 유지합니다.','전체 복원','OKCancel','Question') -eq 'OK'){Start-DietPanelWork $ui 'restore'}
  })
  $ui.form.Add_Shown({$timer.Start();Start-DietPanelWork $ui 'scan'})
  $ui.form.Add_FormClosing({
    param($sender,$eventArgs)
    if($ui.busy -and $ui.mode -ne 'scan'){$eventArgs.Cancel=$true}
  })
  try{[void]$ui.form.ShowDialog()}finally{
    $timer.Stop();$timer.Dispose()
    if($ui.worker){$ui.worker.Dispose()}
    $ui.form.Dispose()
  }
}
