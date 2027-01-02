# Hosted Windows runner only: installs one release with its setup program, offers
# the next one over a loopback coordinator, touches nothing, and checks the
# machine moved to it.
#   test-update.ps1               two builds of this tree with the test key
#   test-update.ps1 -Tag v1.2.3   the latest public release, then this one
param([string]$Tag)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
$repo = if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY } else { 'good-runner-ci/good-runner' }
$platform = 'windows-x64'
$feed = 'http://127.0.0.1:47831'
$downloads = "$feed/releases/download"
$work = Join-Path $env:RUNNER_TEMP ('good-runner-update-' + [guid]::NewGuid())
$releases = Join-Path $work 'releases'
$offer = Join-Path $work 'offer.json'
$log = Join-Path $work 'syncs.log'
$data = Join-Path $env:LOCALAPPDATA 'good-runner'
$bin = Join-Path $data 'bin'
$status = Join-Path $data 'status.json'
New-Item -ItemType Directory -Force -Path $releases, $data | Out-Null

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
function Get-Sha([string]$path) {
    if (Test-Path -LiteralPath $path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash }
}
function Get-AgentVersion {
    if ("$(& (Join-Path $bin 'good-runner.exe') version)" -match '^good-runner (\S+)') { $Matches[1] }
}
function Test-Status([string]$text) {
    (Test-Path -LiteralPath $status) -and "$(Get-Content -LiteralPath $status -Raw -ErrorAction SilentlyContinue)".Contains($text)
}
function Set-Offer([string]$release) {
    $json = Update-Feed offer (Join-Path $release 'releases.json') $platform
    [IO.File]::WriteAllText("$offer.tmp", $json)
    Move-Item -LiteralPath "$offer.tmp" -Destination $offer -Force
}
function Get-SupervisedCount {
    @(Get-CimInstance Win32_Process -Filter "Name='good-runner.exe'" | Where-Object { $_.CommandLine -like '*--supervised*' }).Count
}
# Windows 11 may sleep the moment nothing holds it, so the system's list is
# read all through an update: something is on it every time, and the bridge is
# on it while no agent runs.
function Watch-Hold([string]$version) {
    $deadline = [DateTime]::UtcNow.AddSeconds(1800)
    $samples = 0; $alone = 0; $bridge = 0
    do {
        if ([DateTime]::UtcNow -ge $deadline) { throw "Timed out: the update to $version." }
        $before = Get-SupervisedCount
        $requests = & powercfg.exe /requests | Out-String
        $after = Get-SupervisedCount
        $samples++
        if ($requests -notmatch 'Good Runner is (ready for GitHub Actions jobs|restarting)') {
            Write-Host $requests
            throw "Nothing held the computer awake during the update (sample $samples)."
        }
        if ($before -eq 0 -and $after -eq 0) {
            $alone++
            if ($requests.Contains('Good Runner is restarting')) {
                if (-not $bridge) { Write-Host $requests }
                $bridge++
            }
        }
        $last = "$(Get-Content -LiteralPath $log -Tail 1 -ErrorAction SilentlyContinue)"
    } until ($last.Contains("`"version`":`"$version`""))
    Write-Host "$samples samples of the update: $alone with no agent running, $bridge of those with the bridge listed."
    if (-not $bridge) { throw 'The bridge was never listed while no agent ran.' }
}

# One release as published: a build of this tree stamped with a version.
function New-Release([string]$version, [switch]$Crash) {
    $out = Join-Path $releases "v$version"
    $source = Join-Path $work "src-$version"
    New-Item -ItemType Directory -Force -Path $out, $source | Out-Null
    Get-ChildItem -LiteralPath $root -Force | Where-Object Name -ne '.git' | Copy-Item -Destination $source -Recurse -Force
    $option = @()
    if ($Crash) { $option = @('--crash') }
    Update-Feed stamp $source $version $downloads @option
    $appDir = Join-Path $work "app-$version"
    New-Item -ItemType Directory -Force -Path $appDir | Out-Null
    Push-Location $source
    try {
        & iyi build cmd/good_runner/main.iyi -o (Join-Path $out "good-runner-$platform.exe") --no-color
        if ($LASTEXITCODE -ne 0) { throw "Agent $version build failed." }
        if (-not $Crash) {
            & iyi build --release cmd/good_runner_app/main.iyi -o (Join-Path $appDir 'good-runner-app.exe') --no-color --link-flags '/SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup'
            if ($LASTEXITCODE -ne 0) { throw "Menu app $version build failed." }
        }
    } finally { Pop-Location }
    $engine = Join-Path $out "gr-engine-$platform.exe"
    Copy-Item -LiteralPath (Join-Path $work 'gr-engine.exe') -Destination $engine
    # Never run here; told apart by hash, so an update that skipped it shows.
    $stream = [IO.File]::Open($engine, 'Append')
    $mark = [Text.Encoding]::ASCII.GetBytes($version)
    $stream.Write($mark, 0, $mark.Length)
    $stream.Close()
    if (-not $Crash) {
        Copy-Item -LiteralPath (Join-Path $root 'brand\tray.ico') -Destination (Join-Path $appDir 'good-runner.ico')
        & "$env:SystemRoot\System32\tar.exe" -czf (Join-Path $out "gr-app-$platform.tar.gz") -C $appDir good-runner-app.exe good-runner.ico
        if ($LASTEXITCODE -ne 0) { throw 'Could not archive the menu app.' }
    }
    Update-Feed sign $out $version $downloads
}

$node = $null
try {
    # The base setup program, and the release it must move to.
    if (-not $Tag) {
        $from = '0.0.101'
        $to = '0.0.102'
        Push-Location $root
        try {
            & iyi build cmd/gr_engine/main.iyi -o (Join-Path $work 'gr-engine.exe') --no-color
            if ($LASTEXITCODE -ne 0) { throw 'Engine build failed.' }
        } finally { Pop-Location }
        New-Release $from
        New-Release $to
        $built = Join-Path $releases "v$from"
        $package = Join-Path $work 'package'
        New-Item -ItemType Directory -Force -Path $package | Out-Null
        Copy-Item (Join-Path $built "good-runner-$platform.exe") (Join-Path $package 'good-runner.exe')
        Copy-Item (Join-Path $built "gr-engine-$platform.exe") (Join-Path $package 'gr-engine.exe')
        Copy-Item (Join-Path $work "app-$from\good-runner-app.exe") $package
        Copy-Item (Join-Path $built 'images.manifest'), (Join-Path $built 'images.manifest.sig') $package
        & (Join-Path $PSScriptRoot 'windows\build-setup.ps1') -Version $from -Release $package -Output $work
    } else {
        $base = & gh release list --repo $repo --exclude-drafts --exclude-pre-releases --json tagName,isLatest --jq '.[] | select(.isLatest).tagName'
        if ($LASTEXITCODE -ne 0 -or -not $base -or $base -eq $Tag) { throw "No earlier public release to update from: '$base'." }
        $assets = & gh release view $base --repo $repo --json assets --jq '.assets[].name'
        if ($LASTEXITCODE -ne 0) { throw "Cannot list the assets of $base." }
        # A base from before the app was a release asset cannot replace its own
        # running agent on Windows.
        if ($assets -notcontains "gr-app-$platform.tar.gz") {
            Write-Host "::warning::$base predates unattended updates on Windows; this proof is skipped."
            return
        }
        $from = $base.Substring(1)
        $to = $Tag.Substring(1)
        & gh release download $base --repo $repo -p good-runner-setup.exe -D $work
        if ($LASTEXITCODE -ne 0) { throw "Could not download the $base setup program." }
        & gh release download $Tag --repo $repo -D (Join-Path $releases "v$to") -p releases.json -p "good-runner-$platform.exe" -p "gr-engine-$platform.exe" -p images.manifest
        if ($LASTEXITCODE -ne 0) { throw "Could not download $Tag." }
    }
    $candidate = Join-Path $releases "v$to"

    $node = Start-Process node -ArgumentList "`"$(Join-Path $PSScriptRoot 'update-feed.js')`"", 'serve', '47831', "`"$log`"", "`"$offer`"", "`"$releases`"" -PassThru -NoNewWindow
    & node (Join-Path $PSScriptRoot 'loopback-state.js') (Join-Path $data 'state.json') $feed
    if ($LASTEXITCODE -ne 0) { throw 'Could not write the loopback state.' }
    $setupLog = Join-Path $work 'setup.log'
    $setup = Start-Process -FilePath (Join-Path $work 'good-runner-setup.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$setupLog" -PassThru
    # Not -Wait: that also waits for the menu app setup leaves running.
    $null = $setup.Handle
    $setup.WaitForExit()
    if ($setup.ExitCode -ne 0) { Get-Content $setupLog -Tail 60; throw "Setup exited $($setup.ExitCode)." }
    Update-Feed wait $log $from 600
    Assert-Same 'installed version' $from (Get-AgentVersion)
    $current = Join-Path $data 'app\current'
    if (-not $Tag) { Wait-Until 600 "app $from" { "$(Get-Content -LiteralPath $current -ErrorAction SilentlyContinue)" -eq $from } }

    # Nothing below this touches the machine.
    # A release from before the bridge has none to show.
    $bridged = -not $Tag -or [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $bin 'good-runner.exe'))).Contains('Good Runner is restarting')
    Set-Offer $candidate
    if ($bridged) { Watch-Hold $to }
    Update-Feed wait $log $to 1800
    Wait-Until 600 "app/current $to" { "$(Get-Content -LiteralPath $current -ErrorAction SilentlyContinue)" -eq $to }
    Wait-Until 120 "the running app at $to" { @(Get-Process good-runner-app -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$data\app\$to\*" }).Count -gt 0 }
    Start-Sleep -Seconds 60
    Update-Feed steady $log $from $to
    foreach ($pair in @(@('agent', "good-runner-$platform.exe", 'good-runner.exe'), @('engine', "gr-engine-$platform.exe", 'gr-engine.exe'), @('manifest', 'images.manifest', 'images.manifest'))) {
        Assert-Same "$($pair[0]) hash" (Get-Sha (Join-Path $candidate $pair[1])) (Get-Sha (Join-Path $bin $pair[2]))
    }
    $agents = @(Get-CimInstance Win32_Process -Filter "Name='good-runner.exe'" | Where-Object { $_.CommandLine -like '* run *' })
    Assert-Same 'agent processes' 2 $agents.Count
    Assert-Same 'supervised agents' 1 @($agents | Where-Object { $_.CommandLine -like '*--supervised*' }).Count
    Write-Host "Unattended update from $from to $to passed."
    if ($Tag) { return }

    # A release whose engine is not the one signed is refused and changes nothing.
    $bad = Join-Path $releases 'v0.0.103'
    Copy-Item -LiteralPath $candidate -Destination $bad -Recurse
    Update-Feed sign $bad '0.0.103' $downloads
    [IO.File]::AppendAllText((Join-Path $bad "gr-engine-$platform.exe"), 'x')
    Set-Offer $bad
    Wait-Until 300 'the tampered release to be refused' { Test-Status 'update to 0.0.103 failed: update digest does not match' }
    Assert-Same 'version after a tampered release' $to (Get-AgentVersion)
    Assert-Same 'engine after a tampered release' (Get-Sha (Join-Path $candidate "gr-engine-$platform.exe")) (Get-Sha (Join-Path $bin 'gr-engine.exe'))
    Write-Host 'A tampered release was refused.'

    # A release that keeps dying is rolled back by itself and not taken again.
    New-Release '0.0.104' -Crash
    Set-Offer (Join-Path $releases 'v0.0.104')
    Wait-Until 900 'the crashing release to roll back' { Test-Status 'version 0.0.104 kept failing to start and was rolled back' }
    Assert-Same 'version after a rollback' $to (Get-AgentVersion)
    Assert-Same 'agent after a rollback' (Get-Sha (Join-Path $candidate "good-runner-$platform.exe")) (Get-Sha (Join-Path $bin 'good-runner.exe'))
    Update-Feed steady $log $from $to
    Write-Host 'A crashing release was rolled back.'
} catch {
    Write-Host '--- status.json'
    Get-Content -LiteralPath $status -ErrorAction SilentlyContinue
    Write-Host '--- last syncs'
    Get-Content -LiteralPath $log -Tail 5 -ErrorAction SilentlyContinue
    Get-ScheduledTaskInfo -TaskName 'good-runner' -ErrorAction SilentlyContinue | Format-List
    throw
} finally {
    if ($node) { Stop-Process -InputObject $node -Force -ErrorAction SilentlyContinue }
}
