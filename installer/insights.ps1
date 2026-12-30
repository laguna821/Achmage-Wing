# A single on-demand window. The controller owns the counters and all disk parsing.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$exe=Join-Path $PSScriptRoot 'aw.exe'
if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Wing controller missing.'}
$script:pending=$null
$script:jobName=''
$form=New-Object Windows.Forms.Form
$form.Text='Achmage Wing   ·   메모리와 장기 추세'
$form.AutoScaleMode='Dpi'
$form.StartPosition='CenterScreen'
$form.Font=New-Object Drawing.Font('Malgun Gothic',10)
$form.ClientSize=New-Object Drawing.Size(905,635)
$form.MinimumSize=New-Object Drawing.Size(855,510)
$heading=New-Object Windows.Forms.Label
$heading.SetBounds(22,16,850,35)
$heading.Font=New-Object Drawing.Font('Malgun Gothic',14,[Drawing.FontStyle]::Bold)
$heading.Text='메모리 분석'
$form.Controls.Add($heading)
$strip=New-Object Windows.Forms.FlowLayoutPanel
$strip.SetBounds(18,58,880,49)
$strip.Anchor='Top,Left,Right'
$form.Controls.Add($strip)
$output=New-Object Windows.Forms.RichTextBox
$output.SetBounds(22,114,861,448)
$output.Anchor='Top,Bottom,Left,Right'
$output.ReadOnly=$true
$output.Font=New-Object Drawing.Font('Malgun Gothic',10)
$output.BackColor=[Drawing.Color]::White
$output.ForeColor=[Drawing.Color]::FromArgb(25,44,61)
$output.DetectUrls=$false
$output.BorderStyle='FixedSingle'
$form.Controls.Add($output)
$footer=New-Object Windows.Forms.Label
$footer.SetBounds(22,576,860,53)
$footer.Anchor='Bottom,Left,Right'
$footer.Text='RAMMap은 저장된 시점의 분류입니다. 현재 사용량은 Argus에서 확인하세요.'
$form.Controls.Add($footer)
$clock=New-Object Windows.Forms.Timer
$clock.Interval=180
function Start-WingRead([string]$Kind){
  if($script:pending){return}
  $argsText=switch($Kind){
    'detail' {'ram detail'}
    'leaks' {'leaks'}
    'compare' {'compare'}
    'hourly' {'leaks hourly'}
    'baseline' {
      if([Windows.Forms.MessageBox]::Show($form,'지금 상태를 새 기준으로 저장할까요? 이전 수동 기준만 교체됩니다.','Wing 전후 비교','YesNo','Question') -ne 'Yes'){return}
      'compare baseline'
    }
    'import' {
      $pick=New-Object Windows.Forms.OpenFileDialog
      $pick.Title='Microsoft RAMMap에서 저장한 측정 파일을 고르세요'
      $pick.Filter='RAMMap (*.rmp)|*.rmp'
      $pick.RestoreDirectory=$true
      try{
        if($pick.ShowDialog($form) -ne 'OK'){return}
        $name=$pick.FileName
        if($name -notmatch '^[a-zA-Z]:\\[^"]+\.rmp$'){throw '로컬 디스크의 .rmp 파일을 선택하세요.'}
        'ram detail "'+$name+'"'
      }finally{$pick.Dispose()}
    }
    default {throw '지원하지 않는 요청입니다.'}
  }
  if(!$argsText){return}
  $si=New-Object Diagnostics.ProcessStartInfo
  $si.FileName=$exe;$si.Arguments=$argsText;$si.UseShellExecute=$false
  $si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
  $si.StandardOutputEncoding=[Text.Encoding]::UTF8;$si.StandardErrorEncoding=[Text.Encoding]::UTF8
  $si.CreateNoWindow=$true
  $script:jobName=$Kind
  $script:pending=[Diagnostics.Process]::Start($si)
  $script:stdout=$script:pending.StandardOutput.ReadToEndAsync()
  $script:stderr=$script:pending.StandardError.ReadToEndAsync()
  $strip.Enabled=$false
  $footer.Text='자료를 읽는 중입니다.'
  $clock.Start()
}
foreach($p in @(@('메모리 분류','detail'),@('RAMMap 열기','import'),@('누수 후보','leaks'),@('시간별 기록','hourly'),@('전후 비교','compare'),@('비교 기준 저장','baseline'))){
  $bt=New-Object Windows.Forms.Button
  $bt.Text=$p[0];$bt.Tag=$p[1];$bt.Width=126;$bt.Height=37
  $bt.add_Click({try{Start-WingRead $this.Tag}catch{$footer.Text=$_.Exception.Message}})
  $strip.Controls.Add($bt)
}
$clock.add_Tick({
  if(!$script:pending -or !$script:pending.HasExited -or !$script:stdout.IsCompleted -or !$script:stderr.IsCompleted){return}
  $clock.Stop()
  try{
    if($script:pending.ExitCode -eq 0){
      $output.Text=$script:stdout.Result.Trim()
      $footer.Text=switch($script:jobName){
        'detail' {'RAMMap 파일을 열면 측정 시점의 자료를 교체합니다. 실시간 값은 Argus에서 확인하세요.'}
        'import' {'검산 완료. 프로그램별 분류와 DLL·캐시 등은 일부 겹치므로 합산하지 마세요.'}
        'leaks' {'지속적인 증가 추세만 후보로 표시합니다. 사용 중인 앱은 자동 종료하지 않습니다.'}
        'hourly' {'시간별 집계는 최대 30일간 이 PC에 보관합니다.'}
        default {'실행 앱과 작업량이 달라지면 절감 효과와 섞일 수 있습니다.'}
      }
    }else{$footer.Text='측정 자료를 읽지 못했습니다. 마지막으로 성공한 기록은 유지됩니다.';$output.Text=$script:stderr.Result.Trim()}
    $output.Select(0,0);$output.ScrollToCaret()
  }catch{$footer.Text=$_.Exception.Message}
  finally{$script:pending.Dispose();$script:pending=$null;$strip.Enabled=$true}
})
$form.add_Shown({Start-WingRead 'detail'})
try{[void]$form.ShowDialog()}finally{
  $clock.Stop();$clock.Dispose()
  if($script:pending){$script:pending.Dispose()}
  $form.Dispose()
}
