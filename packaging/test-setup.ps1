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

# First over somebody else's Docker, the runner's own: setup may only let
# docker-users start it. A stand-in for Docker Desktop's service is there too.
$sc = "$env:SystemRoot\System32\sc.exe"
if (Get-LocalGroup -Name docker-users -ErrorAction SilentlyContinue) { Remove-LocalGroup -Name docker-users }
& $sc create com.docker.service binPath= "$env:SystemRoot\System32\cmd.exe" start= demand | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not register a stand-in for Docker Desktop.' }
$theirs = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\docker').ImagePath
$log = Join-Path $work 'setup.log'
$setup = Start-Process -FilePath (Join-Path $work 'good-runner-setup.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$log" -PassThru
$null = $setup.Handle
$setup.WaitForExit()
if ($setup.ExitCode -ne 0) { Get-Content $log -Tail 60; throw "Setup over another Docker exited $($setup.ExitCode)." }
$said = Get-Content (Join-Path $env:ProgramFiles 'Good Runner\install.log') -Raw
foreach ($service in 'docker', 'com.docker.service') {
    if (-not $said.Contains("Members of docker-users may start the $service service.")) { Write-Host $said; throw "Setup did not grant the start of $service." }
}
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
if (-not (Get-LocalGroupMember -Group docker-users | Where-Object { $_.SID.Value -eq $me })) { throw 'Setup did not put the donor in docker-users.' }
if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\docker').ImagePath -ne $theirs) { throw 'Setup changed a Docker it did not install.' }
if (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Good Runner\docker-installed')) { throw 'Setup counts another Docker as its own.' }
& (Join-Path $PSScriptRoot 'test-docker-start.ps1')
& (Join-Path $PSScriptRoot 'test-docker-start.ps1') -Service com.docker.service -Unstartable
& $sc delete com.docker.service | Out-Null
$deadline = [DateTime]::UtcNow.AddSeconds(60)
while ((Get-Service com.docker.service -ErrorAction SilentlyContinue) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Seconds 1 }
if (Get-Service com.docker.service -ErrorAction SilentlyContinue) { throw 'The stand-in service did not go away.' }

# The runner ships its own Docker service; remove it so setup installs ours.
Stop-Service docker -Force
& (Get-Command dockerd).Source --unregister-service
if ($LASTEXITCODE -ne 0) { throw 'Could not remove the runner Docker service.' }
$deadline = [DateTime]::UtcNow.AddSeconds(60)
while ((Get-Service docker -ErrorAction SilentlyContinue) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Seconds 1 }
if (Get-Service docker -ErrorAction SilentlyContinue) { throw 'The runner Docker service did not go away.' }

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
    Get-Content (Join-Path $env:ProgramFiles 'Good Runner\install.log')
    throw 'Docker Engine is not running.'
}
Get-Content (Join-Path $env:ProgramFiles 'Good Runner\install.log')
$said = & $docker run --rm --isolation=hyperv mcr.microsoft.com/windows/nanoserver:ltsc2022 cmd /c echo from-hyperv
if ($LASTEXITCODE -ne 0 -or $said -notmatch 'from-hyperv') { throw 'A Hyper-V container did not run on the installed Docker Engine.' }
$deadline = [DateTime]::UtcNow.AddSeconds(30)
do {
    $task = Get-ScheduledTask -TaskName 'good-runner'
    if ($task.State -eq 'Running') { break }
    Start-Sleep -Seconds 1
} while ([DateTime]::UtcNow -lt $deadline)
if ($task.State -ne 'Running') { Get-Content $log -Tail 60; throw 'The agent is not running.' }

# Quitting as the menu does, then opening the Start menu shortcut. All of it runs
# in one-off tasks without administrator rights: neither may need any.
$data = Join-Path $env:LOCALAPPDATA 'good-runner'
$menuApp = Join-Path $app 'good-runner-app.exe'
function Get-Ours { @(Get-Process good-runner, good-runner-app, gr-engine -ErrorAction SilentlyContinue) }
function Show-Ours {
    Get-CimInstance Win32_Process | Where-Object { $_.Name -like 'good-runner*' -or $_.Name -like 'gr-*' } | Format-Table ProcessId, ParentProcessId, CommandLine -Wrap | Out-String | Write-Host
    if (Test-Path -LiteralPath "$data\quit") { Write-Host "quit: $(Get-Content -LiteralPath "$data\quit")" }
}
function Wait-For([int]$seconds, [string]$what, [scriptblock]$ready) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while (-not (& $ready)) {
        if ([DateTime]::UtcNow -gt $deadline) { Show-Ours; throw "Timed out: $what" }
        Start-Sleep -Milliseconds 500
    }
}
function Get-Icon { @(Get-CimInstance Win32_Process -Filter "Name='good-runner-app.exe'" | Where-Object { $_.CommandLine -match '\btray$' }) }
function Test-Agent { (Get-ScheduledTask -TaskName 'good-runner').State -eq 'Running' }
function Assert-Down([string]$after) {
    foreach ($second in 1..20) {
        if (Get-Ours) { Show-Ours; throw "Good Runner came back by itself after $after." }
        Start-Sleep -Seconds 1
    }
}
function Set-Icon([string]$to) { [IO.File]::WriteAllText("$data\icon", "$to`n") }
# The updater runs for a moment as SYSTEM after setup, under the same name.
Wait-For 300 'the first run of the updater to end' { (Get-ScheduledTask -TaskName 'good-runner-updater').State -ne 'Running' }

$scheduler = New-Object -ComObject Schedule.Service
$scheduler.Connect()
$sddl = $scheduler.GetFolder('\').GetTask('good-runner').GetSecurityDescriptor(4)
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User
$may = @([Security.AccessControl.RawSecurityDescriptor]::new($sddl).DiscretionaryAcl | Where-Object { $_.SecurityIdentifier -eq $me -and ($_.AccessMask -band 0x20) })
if ($may.Count -ne 1) { throw "The donor should be let start their own task once: $sddl" }

Wait-For 30 'the icon' { Get-Icon }
Set-Icon 'off'
Wait-For 15 'the icon to go' { -not (Get-Icon) }
if (-not (Test-Agent)) { throw 'Hiding the icon stopped the agent.' }
Set-Icon 'on'
Wait-For 15 'the icon to come back' { Get-Icon }

. (Join-Path $PSScriptRoot 'donor.ps1')
Invoke-Donor ('"{0}" quit' -f $menuApp)
if ($LASTEXITCODE -ne 0) { Show-Ours; throw "quit exited $LASTEXITCODE." }
Wait-For 40 'everything of Good Runner to end' { -not (Get-Ours) }
Assert-Down 'quitting'
if (Test-Agent) { throw 'The startup task still counts as running.' }

Set-Icon 'off'
Start-Process -FilePath (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Good Runner\Good Runner.lnk')
Wait-For 60 'the agent after opening the shortcut' { (Test-Agent) -and (Get-Process good-runner -ErrorAction SilentlyContinue) }
Wait-For 30 'the quit to be over' { -not (Test-Path -LiteralPath "$data\quit") }
Wait-For 20 'the window' { Get-Process good-runner-app -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } }
Start-Sleep -Seconds 3
if (Get-Icon) { Show-Ours; throw 'The icon shows although it is turned off.' }
Set-Icon 'on'
Wait-For 20 'the icon after turning it on' { Get-Icon }

# With the window open, which goes too, and started again as a donor without
# administrator rights would have it started.
Invoke-Donor ('"{0}" quit --now' -f $menuApp)
if ($LASTEXITCODE -ne 0) { Show-Ours; throw "quit --now exited $LASTEXITCODE." }
Wait-For 40 'everything to end, the window too' { -not (Get-Ours) }
Assert-Down 'quitting with the window open'
Invoke-Donor ('"{0}" start' -f $menuApp)
if ($LASTEXITCODE -ne 0) { Show-Ours; throw "start exited $LASTEXITCODE." }
Wait-For 30 'the agent after starting it' { Test-Agent }
Write-Host 'Good Runner quits, stays down and comes back when it is opened.'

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

# Someone without administrator rights. Their tasks run only while they are
# signed in, which a runner cannot do for a second account, so what is checked
# here is what setup decides for them and that Windows accepts it.
$name = 'grstandard'
$password = ConvertTo-SecureString ('Gr!' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
New-LocalUser -Name $name -Password $password -AccountNeverExpires | Out-Null
try {
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name
    # A profile, as anyone who has signed in has.
    $signedIn = Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList '/c', 'exit 0' -WorkingDirectory $env:SystemRoot -Credential ([pscredential]::new("$env:COMPUTERNAME\$name", $password)) -LoadUserProfile -Wait -PassThru
    if ($signedIn.ExitCode -ne 0) { throw "Could not sign in as $name." }
    $them = Get-Donor -Account "$env:COMPUTERNAME\$name"
    $sid = (Get-LocalUser -Name $name).SID.Value
    $folder = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid").ProfileImagePath
    if ($them.User.Value -ne $sid -or $them.LocalAppData -ne (Join-Path $folder 'AppData\Local')) { throw "Setup would install for $($them.Name) into $($them.LocalAppData)." }
    if ($them.Logon -ne 'Interactive' -or (Get-Donor).Logon -ne 'S4U') { throw 'Wrong kind of task for one of the accounts.' }
    $task = New-ScheduledTaskPrincipal -UserId $them.Name -LogonType $them.Logon -RunLevel Limited
    Register-ScheduledTask -TaskName 'good-runner-standard' -Action (New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" -Argument '--headless cmd.exe /c exit 0') -Principal $task | Out-Null
    Unregister-ScheduledTask -TaskName 'good-runner-standard' -Confirm:$false
} finally {
    Remove-LocalUser -Name $name
}

# An account Windows will not run a signed-out task for, as with an Entra ID
# account: here this one, denied the batch logon. Last, as it stays denied on
# this throwaway runner.
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$rights = Join-Path $work 'rights.inf'
Set-Content -LiteralPath $rights -Encoding Unicode -Value '[Unicode]', 'Unicode=yes', '[Version]', 'signature="$CHICAGO$"', 'Revision=1', '[Privilege Rights]', "SeDenyBatchLogonRight = *$me"
& secedit.exe /configure /db (Join-Path $work 'rights.sdb') /cfg $rights /areas USER_RIGHTS | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not deny the batch logon.' }
$script:donor = Get-Donor
# The runner is signed in, so the task it turns to runs the command.
$said = @(Invoke-Donor 'echo reached' -Quiet 3>$null)
if ($script:donor.Logon -ne 'Interactive') { throw "A refused signed-out task was not noticed: $($script:donor.Logon)" }
if ($LASTEXITCODE -ne 0 -or $said -notcontains 'reached') { throw "The signed-in task did not run the command: exit $LASTEXITCODE, $said" }
Write-Host 'Windows setup installs, runs and uninstalls cleanly.'
