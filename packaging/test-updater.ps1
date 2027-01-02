# Hosted Windows runner only: builds a test setup program, installs it, then
# lets the SYSTEM task it registers update the updater and Docker Engine. Every
# difference from a release is a build-time rewrite of the source (see
# update-feed.js): the test key, a loopback feed, a one minute task interval and
# an older Docker pin in the first build.
#
# -Release rewrites nothing: the public release before -Tag, as published and
# signed, is installed with its setup program, and its updater is told to move
# to -Tag. Without a tag the newest public release is the candidate. A signed
# build's pins cannot be broken, so only the test builds prove a rollback.
#   test-updater.ps1                    the test builds
#   test-updater.ps1 -Release [-Tag v1.2.3]
param([switch]$Release, [string]$Tag)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This replaces Docker on the computer; it runs only on a hosted runner.' }
$root = Split-Path -Parent $PSScriptRoot
$pins = @{}
Get-Content (Join-Path $PSScriptRoot 'pins.env') | Where-Object { $_ -match '^([A-Za-z0-9_]+)=(.*)$' } | ForEach-Object { $pins[$Matches[1]] = $Matches[2] }
$pinned = $pins.DOCKER_VERSION
$older = '29.10.1'
$olderSha = 'cda7ca0c5d7f7373ffbeec50d811de64c22efc43d2cbd10a2e4c95fdea3f4a09'
$parts = [version]$pinned
$broken = "$($parts.Major).$($parts.Minor).$($parts.Build + 1)"
$feed = 'http://127.0.0.1:47831'
$downloads = "$feed/releases/download"
$work = Join-Path $env:RUNNER_TEMP ('good-runner-updater-' + [guid]::NewGuid())
$releases = Join-Path $work 'releases'
$package = Join-Path $work 'package'
$log = Join-Path $work 'syncs.log'
$data = Join-Path $env:LOCALAPPDATA 'good-runner'
$bin = Join-Path $data 'bin'
$app = Join-Path $env:ProgramFiles 'Good Runner'
$folder = Join-Path $app 'updater'
$status = Join-Path $folder 'status.json'
$dockerDir = Join-Path $env:ProgramFiles 'docker'
$docker = Join-Path $dockerDir 'docker.exe'
$marker = Join-Path $env:ProgramData 'gr-broken-dockerd.log'
New-Item -ItemType Directory -Force -Path (Join-Path $releases 'latest'), (Join-Path $releases 'broken'), $package, $data | Out-Null

function Update-Feed {
    & node (Join-Path $PSScriptRoot 'update-feed.js') @args
    if ($LASTEXITCODE -ne 0) { throw "update-feed.js $($args[0]) failed." }
}
function Wait-Until([int]$seconds, [string]$what, [scriptblock]$ready) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while (-not (& $ready)) {
        if ([DateTime]::UtcNow -ge $deadline) { throw "Timed out: $what." }
        Start-Sleep -Seconds 2
    }
}
function Assert-Same([string]$what, $expected, $actual) {
    if ($expected -ne $actual) { throw "${what}: expected $expected, got $actual." }
}
# A copy of this tree stamped with a version.
function New-Tree([string]$version) {
    $source = Join-Path $work "src-$version"
    New-Item -ItemType Directory -Force -Path $source | Out-Null
    Get-ChildItem -LiteralPath $root -Force | Where-Object Name -ne '.git' | Copy-Item -Destination $source -Recurse -Force
    Update-Feed stamp $source $version $downloads
    $source
}
# Both places a release records Docker's pin.
function Set-Pin([string]$source, [string]$name, [string]$value) {
    Update-Feed line (Join-Path $source 'packaging\pins.env') "$name=" "$name=$value"
    Update-Feed line (Join-Path $source 'agent\pins.iyi') "pub $name " "pub $name = `"$value`""
}
function Build([string]$source, [string]$program, [string]$out, [string[]]$flags = @()) {
    Push-Location $source
    try {
        & iyi build @flags $program -o $out --no-color
        if ($LASTEXITCODE -ne 0) { throw "Building $program failed." }
    } finally { Pop-Location }
}
function New-Release([string]$version, [string]$source) {
    $out = Join-Path $releases "v$version"
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    Build $source cmd/good_runner/main.iyi (Join-Path $out 'good-runner-windows-x64.exe')
    Update-Feed sign $out $version $downloads
}
function Set-Offer([string]$version) {
    $latest = Join-Path $releases 'latest\releases.json'
    Copy-Item -LiteralPath (Join-Path $releases "v$version\releases.json") -Destination "$latest.tmp" -Force
    Move-Item -LiteralPath "$latest.tmp" -Destination $latest -Force
}
# The next run rewrites status.json, so every check of one state reads one copy.
function Read-Status {
    try { Get-Content -LiteralPath $status -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null }
}
# True once the updater says <state> for Docker moving from <from> to <to>.
function Test-Docker([string]$state, [string]$from, [string]$to) {
    $script:seen = Read-Status
    if ($state -ne 'failed' -and $script:seen.state -eq 'failed') { throw "The updater reported: $($script:seen.error)" }
    $script:seen.state -eq $state -and $script:seen.component -eq 'docker' -and $script:seen.from -eq $from -and $script:seen.to -eq $to
}
function Get-DockerVersion {
    "$(& $docker -H npipe:////./pipe/docker_engine version --format '{{.Server.Version}}' 2>$null)".Trim()
}
# A PC without Docker: the runner's own goes, so setup installs ours.
function Remove-RunnerDocker {
    Stop-Service docker -Force
    & (Get-Command dockerd).Source --unregister-service
    if ($LASTEXITCODE -ne 0) { throw 'Could not remove the runner Docker service.' }
    Wait-Until 60 'the runner Docker service to go' { -not (Get-Service docker -ErrorAction SilentlyContinue) }
    if (Test-Path -LiteralPath $dockerDir) { Remove-Item -LiteralPath $dockerDir -Recurse -Force }
}
function Start-Feed([string[]]$extra = @()) {
    $serve = @("`"$(Join-Path $PSScriptRoot 'update-feed.js')`"", 'serve', '47831', "`"$log`"", "`"$(Join-Path $work 'offer.json')`"") + $extra
    $script:node = Start-Process node -ArgumentList $serve -PassThru -NoNewWindow
    & node (Join-Path $PSScriptRoot 'loopback-state.js') (Join-Path $data 'state.json') $feed
    if ($LASTEXITCODE -ne 0) { throw 'Could not write the loopback state.' }
}
function Stop-Agent {
    Stop-ScheduledTask -TaskName 'good-runner'
    $agents = @(Get-Process good-runner, gr-engine -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$bin\*" })
    $agents | Stop-Process -Force -ErrorAction SilentlyContinue
    $agents | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
}
function Assert-Installed([string]$dockerVersion) {
    Assert-Same 'Docker installed by setup' $dockerVersion (Get-DockerVersion)
    Assert-Same 'account of the updater task' 'SYSTEM' (Get-ScheduledTask -TaskName 'good-runner-updater').Principal.UserId
    $config = Get-Content -LiteralPath (Join-Path $folder 'config.json') -Raw | ConvertFrom-Json
    Assert-Same 'recorded donor' "*$([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)" $config.donor
}
# The updater has replaced itself with $version, which holds Docker's update
# until the agent, stopped by the caller, is back and answers.
function Assert-HeldThenUpdated([string]$version, [string]$from, [string]$to, [int]$hold) {
    Wait-Until 900 "Docker $from to $to to wait" { Test-Docker waiting $from $to }
    Assert-Same 'selected updater' $version (Get-Content -LiteralPath (Join-Path $folder 'selected') -TotalCount 1)
    Set-Content -LiteralPath (Join-Path $folder 'ready') -Value 'ready 00000000'
    Start-Sleep -Seconds $hold
    if (-not (Test-Docker waiting $from $to)) { throw "The update did not wait: $($script:seen | ConvertTo-Json -Compress)" }
    Assert-Same 'Docker while held' $from (Get-DockerVersion)
    Write-Host "Held: $from stayed while nobody answered."

    Start-ScheduledTask -TaskName 'good-runner'
    Wait-Until 1800 "the update to $to" { Test-Docker done $from $to }
    Assert-Same 'problem after the update' '' $script:seen.error
    Assert-Same 'agent answer' "ok $($script:seen.id)" "$(Get-Content -LiteralPath (Join-Path $folder 'ready') -Raw)".Trim()
    Assert-Same 'server version' $to (Get-DockerVersion)
}
# Uninstalls, and no task, service, process or file of ours is left.
function Assert-Uninstalls {
    $uninstall = Start-Process -FilePath "$app\unins000.exe" -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
    if ($uninstall.ExitCode -ne 0) { throw "Uninstall exited $($uninstall.ExitCode)." }
    # The uninstaller re-launches itself from a copy, so give it a moment to finish.
    Wait-Until 120 'the program folder to go' { -not (Test-Path -LiteralPath $app) }
    foreach ($task in @('good-runner', 'good-runner-updater')) {
        if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) { throw "The task $task is still registered." }
    }
    if (Get-Service docker -ErrorAction SilentlyContinue) { throw 'The Docker service setup installed is still registered.' }
    $left = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'good-runner*' -or $_.Name -eq 'gr-engine' -or $_.Path -like "$folder\*" })
    if ($left) { throw "Still running: $($left.Name -join ', ')" }
    foreach ($path in @($data, $dockerDir)) {
        if (Test-Path -LiteralPath $path) { throw "Still present after uninstall: $path" }
    }
}
# A base release left to itself would take the newest release on its first run,
# so GitHub is out of its reach until it is told which one to take. Setup itself
# downloads Git from there, so this starts once setup is done; the task's first
# run is the one started here, and one that came earlier fails the check for it.
$hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$hostsBefore = $null
function Block-Releases {
    $script:hostsBefore = [IO.File]::ReadAllText($hosts)
    [IO.File]::AppendAllText($hosts, "`r`n127.0.0.1 github.com`r`n")
    & ipconfig /flushdns | Out-Null
    & curl.exe -sS --max-time 10 -o NUL https://github.com 2>$null
    if ($LASTEXITCODE -eq 0) { throw 'GitHub is still reachable.' }
}
function Unblock-Releases {
    if ($null -eq $script:hostsBefore) { return }
    [IO.File]::WriteAllText($hosts, $script:hostsBefore)
    $script:hostsBefore = $null
    & ipconfig /flushdns | Out-Null
}
function Wait-UpdaterIdle {
    Wait-Until 60 'the updater run to end' { (Get-ScheduledTask -TaskName 'good-runner-updater').State -eq 'Ready' }
}

function Test-Release {
    $repo = if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY } else { 'good-runner-ci/good-runner' }
    $public = @(& gh release list --repo $repo --exclude-drafts --exclude-pre-releases --json tagName,isLatest | ConvertFrom-Json)
    if ($LASTEXITCODE -ne 0) { throw 'Cannot list the releases.' }
    $candidate = if ($Tag) { $Tag } else { ($public | Where-Object isLatest).tagName }
    $base = ($public | Where-Object tagName -ne $candidate | Select-Object -First 1).tagName
    if (-not $candidate -or -not $base) { throw "No public releases to move between: '$base' to '$candidate'." }
    $from = $base.Substring(1)
    $to = $candidate.Substring(1)
    Write-Host "Moving the admin updater of $base to $candidate."
    $dockerPins = foreach ($ref in @($base, $candidate)) {
        $text = & gh api -H 'Accept: application/vnd.github.raw' "repos/$repo/contents/packaging/pins.env?ref=$ref"
        if ($LASTEXITCODE -ne 0) { throw "Cannot read the pins of $ref." }
        ($text | Select-String '^DOCKER_VERSION=(.+)$').Matches.Groups[1].Value
    }
    $basePin, $pin = $dockerPins
    if ([version]$older -ge [version]$pin) { throw "Docker $older is not older than the $pin $candidate pins." }
    & gh release download $base --repo $repo -p good-runner-setup.exe -D $work
    if ($LASTEXITCODE -ne 0) { throw "Could not download the $base setup program." }
    $zip = Join-Path $work "docker-$older.zip"
    Invoke-WebRequest "https://download.docker.com/win/static/stable/x86_64/docker-$older.zip" -OutFile $zip -UseBasicParsing
    Assert-Same 'older Docker download' $olderSha (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant()

    Remove-RunnerDocker
    Start-Feed
    Invoke-Setup
    Block-Releases
    Update-Feed wait $log $from 600
    Assert-Installed $basePin
    $installed = Join-Path $folder 'good-runner.exe'
    Start-ScheduledTask -TaskName 'good-runner-updater'
    Wait-Until 600 'the first run' { (Read-Status).state -eq 'current' }
    Wait-UpdaterIdle
    if ("$(& $installed version)" -notmatch "^good-runner $([regex]::Escape($from)) ") { throw "The installed updater is not $from." }
    if (Test-Path -LiteralPath (Join-Path $folder 'selected')) { throw 'The updater moved before it was told to.' }

    # Nobody answers the updater, and the Docker it manages is put back to a
    # version before the candidate's pin.
    Stop-Agent
    Stop-Service docker -Force
    Wait-Until 60 'dockerd to exit' { -not (Get-Process dockerd -ErrorAction SilentlyContinue) }
    Expand-Archive -LiteralPath $zip -DestinationPath $env:ProgramFiles -Force
    Start-Service docker
    Wait-Until 120 "Docker $older" { (Get-DockerVersion) -eq $older }

    Unblock-Releases
    & $installed updater run --release $candidate
    if ($LASTEXITCODE -ne 0) { throw "updater run --release $candidate exited $LASTEXITCODE." }
    Assert-Same 'selected updater' $to (Get-Content -LiteralPath (Join-Path $folder 'selected') -TotalCount 1)
    # The next hourly run, now.
    Start-ScheduledTask -TaskName 'good-runner-updater'
    Assert-HeldThenUpdated $to $older $pin 90
    Wait-UpdaterIdle
    # The base's setup may have made no such grant; the candidate's updater has.
    if ([version]$to -gt [version]'0.0.38') { & (Join-Path $PSScriptRoot 'test-docker-start.ps1') }

    Assert-Uninstalls
    Write-Host "The SYSTEM updater of $base moved to $candidate, waited for the agent, updated and uninstalled on this PC."
}
function Invoke-Setup {
    $setupLog = Join-Path $work 'setup.log'
    $setup = Start-Process -FilePath (Join-Path $work 'good-runner-setup.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$setupLog" -PassThru
    # Not -Wait: that also waits for the menu app setup leaves running.
    $null = $setup.Handle
    $setup.WaitForExit()
    if ($setup.ExitCode -ne 0) { Get-Content $setupLog -Tail 60; throw "Setup exited $($setup.ExitCode)." }
}

$node = $null
try {
    if ($Release) {
        Test-Release
        return
    }
    # 0.0.101 pins the older Docker, which its setup program installs, and runs
    # the task every minute.
    $source = New-Tree '0.0.101'
    Set-Pin $source DOCKER_VERSION $older
    Set-Pin $source DOCKER_SHA256 $olderSha
    Update-Feed line (Join-Path $source 'packaging\install.ps1') '$triggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once' '$triggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)))'
    New-Release '0.0.101' $source
    Copy-Item -LiteralPath (Join-Path $releases 'v0.0.101\good-runner-windows-x64.exe') -Destination (Join-Path $package 'good-runner.exe')
    Build $source cmd/gr_engine/main.iyi (Join-Path $package 'gr-engine.exe')
    Build $source cmd/good_runner_app/main.iyi (Join-Path $package 'good-runner-app.exe') @('--release', '--link-flags', '/SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup')
    & node (Join-Path $PSScriptRoot 'test-manifest.js') $package windows
    if ($LASTEXITCODE -ne 0) { throw 'Failed to create the signed manifest.' }
    & (Join-Path $source 'packaging\windows\build-setup.ps1') -Version 0.0.101 -Release $package -Output $work

    # 0.0.102 is this tree as it is: the current pin.
    New-Release '0.0.102' (New-Tree '0.0.102')

    # 0.0.103 pins a Docker whose daemon says its version and then never starts.
    $source = New-Tree '0.0.103'
    $fake = Join-Path $source 'cmd\broken_dockerd'
    New-Item -ItemType Directory -Force -Path $fake | Out-Null
    $program = @'
module cmd/broken_dockerd/main

import std/env::{ENV}
import std/file::{File}

def main : Int32
  if Program.args == ["--version"]
    puts "Docker version @VERSION@, build broken"
    return 0
  end
  log = "#{ENV["ProgramData"]? || "C:\\ProgramData"}\\gr-broken-dockerd.log"
  earlier = File.read?(log)
  _ = File.write?(log, "#{earlier.is_a?(String) ? earlier : ""}started\n")
  1
end

exit main
'@
    [IO.File]::WriteAllText((Join-Path $fake 'main.iyi'), $program.Replace('@VERSION@', $broken))
    $zipRoot = Join-Path $work 'broken-zip'
    New-Item -ItemType Directory -Force -Path (Join-Path $zipRoot 'docker') | Out-Null
    # Built aside: the linker leaves a .pdb beside it, and the updater refuses an
    # archive with any file it does not expect.
    $built = Join-Path $fake 'dockerd.exe'
    Build $source cmd/broken_dockerd/main.iyi $built
    foreach ($name in @('dockerd.exe', 'docker.exe', 'containerd-shim-runhcs-v1.exe')) {
        Copy-Item -LiteralPath $built -Destination (Join-Path $zipRoot "docker\$name")
    }
    $zip = Join-Path $releases "broken\docker-$broken.zip"
    & "$env:SystemRoot\System32\tar.exe" -a -cf $zip -C $zipRoot docker
    if ($LASTEXITCODE -ne 0) { throw 'Could not archive the broken Docker.' }
    Set-Pin $source DOCKER_VERSION $broken
    Set-Pin $source DOCKER_SHA256 ((Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant())
    Update-Feed line (Join-Path $source 'agent\updater.iyi') 'Pin.new("https://download.docker.com/' ('Pin.new("' + $downloads + '/broken/docker-#{DOCKER_VERSION}.zip", DOCKER_SHA256)')
    New-Release '0.0.103' $source

    Remove-RunnerDocker
    Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue

    Set-Offer '0.0.101'
    Start-Feed "`"$releases`""
    Invoke-Setup
    Update-Feed wait $log 0.0.101 600
    Assert-Installed $older
    Wait-Until 600 'the first run' { (Read-Status).state -eq 'current' }
    Assert-Same 'Docker after the first run' $older (Get-DockerVersion)

    # Setup's grant, then a computer set up before there was one, with Docker
    # Desktop's service too and no docker-users group: the SYSTEM task alone
    # makes the group, puts the donor in it and grants both.
    & (Join-Path $PSScriptRoot 'test-docker-start.ps1')
    $sc = "$env:SystemRoot\System32\sc.exe"
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $old = "(A;;LCRP;;;$((Get-LocalGroup -Name docker-users).SID.Value))"
    & $sc sdset docker "$(& $sc sdshow docker)".Trim().Replace($old, '') | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not take the grant away.' }
    & $sc create com.docker.service binPath= "$env:SystemRoot\System32\cmd.exe" start= demand | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not register a stand-in for Docker Desktop.' }
    Remove-LocalGroup -Name docker-users
    Wait-Until 300 'the updater to grant the start and let the donor in' {
        $group = (Get-LocalGroup -Name docker-users -ErrorAction SilentlyContinue).SID.Value
        $group -and "$(& $sc sdshow docker)".Contains("(A;;LCRP;;;$group)") -and "$(& $sc sdshow com.docker.service)".Contains("(A;;LCRP;;;$group)") -and
        (Get-LocalGroupMember -Group docker-users | Where-Object { $_.SID.Value -eq $me })
    }
    Wait-UpdaterIdle
    & (Join-Path $PSScriptRoot 'test-docker-start.ps1')
    & (Join-Path $PSScriptRoot 'test-docker-start.ps1') -Service com.docker.service -Unstartable
    & $sc delete com.docker.service | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not remove the stand-in.' }

    # The agent is stopped, so the update that comes has nobody to answer it.
    Stop-Agent

    # A newer release: the task replaces the updater, which holds Docker's update
    # until the agent answers.
    Set-Offer '0.0.102'
    Assert-HeldThenUpdated '0.0.102' $older $pinned 150
    $said = & $docker run --rm --isolation=hyperv mcr.microsoft.com/windows/nanoserver:ltsc2022 cmd /c echo from-hyperv
    if ($LASTEXITCODE -ne 0 -or $said -notmatch 'from-hyperv') { throw 'A Hyper-V container did not run on the updated Docker Engine.' }
    Write-Host "Updated Docker from $older to $pinned."

    # A release whose daemon cannot start: the previous one comes back, and the
    # broken one is not tried again.
    Set-Offer '0.0.103'
    Wait-Until 900 "the broken $broken to fail" { Test-Docker failed $pinned $broken }
    # Refused at the start of the new daemon, so the files were swapped and put back.
    if ($script:seen.error -notlike '*the Docker service did not start; the previous version was restored*') { throw "Not rolled back from a failed start: $($script:seen.error)" }
    Assert-Same 'server version after a rollback' $pinned (Get-DockerVersion)
    $starts = @(Get-Content -LiteralPath $marker -ErrorAction SilentlyContinue).Count
    if ($starts -lt 1) { throw 'The broken daemon was never started, so nothing was rolled back from it.' }
    $first = $script:seen.at
    Start-Sleep -Seconds 150
    if (-not (Test-Docker failed $pinned $broken)) { throw "Unexpected status: $($script:seen | ConvertTo-Json -Compress)" }
    if ($script:seen.at -le $first) { throw 'The task did not run again, so nothing proves the broken version is left alone.' }
    Assert-Same 'broken starts after more runs' $starts @(Get-Content -LiteralPath $marker).Count
    Assert-Same 'server version after more runs' $pinned (Get-DockerVersion)
    Write-Host "A broken $broken rolled back to $pinned and was not retried."

    Assert-Uninstalls
    Write-Host 'The SYSTEM updater installs, updates, rolls back and uninstalls on this PC.'
} catch {
    foreach ($name in @('status.json', 'selected', 'config.json')) {
        Write-Host "--- $name"
        Get-Content -LiteralPath (Join-Path $folder $name) -ErrorAction SilentlyContinue
    }
    Write-Host '--- tasks'
    foreach ($task in @('good-runner', 'good-runner-updater')) {
        Get-ScheduledTaskInfo -TaskName $task -ErrorAction SilentlyContinue | Format-List
    }
    Write-Host '--- docker service'
    & "$env:SystemRoot\System32\sc.exe" qc docker
    & "$env:SystemRoot\System32\sc.exe" query docker
    Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Service Control Manager' } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-List TimeCreated, Message
    Write-Host '--- install.log'
    Get-Content -LiteralPath (Join-Path $app 'install.log') -Tail 60 -ErrorAction SilentlyContinue
    Write-Host '--- last syncs'
    Get-Content -LiteralPath $log -Tail 5 -ErrorAction SilentlyContinue
    throw
} finally {
    Unblock-Releases
    if ($node) { Stop-Process -InputObject $node -Force -ErrorAction SilentlyContinue }
}
