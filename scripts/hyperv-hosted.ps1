# Runs one real GitHub job in the Hyper-V Linux guest on this hosted runner,
# after dispatching path.yml with the one-time label GR_HV_JIT was made for.
$ErrorActionPreference = 'Stop'
foreach ($name in @('GR_HV_JIT', 'GR_HV_LABEL', 'GR_HV_STATE', 'GITHUB_HEAD_REF', 'GITHUB_REPOSITORY', 'GH_TOKEN')) {
    if (-not [Environment]::GetEnvironmentVariable($name)) { throw "missing $name" }
}
$route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -AddressFamily IPv4 | Sort-Object RouteMetric | Select-Object -First 1
$env:GR_HV_TEST_LAN = $route.NextHop
$env:GR_HV_TEST_HOST = (Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 | Select-Object -First 1).IPAddress
$env:GR_HV_OBSERVED_IP = '93.184.216.34'
$env:GR_HV_REPO = $env:GITHUB_REPOSITORY

$url = gh workflow run path.yml --repo $env:GITHUB_REPOSITORY --ref $env:GITHUB_HEAD_REF `
    -f "label=$env:GR_HV_LABEL" -f "nonce=$env:GR_HV_LABEL" -f sandbox_checks=true `
    -f "test_host=$env:GR_HV_TEST_HOST" -f "test_lan=$env:GR_HV_TEST_LAN"
if ($LASTEXITCODE -ne 0) { throw 'workflow dispatch failed' }
$run = ($url -split '/')[-1].Trim()
if ($run -notmatch '^\d+$') { throw "workflow dispatch did not return a run URL: $url" }
"$url"

try {
    $log = Join-Path $env:RUNNER_TEMP 'hv-engine.log'
    # Stream the log as it happens, so a hung session shows where it stopped.
    & "$env:RUNNER_TEMP\gr-hyperv-canary.exe" 2>&1 | ForEach-Object { "$_"; Add-Content -LiteralPath $log -Value "$_" }
    $code = $LASTEXITCODE
    if ($code -ne 0) { throw "the canary exited $code" }
    foreach ($denial in @('host', 'lan', 'metadata', 'port25')) {
        if (-not (Select-String -LiteralPath $log -SimpleMatch "egress denied ${denial}: " -Quiet)) { throw "the relay did not record the $denial denial" }
    }
    gh run watch $run --repo $env:GITHUB_REPOSITORY --exit-status | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'the dispatched job failed' }
    $jobLog = (gh run view $run --repo $env:GITHUB_REPOSITORY --log) -join "`n"
    if (-not $jobLog.Contains("good-runner-canary nonce=$env:GR_HV_LABEL")) { throw 'the job did not print the nonce' }
    if (-not $jobLog.Contains('sandbox network checks passed')) { throw 'the sandbox network checks did not pass' }
    "Canary passed: https://github.com/$env:GITHUB_REPOSITORY/actions/runs/$run"
    $run = ''
} finally {
    if ($run) { gh run cancel $run --repo $env:GITHUB_REPOSITORY 2>$null | Out-Null }
    $global:LASTEXITCODE = 0
}
