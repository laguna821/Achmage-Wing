function Register-Apps($c){
  $map=$FileTypes
  foreach($tool in $map.Keys){
    $id="AchmageWing.$tool"
    $classes="HKCU:\Software\Classes\$id"
    $cap="Software\Achmage\Wing\Capabilities\$tool"
    if($c[$tool] -ne '1'){continue}
    [void](New-Item -Path "$classes\shell\open\command" -Force)
    Set-Item -LiteralPath "$classes\shell\open\command" -Value ('"'+$Aw+'" '+$tool+' "%1"')
    [void](New-Item -Path "HKCU:\$cap\FileAssociations" -Force)
    [void](New-ItemProperty -LiteralPath "HKCU:\$cap" -Name ApplicationName -Value "Achmage Wing $tool" -Force)
    [void](New-ItemProperty -LiteralPath "HKCU:\$cap" -Name ApplicationDescription -Value "Open with Achmage Wing $tool" -Force)
    foreach($ext in $map[$tool]){[void](New-ItemProperty -LiteralPath "HKCU:\$cap\FileAssociations" -Name $ext -Value $id -Force)}
    if(!(Test-Path 'HKCU:\Software\RegisteredApplications')){[void](New-Item -Path 'HKCU:\Software\RegisteredApplications')}
    [void](New-ItemProperty -LiteralPath 'HKCU:\Software\RegisteredApplications' -Name $id -Value $cap -Force)
  }
}
function Unregister-Apps($keep=@{}) {
  foreach($tool in $FileTypes.Keys){
    if($keep.associations -eq '1' -and $keep[$tool] -eq '1'){continue}
    $id="AchmageWing.$tool"
    $cap="Software\Achmage\Wing\Capabilities\$tool"
    $value=(Get-ItemProperty -LiteralPath 'HKCU:\Software\RegisteredApplications' -Name $id -ErrorAction SilentlyContinue).$id
    if($value -ne $cap){continue}
    $key=Get-Item -LiteralPath "HKCU:\Software\Classes\$id\shell\open\command" -ErrorAction SilentlyContinue
    if(!$key -or $key.GetValue('') -ne ('"'+$Aw+'" '+$tool+' "%1"')){continue}
    Remove-ItemProperty -LiteralPath 'HKCU:\Software\RegisteredApplications' -Name $id
    Remove-Item -LiteralPath "HKCU:\Software\Classes\$id" -Recurse
    Remove-Item -LiteralPath "HKCU:\$cap" -Recurse
  }
}
function Show-Settings($existing){
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  [Windows.Forms.Application]::EnableVisualStyles()
  $form=New-Object Windows.Forms.Form
  $form.Text='Achmage Wing'
  $form.AutoScaleMode='Dpi';$form.StartPosition='CenterScreen';$form.FormBorderStyle='FixedDialog';$form.MaximizeBox=$false
  $form.Font=[Drawing.Font]::new('Segoe UI',10)
  $form.ClientSize=[Drawing.Size]::new(664,589)
  $layout=Get-Layout
  $title=New-Object Windows.Forms.Label
  $title.Text='Achmage Wing     /     '+$layout
  $title.Font=[Drawing.Font]::new('Segoe UI',17,[Drawing.FontStyle]::Bold)
  $title.SetBounds(23,17,620,42);$form.Controls.Add($title)
  $subtitle=New-Object Windows.Forms.Label
  $subtitle.Text=Local-Label 'Choose integrations. Windows confirms default apps separately.|연결할 기능을 고르세요. 기본 앱은 Windows에서 직접 확정합니다.'
  $subtitle.SetBounds(25,65,610,30);$form.Controls.Add($subtitle)
  $checks=@{};$i=0
  foreach($key in $Labels.Keys){
    $box=New-Object Windows.Forms.CheckBox
    $box.Text=Local-Label $Labels[$key]
    if($key -like 'key_*'){$box.Text+='  '+(Local-Label $Features[$i].detail)}
    $box.SetBounds((25+315*[int]([Math]::Floor($i/12))),(102+31*($i%12)),306,29)
    $box.Checked=(!$existing.ContainsKey($key) -or $existing[$key] -eq '1')
    $form.Controls.Add($box);$checks[$key]=$box;$i++
  }
  $update={
    foreach($key in $Needs.Keys){
      $allowed=$checks[$Needs[$key]].Checked
      if($key -in 'vertical','wheel' -and $layout -ne 'stacked'){$allowed=$false}
      $checks[$key].Enabled=$allowed
    }
  }
  foreach($name in ($Needs.Values|Sort-Object -Unique)){$checks[$name].add_CheckedChanged($update)}
  & $update
  $all=New-Object Windows.Forms.Button;$all.Text=Local-Label 'Select all|전체 선택'
  $all.SetBounds(25,503,115,38);$all.add_Click({foreach($cb in $checks.Values){$cb.Checked=$true}});$form.Controls.Add($all)
  $none=New-Object Windows.Forms.Button;$none.Text=Local-Label 'Clear all|선택 해제'
  $none.SetBounds(148,503,110,38);$none.add_Click({foreach($cb in $checks.Values){$cb.Checked=$false}});$form.Controls.Add($none)
  $cancel=New-Object Windows.Forms.Button;$cancel.Text=Local-Label 'Cancel|취소'
  $cancel.SetBounds(372,503,106,38);$cancel.DialogResult='Cancel';$form.Controls.Add($cancel)
  $ok=New-Object Windows.Forms.Button;$ok.Text=Local-Label 'Save and start|저장하고 시작'
  $ok.SetBounds(488,503,149,38);$ok.DialogResult='OK';$form.Controls.Add($ok)
  $form.AcceptButton=$ok;$form.CancelButton=$cancel
  $hint=New-Object Windows.Forms.Label;$hint.SetBounds(25,552,610,28)
  $hint.Text=Local-Label 'Restore with aw off. Emergency desktop recovery: aw rescue.|원래 환경은 aw off, 긴급 복구는 aw rescue로 돌아갈 수 있습니다.'
  $form.Controls.Add($hint)
  try{
    if($form.ShowDialog() -ne 'OK'){if($Action -eq 'configure'){exit 2};return}
    $c=@{layout=$layout}
    foreach($key in $Labels.Keys){$c[$key]=[string][int]($checks[$key].Checked -and $checks[$key].Enabled)}
  }finally{$form.Dispose()}
  Apply-Choices $c
}
