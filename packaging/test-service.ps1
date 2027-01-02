# Hosted Windows runner only, with a loopback-only coordinator.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $env:RUNNER_TEMP ('good-runner-install-' + [guid]::NewGuid())
$oldLocalAppData = $env:LOCALAPPDATA

# A folder the elevated scripts can use and the donor's own one-off tasks cannot.
# A hosted runner's donor keeps the administrator group, so what stands for
# "administrators only" here is a denial of batch logons, which scheduled tasks
# are and this script is not. A junction planted in the donor's profile points at
# it, and nothing in it may be read, changed or removed.
$locked = Join-Path $work 'admin only'
$secret = 'only administrators may read this'
function New-Locked {
    if ([Security.Principal.WindowsIdentity]::GetCurrent().Groups.Value -contains 'S-1-5-3') { throw 'This test cannot run from a scheduled task.' }
    if (Test-Path -LiteralPath $locked) { Remove-Item -LiteralPath $locked -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $locked | Out-Null
    & icacls $locked /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /deny '*S-1-5-3:(OI)(CI)F' /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not lock the folder.' }
    New-Item -ItemType Directory -Path (Join-Path $locked 'good-runner\bin') | Out-Null
    foreach ($name in @('bin\good-runner.exe', 'storage.json', 'install.log', 'uninstall-step.txt', 'setup-step.txt')) {
        [IO.File]::WriteAllText((Join-Path $locked "good-runner\$name"), $secret)
    }
}
function Get-Contents {
    @(Get-ChildItem -LiteralPath $locked -Recurse -Force | Sort-Object FullName | ForEach-Object {
        if ($_.PSIsContainer) { $_.FullName } else { "$($_.FullName): $([IO.File]::ReadAllText($_.FullName))" }
    }) -join "`n"
}
function Add-Junction([string]$at, [string]$target) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $at) | Out-Null
    New-Item -ItemType Junction -Path $at -Target $target | Out-Null
}
try {
    $env:LOCALAPPDATA = Join-Path $work 'local'
    $package = Join-Path $work 'package'
    New-Item -ItemType Directory -Force -Path $package | Out-Null
    Push-Location $root
    try {
        & iyi build cmd/good_runner/main.iyi -o (Join-Path $package 'good-runner.exe') --no-color
        if ($LASTEXITCODE -ne 0) { throw 'Agent build failed.' }
        & iyi build cmd/gr_engine/main.iyi -o (Join-Path $package 'gr-engine.exe') --no-color
        if ($LASTEXITCODE -ne 0) { throw 'Engine build failed.' }
    } finally { Pop-Location }
    Copy-Item (Join-Path $PSScriptRoot 'install.ps1'), (Join-Path $PSScriptRoot 'donor.ps1'), (Join-Path $PSScriptRoot 'pins.env'), (Join-Path $PSScriptRoot 'windows\uninstall.ps1') $package
    & node (Join-Path $PSScriptRoot 'test-manifest.js') $package
    if ($LASTEXITCODE -ne 0) { throw 'Failed to create signed manifest.' }

    # Setup, over a donor folder that is a junction: it fails, and writes nothing
    # through it.
    $data = Join-Path $env:LOCALAPPDATA 'good-runner'
    New-Locked
    Add-Junction $data (Join-Path $locked 'good-runner')
    $before = Get-Contents
    $said = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $package 'install.ps1') -Package 2>&1 | Out-String)
    Write-Host $said
    if ((Get-Contents) -ne $before) { throw "Setup wrote through a junction: $(Get-Contents)" }
    if (-not $said.Contains('Could not copy Good Runner into')) { throw 'Setup did not stop at the junction.' }
    if (Get-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue) { throw 'Setup went on past the junction.' }
    & cmd /c rmdir $data
    if ($LASTEXITCODE -ne 0) { throw 'Could not remove the junction.' }
    New-Item -ItemType Directory -Force -Path $data | Out-Null

    # A coordinator that answers, and jobs without a sandbox allowed: a machine a
    # job could reach, which is when it is kept awake.
    $coordinator = Start-Process node -ArgumentList "`"$(Join-Path $PSScriptRoot 'update-feed.js')`"", 'serve', '47832', "`"$(Join-Path $work 'syncs.log')`"", "`"$(Join-Path $work 'offer.json')`"" -PassThru -NoNewWindow
    $state = @{ version=1; coordinator_url='http://127.0.0.1:47832'; machine_id='test'; machine_name='test'; seed_b64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('0123456789abcdef0123456789abcdef')); seq=0; active_leases=@(); pending_reports=@() } | ConvertTo-Json -Compress
    $stateFile = Join-Path $env:LOCALAPPDATA 'good-runner\state.json'
    [IO.File]::WriteAllText($stateFile, $state)
    & (Join-Path $package 'good-runner.exe') bare-metal on --state $stateFile
    if ($LASTEXITCODE -ne 0) { throw 'Could not allow jobs without a sandbox.' }
    & (Join-Path $package 'install.ps1')
    $task = Get-ScheduledTask -TaskName 'good-runner'
    $kinds = @($task.Triggers | Where-Object Enabled | ForEach-Object { $_.CimClass.CimClassName })
    if ($kinds -notcontains 'MSFT_TaskBootTrigger' -or $kinds -notcontains 'MSFT_TaskLogonTrigger') { throw 'Startup and sign-in triggers were not registered.' }
    if ($task.Settings.DisallowStartIfOnBatteries -or $task.Settings.StopIfGoingOnBatteries) { throw 'The agent would not run on battery.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    do {
        $task = Get-ScheduledTask -TaskName 'good-runner'
        if ($task.State -eq 'Running') { break }
        Start-Sleep -Seconds 1
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($task.State -ne 'Running') {
        $info = Get-ScheduledTaskInfo -TaskName 'good-runner'
        Write-Host ("Task state={0} lastResult=0x{1:X8} lastRun={2}" -f $task.State, ([uint32]$info.LastTaskResult), $info.LastRunTime)
        $log = Join-Path $work 'scheduled-output.txt'
        $agentExe = Join-Path $env:LOCALAPPDATA 'good-runner\bin\good-runner.exe'
        $stateFile = Join-Path $env:LOCALAPPDATA 'good-runner\state.json'
        $diagnostic = New-ScheduledTaskAction -Execute $env:ComSpec -Argument ('/c ""{0}" run --state "{1}" > "{2}" 2>&1"' -f $agentExe, $stateFile, $log)
        Set-ScheduledTask -TaskName 'good-runner' -Action $diagnostic | Out-Null
        Start-ScheduledTask -TaskName 'good-runner'
        Start-Sleep -Seconds 5
        if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log }
        Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-TaskScheduler/Operational'; StartTime=(Get-Date).AddMinutes(-5)} -ErrorAction SilentlyContinue |
            Where-Object { $_.Message -like '*good-runner*' } | Select-Object -First 10 TimeCreated, Id, Message | Format-List
        throw 'Scheduled agent did not start.'
    }

    # The system itself has to list the hold while it is wanted, and only then.
    $agent = Join-Path $env:LOCALAPPDATA 'good-runner\bin\good-runner.exe'
    function Get-Requests { & powercfg.exe /requests | Out-String }
    function Expect-Listed([bool]$wanted, [string]$when) {
        $deadline = [DateTime]::UtcNow.AddSeconds(90)
        do {
            $requests = Get-Requests
            $listed = $requests.Contains('Good Runner is ready for GitHub Actions jobs')
            if ($listed -eq $wanted) { break }
            Start-Sleep -Seconds 1
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($listed -ne $wanted) {
            Write-Host $requests
            & $agent status --state $stateFile
            throw "The hold is listed: $listed. Wanted: $wanted ($when)."
        }
        Write-Host "Listed by the system: $listed ($when)"
        if ($listed) { Write-Host ($requests -split '(?m)^DISPLAY:|^AWAYMODE:' -match 'SYSTEM:') }
    }
    function Invoke-Agent { & $agent @args --state $stateFile; if ($LASTEXITCODE -ne 0) { throw "good-runner $args failed." } }
    # What the agent told the coordinator about the time it was not checking in.
    $syncs = Join-Path $work 'syncs.log'
    function Get-Syncs { @(Get-Content -LiteralPath $syncs -ErrorAction SilentlyContinue) }
    function Expect-Report([int]$skip, [string]$what, [string]$when) {
        $deadline = [DateTime]::UtcNow.AddSeconds(120)
        do {
            foreach ($line in (Get-Syncs | Select-Object -Skip $skip)) {
                $gap = ($line | ConvertFrom-Json).gap
                if (-not $gap) { continue }
                $words = @($gap.events | ForEach-Object what)
                if ($words -notcontains $what) { continue }
                if ($words -contains 'log_unreadable') { throw "The System log could not be read ($when): $line" }
                if (-not $gap.os_build) { throw "No Windows build was reported ($when): $line" }
                if ($line -match [regex]::Escape($env:COMPUTERNAME)) { throw "The report names this computer ($when): $line" }
                Write-Host "Reported from Windows build $($gap.os_build) ($when): $($words -join ' ')"
                return
            }
            Start-Sleep -Seconds 2
        } while ([DateTime]::UtcNow -lt $deadline)
        Get-Syncs | Select-Object -Last 5 | Write-Host
        throw "No check-in reported $what ($when)."
    }
    $principal = (Get-ScheduledTask -TaskName 'good-runner').Principal
    Write-Host "The agent runs as a $($principal.LogonType) task."
    Expect-Listed $true 'installed, connected and able to take a job'
    # A first install reads back through the Windows log, which has this boot.
    Expect-Report 0 'boot' 'the first check-in after installing'
    $status = Invoke-Agent status | Out-String
    Write-Host $status
    if ($status -notmatch 'keep_awake: on' -or $status -notmatch 'staying_awake: yes') { throw 'The status does not say the computer is held awake.' }
    Invoke-Agent keep-awake off
    Expect-Listed $false 'the donor turned it off'
    Invoke-Agent keep-awake on
    Expect-Listed $true 'the donor turned it on again'
    # Paused, it still has to be awake to be resumed.
    Invoke-Agent policy pause
    Start-Sleep -Seconds 5
    Expect-Listed $true 'paused'
    Invoke-Agent policy run
    # An agent that dies hands nothing over: the supervisor's own hold covers
    # the wait before the next one.
    function Get-Supervised { Get-CimInstance Win32_Process -Filter "Name='good-runner.exe'" | Where-Object { $_.CommandLine -like '*--supervised*' } }
    $child = @(Get-Supervised)
    if ($child.Count -ne 1) { throw "Expected one supervised agent, found $($child.Count)." }
    Stop-Process -Id $child[0].ProcessId -Force
    Wait-Process -Id $child[0].ProcessId -Timeout 10 -ErrorAction SilentlyContinue
    $alone = 0
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    while ($true) {
        $requests = Get-Requests
        if (@(Get-Supervised).Count) { break }
        if (-not $requests.Contains('Good Runner is ready for GitHub Actions jobs')) { Write-Host $requests; throw 'The hold was dropped when the agent died.' }
        $alone++
        if ([DateTime]::UtcNow -ge $deadline) { throw 'The agent was not started again.' }
    }
    if (-not $alone) { throw 'No sample was taken before the next agent started.' }
    Write-Host "Listed by the system in $alone samples with no agent running."
    # Killed outright, the agent cannot let go itself: its handle closes.
    Get-Process good-runner | Stop-Process -Force
    Expect-Listed $false 'the agent was killed'
    Stop-ScheduledTask -TaskName 'good-runner'
    # Gone for longer than a check-in may be late, the next agent says so.
    Start-Sleep -Seconds 100
    $seen = (Get-Syncs).Count
    Start-ScheduledTask -TaskName 'good-runner'
    Expect-Report $seen 'agent_started' 'the task was stopped and started again'
    Get-Process good-runner | Stop-Process -Force
    Stop-ScheduledTask -TaskName 'good-runner'

    # A person who is not an administrator runs the agent as an interactive task.
    # A runner cannot sign a second account in, so the agent is started as one.
    $standard = 'grawake'
    $password = ConvertTo-SecureString ('Gr!' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
    $theirs = Join-Path $env:PUBLIC ('good-runner-awake-' + [guid]::NewGuid())
    New-LocalUser -Name $standard -Password $password -AccountNeverExpires | Out-Null
    try {
        New-Item -ItemType Directory -Path $theirs | Out-Null
        Copy-Item (Join-Path $package 'good-runner.exe'), (Join-Path $package 'gr-engine.exe') $theirs
        [IO.File]::WriteAllText("$theirs\state.json", $state)
        & "$theirs\good-runner.exe" bare-metal on --state "$theirs\state.json"
        & icacls.exe $theirs /grant "${standard}:(OI)(CI)M" /T /Q | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Could not share the folder.' }
        $credential = [pscredential]::new("$env:COMPUTERNAME\$standard", $password)
        function Start-Theirs { Start-Process "$theirs\good-runner.exe" -ArgumentList 'run', '--state', "`"$theirs\state.json`"" -Credential $credential -LoadUserProfile -UseNewEnvironment -WorkingDirectory $theirs -RedirectStandardOutput "$theirs\out.txt" -RedirectStandardError "$theirs\err.txt" -PassThru }
        $seen = (Get-Syncs).Count
        $theirAgent = Start-Theirs
        try { Expect-Listed $true "run by $standard, who is not an administrator" }
        catch {
            Write-Host "Started: exited=$($theirAgent.HasExited) code=$(if ($theirAgent.HasExited) { $theirAgent.ExitCode })"
            Get-Process good-runner -IncludeUserName -ErrorAction SilentlyContinue | Format-Table Id, UserName, Path | Out-String | Write-Host
            Get-ChildItem -LiteralPath $theirs | Format-Table Name, Length | Out-String | Write-Host
            foreach ($file in 'out.txt', 'err.txt', 'status.json', 'awake') {
                Write-Host "--- $file"
                Get-Content -LiteralPath "$theirs\$file" -ErrorAction SilentlyContinue | Out-String | Write-Host
            }
            throw
        }
        Get-Process good-runner -IncludeUserName | Format-Table Id, UserName, Path | Out-String | Write-Host
        # A standard account reads the System log too.
        Expect-Report $seen 'boot' "the first check-in of $standard"
        Get-Process good-runner | Stop-Process -Force
        Expect-Listed $false "$standard's agent was killed"
        Start-Sleep -Seconds 100
        $seen = (Get-Syncs).Count
        $null = Start-Theirs
        Expect-Report $seen 'agent_started' "$standard's agent was started again"
        Get-Process good-runner | Stop-Process -Force
        Expect-Listed $false "$standard's second agent was killed"
    } finally {
        Get-Process good-runner -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Remove-LocalUser -Name $standard
        Remove-Item -LiteralPath $theirs -Recurse -Force -ErrorAction SilentlyContinue
    }

    # Removal, with a junction above the donor folder, so a delete by name would
    # land inside what only administrators may touch: nothing there is read or
    # deleted. Run as the uninstaller runs it.
    $env:LOCALAPPDATA = Join-Path $work 'planted'
    New-Locked
    Add-Junction $env:LOCALAPPDATA $locked
    $before = Get-Contents
    $said = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $package 'uninstall.ps1') 2>&1 | Out-String)
    Write-Host $said
    if ($LASTEXITCODE -ne 0) { throw "Uninstall exited $LASTEXITCODE." }
    if ((Get-Contents) -ne $before) { throw "Uninstall removed or changed what is behind a junction: $(Get-Contents)" }
    $report = Join-Path $package 'job-data-left.txt'
    if (Test-Path -LiteralPath $report) { $said += Get-Content -LiteralPath $report -Raw }
    if ($said.Contains($secret)) { throw 'Uninstall read through a junction.' }
    if (Get-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue) { throw 'The startup task is still registered.' }
    Write-Host 'A junction in the donor profile led setup and removal nowhere.'
} finally {
    if ($coordinator) { Stop-Process -Id $coordinator.Id -Force -ErrorAction SilentlyContinue }
    Stop-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName 'good-runner' -Confirm:$false -ErrorAction SilentlyContinue
    $env:LOCALAPPDATA = $oldLocalAppData
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
