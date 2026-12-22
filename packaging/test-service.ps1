# Hosted Windows runner only, with a loopback-only coordinator.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $env:RUNNER_TEMP ('good-runner-install-' + [guid]::NewGuid())
$oldLocalAppData = $env:LOCALAPPDATA
try {
    $env:LOCALAPPDATA = Join-Path $work 'local'
    $package = Join-Path $work 'package'
    New-Item -ItemType Directory -Force -Path $package, (Join-Path $env:LOCALAPPDATA 'good-runner') | Out-Null
    Push-Location $root
    try {
        & iyi build cmd/good_runner/main.iyi -o (Join-Path $package 'good-runner.exe') --no-color
        if ($LASTEXITCODE -ne 0) { throw 'Agent build failed.' }
        & iyi build cmd/gr_engine/main.iyi -o (Join-Path $package 'gr-engine.exe') --no-color
        if ($LASTEXITCODE -ne 0) { throw 'Engine build failed.' }
    } finally { Pop-Location }
    Copy-Item (Join-Path $PSScriptRoot 'install.ps1') $package
    Set-Content -NoNewline (Join-Path $package 'images.manifest') 'unused'
    Set-Content -NoNewline (Join-Path $package 'images.manifest.sig') 'unused'
    $state = @{ version=1; coordinator_url='http://127.0.0.1:1'; machine_id='test'; machine_name='test'; seed_b64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('0123456789abcdef0123456789abcdef')); seq=0; active_leases=@(); pending_reports=@() } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText((Join-Path $env:LOCALAPPDATA 'good-runner\state.json'), $state)
    & (Join-Path $package 'install.ps1')
    $task = Get-ScheduledTask -TaskName 'good-runner'
    if (-not $task.Triggers.Enabled -or $task.Triggers.CimClass.CimClassName -ne 'MSFT_TaskBootTrigger') { throw 'Startup trigger was not registered.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    do {
        $task = Get-ScheduledTask -TaskName 'good-runner'
        if ($task.State -eq 'Running') { break }
        Start-Sleep -Seconds 1
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($task.State -ne 'Running') { throw 'Scheduled agent did not start.' }
} finally {
    Stop-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName 'good-runner' -Confirm:$false -ErrorAction SilentlyContinue
    $env:LOCALAPPDATA = $oldLocalAppData
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
