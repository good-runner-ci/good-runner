# Run by the uninstaller, elevated, for the donating user.
$ErrorActionPreference = 'Continue'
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
# Includes the self-updated app in app\ .
$data = Join-Path $env:LOCALAPPDATA 'good-runner'
Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue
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
