# Run by the uninstaller, elevated, for the donating user.
$ErrorActionPreference = 'Continue'
# Elevated, so modules come from where only administrators can write, not from
# the donor's Documents.
$env:PSModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine') + ';' + (Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules')
Stop-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'good-runner' -Confirm:$false -ErrorAction SilentlyContinue
# The updater is ended before anything it looks after is removed.
Stop-ScheduledTask -TaskName 'good-runner-updater' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'good-runner-updater' -Confirm:$false -ErrorAction SilentlyContinue
$updater = Join-Path $env:ProgramFiles 'Good Runner\updater'
# All at once, so a supervising process cannot start its child again in between.
# The updater's downloaded versions are named after theirs.
$running = @(Get-Process good-runner, good-runner-app, gr-engine -ErrorAction SilentlyContinue) + @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$updater\*" })
$running | Stop-Process -Force -ErrorAction SilentlyContinue
$running | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $updater -Recurse -Force -ErrorAction SilentlyContinue
# good-runner-setup.exe shows this when it is done: the drive was away, or
# something kept the data from being removed.
$report = Join-Path $PSScriptRoot 'job-data-left.txt'
Remove-Item -LiteralPath $report -Force -ErrorAction SilentlyContinue
$left = @()
$record = Join-Path $PSScriptRoot 'donor'
try {
    . (Join-Path $PSScriptRoot 'donor.ps1')
    # Whoever setup installed for, which need not be the administrator removing it.
    $sid = Get-Content -LiteralPath $record -TotalCount 1 -ErrorAction SilentlyContinue
    $donor = if ($sid) { Resolve-Donor ([Security.Principal.SecurityIdentifier]::new($sid)) } else { Get-Donor }
    # Includes the self-updated app in app\ . The donor's jobs can write here, so
    # nothing in it is opened by this elevated script: see donor.ps1.
    $data = Join-Path $donor.LocalAppData 'good-runner'
    # Job data on a drive the donor chose goes first, while the note of where it
    # is still exists. The folder is the donor's to name, so the donor's own
    # program deletes it.
    $config = Join-Path $data 'storage.json'
    $program = Join-Path $data 'bin\good-runner.exe'
    $run = 'HKCU\Software\Microsoft\Windows\CurrentVersion'
    Invoke-Donor ('(reg delete "{0}\Run" /v GoodRunnerApp /f & reg delete "{0}\RunOnce" /v GoodRunnerSetup /f) >nul 2>&1 & exit 0' -f $run) -Minutes 2
    try {
        $said = @(Invoke-Donor ('if exist "{0}" if exist "{1}" "{1}" storage erase' -f $config, $program) -Quiet -Minutes 10)
        $said | Write-Host
        $left = @($said | Where-Object { $_ -match 'job data is left in' })
        if ($LASTEXITCODE -ne 0) { $left = @("Job data on the other drive was not removed: $($said -join ' ')") }
    } catch {
        $left = @("Job data on the other drive was not removed: $($_.Exception.Message)")
    }
    # rmdir removes a junction, not what is behind it, and its exit code does not
    # say whether it finished.
    Invoke-Donor ('(if exist "{0}" rmdir /s /q "{0}") & if exist "{0}" exit 1' -f $data) -Minutes 10
    if ($LASTEXITCODE -ne 0) { $left += "Some files are left in $data" }
} catch {
    $left += "Some files are left in your AppData\Local\good-runner: $($_.Exception.Message)"
}
Remove-Item -LiteralPath $record -Force -ErrorAction SilentlyContinue
if ($left) {
    # Some of it is what the donor's program printed: a few short lines of it.
    $left | Select-Object -First 8 | ForEach-Object { $_.Substring(0, [Math]::Min($_.Length, 500)) } | Set-Content -LiteralPath $report -Encoding UTF8
}
# Docker goes only if Good Runner put it there and the service still runs exactly
# that program: an administrator may have replaced it since. None of it is run
# from here, and anything added beside the three programs stays.
$docker = Join-Path $env:ProgramFiles 'docker'
$marker = Join-Path $PSScriptRoot 'docker-installed'
if (Test-Path -LiteralPath $marker) {
    $image = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\docker' -ErrorAction SilentlyContinue).ImagePath
    $program = if ($image -match '^\s*"([^"]*)"') { $Matches[1] } elseif ($image -match '^\s*(.+?\.exe)(\s|$)') { $Matches[1] }
    if ($program -eq (Join-Path $docker 'dockerd.exe') -and -not (Get-Service com.docker.service -ErrorAction SilentlyContinue)) {
        Stop-Service docker -Force -ErrorAction SilentlyContinue
        & "$env:SystemRoot\System32\sc.exe" delete docker
        foreach ($name in @('dockerd.exe', 'docker.exe', 'containerd-shim-runhcs-v1.exe')) {
            Remove-Item -LiteralPath (Join-Path $docker $name) -Force -ErrorAction SilentlyContinue
        }
        if ((Test-Path -LiteralPath $docker) -and -not (Get-ChildItem -LiteralPath $docker -Force)) { Remove-Item -LiteralPath $docker -Force -ErrorAction SilentlyContinue }
    }
    Remove-Item -LiteralPath $marker -Force
}
# Leave Hyper-V Administrators only where setup put the account there.
$added = Join-Path $PSScriptRoot 'hyperv-admin-added'
if (Test-Path -LiteralPath $added) {
    foreach ($sid in @(Get-Content -LiteralPath $added | Where-Object { $_ })) {
        Remove-LocalGroupMember -SID 'S-1-5-32-578' -Member $sid -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $added -Force
}
# Hyper-V and Virtual Machine Platform stay on: other things on this PC may use them.
exit 0
