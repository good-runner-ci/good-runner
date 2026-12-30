# Hosted Windows runner only: builds the setup program, installs it silently,
# checks the agent is running, then uninstalls it. A loopback state file keeps CI
# from asking the live site for a code.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $env:RUNNER_TEMP ('good-runner-setup-' + [guid]::NewGuid())
$release = Join-Path $work 'release'
New-Item -ItemType Directory -Force -Path $release, (Join-Path $env:LOCALAPPDATA 'good-runner') | Out-Null
Push-Location $root
try {
    & iyi build cmd/good_runner/main.iyi -o (Join-Path $release 'good-runner.exe') --no-color
    if ($LASTEXITCODE -ne 0) { throw 'Agent build failed.' }
    & iyi build cmd/gr_engine/main.iyi -o (Join-Path $release 'gr-engine.exe') --no-color
    if ($LASTEXITCODE -ne 0) { throw 'Engine build failed.' }
    & iyi build --release cmd/good_runner_app/main.iyi -o (Join-Path $release 'good-runner-app.exe') --no-color --link-flags '/SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup'
    if ($LASTEXITCODE -ne 0) { throw 'Menu app build failed.' }
    & node packaging/test-manifest.js $release windows
    if ($LASTEXITCODE -ne 0) { throw 'Failed to create signed manifest.' }
} finally { Pop-Location }
$state = @{ version=1; coordinator_url='http://127.0.0.1:1'; machine_id='test'; machine_name='test'; seed_b64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('0123456789abcdef0123456789abcdef')); seq=0; active_leases=@(); pending_reports=@() } | ConvertTo-Json -Compress
[IO.File]::WriteAllText((Join-Path $env:LOCALAPPDATA 'good-runner\state.json'), $state)
& (Join-Path $PSScriptRoot 'windows\build-setup.ps1') -Version 0.0.0 -Release $release -Output $work

# The runner ships its own Docker service; remove it so setup installs ours.
Stop-Service docker -Force
& (Get-Command dockerd).Source --unregister-service
if ($LASTEXITCODE -ne 0) { throw 'Could not remove the runner Docker service.' }
$deadline = [DateTime]::UtcNow.AddSeconds(60)
while ((Get-Service docker -ErrorAction SilentlyContinue) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Seconds 1 }
if (Get-Service docker -ErrorAction SilentlyContinue) { throw 'The runner Docker service did not go away.' }

$log = Join-Path $work 'setup.log'
$setup = Start-Process -FilePath (Join-Path $work 'good-runner-setup.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$log" -PassThru
# Not -Wait: that also waits for the menu app setup leaves running.
$null = $setup.Handle
$setup.WaitForExit()
if ($setup.ExitCode -ne 0) { Get-Content $log -Tail 60; throw "Setup exited $($setup.ExitCode)." }
# Again, over the running agent: an upgrade is how most people will meet it.
$setup = Start-Process -FilePath (Join-Path $work 'good-runner-setup.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$log" -PassThru
$null = $setup.Handle
$setup.WaitForExit()
if ($setup.ExitCode -ne 0) { Get-Content $log -Tail 60; throw "Upgrade exited $($setup.ExitCode)." }
$bin = Join-Path $env:LOCALAPPDATA 'good-runner\bin'
$app = Join-Path $env:ProgramFiles 'Good Runner'
foreach ($path in @("$bin\good-runner.exe", "$bin\node\node.exe", "$app\git\cmd\git.exe", "$app\unins000.exe")) {
    if (-not (Test-Path -LiteralPath $path)) { Get-Content $log -Tail 60; throw "Missing after setup: $path" }
}
& "$bin\node\node.exe" --version
Start-Sleep -Seconds 3
if (-not (Get-Process good-runner-app -ErrorAction SilentlyContinue)) { throw 'The notification area app is not running.' }
if (-not (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run').GoodRunnerApp) { throw 'The app will not start at sign-in.' }
& "$app\git\cmd\git.exe" --version
$docker = Join-Path $env:ProgramFiles 'docker\docker.exe'
$service = Get-Service docker -ErrorAction SilentlyContinue
if (-not $service -or $service.Status -ne 'Running') {
    Get-Content (Join-Path $env:LOCALAPPDATA 'good-runner\install.log')
    throw 'Docker Engine is not running.'
}
Get-Content (Join-Path $env:LOCALAPPDATA 'good-runner\install.log')
$said = & $docker run --rm --isolation=hyperv mcr.microsoft.com/windows/nanoserver:ltsc2022 cmd /c echo from-hyperv
if ($LASTEXITCODE -ne 0 -or $said -notmatch 'from-hyperv') { throw 'A Hyper-V container did not run on the installed Docker Engine.' }
$deadline = [DateTime]::UtcNow.AddSeconds(30)
do {
    $task = Get-ScheduledTask -TaskName 'good-runner'
    if ($task.State -eq 'Running') { break }
    Start-Sleep -Seconds 1
} while ([DateTime]::UtcNow -lt $deadline)
if ($task.State -ne 'Running') { Get-Content $log -Tail 60; throw 'The agent is not running.' }

# Job data on another drive (the runner's D:), as the agent leaves it once moved
# there: the folder is the donor's alone, by its permissions. A second folder, on
# a drive that is now away, is what a move from it would leave behind.
$drive = Join-Path $env:RUNNER_TEMP 'Job drive'
$kept = Join-Path $drive 'good-runner'
if ((Split-Path -Qualifier $kept) -eq (Split-Path -Qualifier $env:LOCALAPPDATA)) { throw "$kept is not on another drive." }
$id = '0123456789abcdef0123456789abcdef'
New-Item -ItemType Directory -Force -Path "$kept\hyperv\vms\gr-1", "$kept\host\work" | Out-Null
[IO.File]::WriteAllText("$kept\hyperv\vms\gr-1\disk.vhdx", 'a job disk')
[IO.File]::WriteAllText("$kept\storage-id.json", (@{ id = $id } | ConvertTo-Json -Compress))
[IO.File]::WriteAllText("$drive\neighbour.txt", 'the donor keeps this')
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
& icacls $kept /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*$($identity.User.Value):(OI)(CI)F" /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not restrict the job data folder.' }
$away = 'Q:\gone\good-runner'
$config = @{ version = 1; path = $kept; id = $id; previous = @{ path = $away; id = $id }; rebuild_macos = $false; macos_base = $false }
[IO.File]::WriteAllText((Join-Path $env:LOCALAPPDATA 'good-runner\storage.json'), ($config | ConvertTo-Json -Compress))

$removal = Join-Path $work 'uninstall.log'
$uninstall = Start-Process -FilePath "$app\unins000.exe" -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$removal" -Wait -PassThru
if ($uninstall.ExitCode -ne 0) { throw "Uninstall exited $($uninstall.ExitCode)." }
# The uninstaller re-launches itself from a copy, so give it a moment to finish.
$deadline = [DateTime]::UtcNow.AddSeconds(60)
while ((Test-Path -LiteralPath $app) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Seconds 1 }
if (Get-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue) { throw 'The startup task is still registered.' }
if (Get-Service docker -ErrorAction SilentlyContinue) { throw 'The Docker service setup installed is still registered.' }
if (Get-Process good-runner-app -ErrorAction SilentlyContinue) { throw 'The notification area app is still running.' }
foreach ($path in @($app, (Join-Path $env:LOCALAPPDATA 'good-runner'), $kept)) {
    if (Test-Path -LiteralPath $path) { Get-Content $removal -Tail 60; throw "Still present after uninstall: $path" }
}
if ([IO.File]::ReadAllText("$drive\neighbour.txt") -ne 'the donor keeps this') { throw "The donor's file on the drive was touched." }
# The folder left on the drive that is away is named, and nothing else went wrong.
$told = Get-Content -LiteralPath $removal -Raw
if (-not $told.Contains("job data is left in $away") -or $told -match 'was not removed') { Get-Content $removal -Tail 60; throw 'The folder left behind was not named.' }
Write-Host 'Windows setup installs, runs and uninstalls cleanly.'
