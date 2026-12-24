# Run from an unpacked release in an elevated PowerShell for the donating user.
$ErrorActionPreference = 'Stop'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Open PowerShell as administrator to register the startup task.'
}
if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA is required.' }
$bin = Join-Path $env:LOCALAPPDATA 'good-runner\bin'
$state = Join-Path $env:LOCALAPPDATA 'good-runner\state.json'
foreach ($name in @('good-runner.exe', 'gr-engine.exe', 'images.manifest', 'images.manifest.sig')) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)) { throw "Missing release file: $name" }
}
New-Item -ItemType Directory -Force -Path $bin | Out-Null
foreach ($name in @('good-runner.exe', 'gr-engine.exe', 'images.manifest', 'images.manifest.sig')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $bin $name) -Force
}
$exe = Join-Path $bin 'good-runner.exe'
# Linux jobs run in a Hyper-V Linux VM. Registering its host socket and letting this
# account manage VMs need the elevation this installer already has.
$hasLinux = Select-String -LiteralPath (Join-Path $bin 'images.manifest') -SimpleMatch 'goodrunner.dev/linux-x64-hyperv@sha256:' -Quiet
if ($hasLinux -and (Get-Command New-VM, New-VHD -ErrorAction SilentlyContinue).Count -eq 2) {
    try {
        $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Virtualization\GuestCommunicationServices\00000400-facb-11e6-bd58-64006a7986d3'
        New-Item -Path $key -Force | Out-Null
        Set-ItemProperty -Path $key -Name ElementName -Value 'good-runner guest'
        $hyperVAdmins = Get-LocalGroup -SID 'S-1-5-32-578'
        if (-not (Get-LocalGroupMember -Group $hyperVAdmins -Member $identity.Name -ErrorAction SilentlyContinue)) {
            Add-LocalGroupMember -Group $hyperVAdmins -Member $identity.Name
        }
        & $exe hyperv-image pull
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Linux guest not downloaded. Linux jobs stay off until this works: good-runner hyperv-image pull' }
    } catch {
        Write-Warning "Linux jobs on this PC are off: $($_.Exception.Message)"
    }
}
$global:LASTEXITCODE = 0
if (-not (Test-Path -LiteralPath $state)) {
    & $exe enrol --state $state
    if ($LASTEXITCODE -ne 0) { throw 'Enrollment failed.' }
}
& $exe status --state $state
if ($LASTEXITCODE -ne 0) { throw 'Cannot load enrolled state.' }
# Windows container jobs need Docker in Windows containers mode and the signed job image.
$hasImage = Select-String -LiteralPath (Join-Path $bin 'images.manifest') -SimpleMatch '-job:windows@sha256:' -Quiet
if ($hasImage -and (Get-Command docker -ErrorAction SilentlyContinue) -and (docker info --format '{{.OSType}}' 2>$null) -eq 'windows') {
    & $exe windows-image pull
    if ($LASTEXITCODE -ne 0) { Write-Warning 'Windows job image not pulled. Windows container jobs stay off until this works: good-runner windows-image pull' }
}
# The image is optional, so neither docker probe may fail the installer.
$global:LASTEXITCODE = 0
$action = New-ScheduledTaskAction -Execute $exe -Argument ('run --state "{0}"' -f $state)
$trigger = New-ScheduledTaskTrigger -AtStartup
$taskPrincipal = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType S4U -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit (New-TimeSpan -Seconds 0)
Register-ScheduledTask -TaskName 'good-runner' -Action $action -Trigger $trigger -Principal $taskPrincipal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName 'good-runner'
