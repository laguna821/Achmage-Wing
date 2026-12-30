# Static script embedded in Wing. No task registration, elevation or generic process stop.
$ErrorActionPreference = 'Stop'
# The parent can be PowerShell 7. Only load the matching Windows inbox modules.
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
try {
    $expected = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'AMD\Performance Profile Client\AUEPMaster.exe'
    $target = [int]$env:WING_COLLECTOR_PID
    $birth = [long]$env:WING_COLLECTOR_BORN
    $self = [Diagnostics.Process]::GetCurrentProcess()
    if ($self.SessionId -eq 0 -or $target -le 0 -or $birth -le 0) {exit 2}
    $person = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ((New-Object Security.Principal.WindowsPrincipal($person)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {exit 2}
    $schedule = New-Object -ComObject Schedule.Service
    $schedule.Connect()
    $task = $schedule.GetFolder('\').GetTask('StartAUEP')
    $d = $task.Definition
    $user = $d.Principal.UserId
    if ($user -notin @($person.Name, $person.User.Value, [Environment]::UserName)) {exit 2}
    if (!$task.Enabled -or $d.Actions.Count -ne 1 -or $d.Actions.Item(1).Path.Trim('"') -ne $expected -or $d.Actions.Item(1).Arguments) {exit 2}
    $instances = $task.GetInstances(0)
    if ($instances.Count -ne 1) {exit 2}
    $run = $instances.Item(1)
    if ($run.EnginePID -ne $target -or $run.CurrentAction -ne $expected) {exit 2}
    $signature = Get-AuthenticodeSignature -LiteralPath $expected
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '^CN=Advanced Micro Devices(,|$)') {exit 2}
    $app = [Diagnostics.Process]::GetProcessById($target)
    if ($app.SessionId -ne $self.SessionId -or $app.ProcessName -ne 'AUEPMaster' -or $app.StartTime.ToFileTimeUtc() -ne $birth -or $app.MainWindowHandle -ne 0 -or $app.HandleCount -lt 32768) {exit 2}
    $homeDir = Join-Path $env:LOCALAPPDATA 'Achmage\Wing'
    if ((Test-Path -LiteralPath "$homeDir\maintenance.paused") -or (Test-Path -LiteralPath "$homeDir\handoff.pending")) {exit 2}
    $run.Refresh()
    if ($run.State -ne 4 -or $run.EnginePID -ne $target -or $run.CurrentAction -ne $expected -or $app.HasExited) {exit 2}
    $run.Stop()
    if ($app.WaitForExit(4000)) {exit 0}
    exit 3
} catch {
    $errorObject = $_.Exception
    while ($null -ne $errorObject) {
        if ($errorObject.HResult -eq -2147024891 -or $errorObject -is [UnauthorizedAccessException]) {exit 5}
        $errorObject = $errorObject.InnerException
    }
    exit 4
}
