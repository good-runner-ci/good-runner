# Run by the uninstaller, elevated, for the donating user.
$ErrorActionPreference = 'Continue'
Stop-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'good-runner' -Confirm:$false -ErrorAction SilentlyContinue
# All at once, so a supervising process cannot start its child again in between.
$running = @(Get-Process good-runner, good-runner-app, gr-engine -ErrorAction SilentlyContinue)
$running | Stop-Process -Force -ErrorAction SilentlyContinue
$running | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
# Includes the self-updated app in app\ .
$data = Join-Path $env:LOCALAPPDATA 'good-runner'
Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue
# Docker goes only if Good Runner put it there.
$dockerd = Join-Path $env:ProgramFiles 'docker\dockerd.exe'
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'docker-installed')) {
    Stop-Service docker -Force -ErrorAction SilentlyContinue
    & $dockerd --unregister-service
    Remove-Item -LiteralPath (Join-Path $env:ProgramFiles 'docker') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $PSScriptRoot 'docker-installed') -Force
}
# Hyper-V stays on: other things on this PC may use it.
exit 0
