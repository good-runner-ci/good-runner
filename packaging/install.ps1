# Run in an elevated PowerShell, from an unpacked release or by the setup program.
# It installs for the person signed in (see donor.ps1), or for -Account.
# -Package leaves connecting to `good-runner setup`.
param([switch]$Package, [switch]$BareMetal, [string]$Account)
$ErrorActionPreference = 'Stop'
# Started from PowerShell 7, Windows PowerShell inherits its module path and then
# can't load its own modules (Get-FileHash, DISM and the rest).
if ($PSVersionTable.PSVersion.Major -le 5) {
    $env:PSModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine') + ';' + (Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules')
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Open PowerShell as administrator to register the startup task.'
}
if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA is required.' }
# Only administrators can write here.
$records = Join-Path $env:ProgramFiles 'Good Runner'
foreach ($name in @('donor.ps1', 'good-runner.exe', 'gr-engine.exe', 'images.manifest', 'images.manifest.sig')) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)) { throw "Missing release file: $name" }
}
. (Join-Path $PSScriptRoot 'donor.ps1')
# The setup program hides this window, so keep what was said.
if ($Package) {
    New-Item -ItemType Directory -Force -Path $records | Out-Null
    Start-Transcript -Path (Join-Path $records 'install.log') -Force | Out-Null
}
$donor = Get-Donor -Account $Account
Write-Host "Installing for $($donor.Name)."
# Uninstall looks here for whose files to remove.
New-Item -ItemType Directory -Force -Path $records | Out-Null
Set-Content -LiteralPath (Join-Path $records 'donor') -Value $donor.User.Value
# Never opened from here: see donor.ps1.
$bin = Join-Path $donor.LocalAppData 'good-runner\bin'
$state = Join-Path $donor.LocalAppData 'good-runner\state.json'
# A step that fails below must not leave an already registered agent stopped.
trap { Start-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue; break }
# A running agent holds its files open, so an upgrade stops it first.
Stop-ScheduledTask -TaskName 'good-runner' -ErrorAction SilentlyContinue
# Stopping the task returns before the processes have gone. All are stopped
# before waiting, so a supervising agent cannot start its child again.
$running = @(Get-Process good-runner, gr-engine -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$bin\*" })
$running | Stop-Process -Force -ErrorAction SilentlyContinue
$running | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
# So is the updater, whose files are replaced below; its downloaded versions are
# named after theirs.
$updater = Join-Path $env:ProgramFiles 'Good Runner\updater'
Stop-ScheduledTask -TaskName 'good-runner-updater' -ErrorAction SilentlyContinue
$running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$updater\*" })
$running | Stop-Process -Force -ErrorAction SilentlyContinue
$running | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
$exe = Join-Path $bin 'good-runner.exe'
$packaged = Join-Path $PSScriptRoot 'good-runner.exe'

# This window is elevated and good-runner looks up docker, powershell and curl by
# name, so it never runs here: it runs as the donor, as does everything done in
# the donor's profile.
# The agent updates itself, so a package can be older than what is installed. A
# binary that cannot print a version counts as older and is replaced.
function Get-AgentVersion($Program) {
    try {
        $line = @(Invoke-Donor ('if exist "{0}" "{0}" version' -f $Program) -Quiet)[0]
        if ("$line" -match '^good-runner (\d+\.\d+\.\d+)') { [version]$Matches[1] }
    } catch {
        Write-Warning "Cannot read the version of ${Program}: $($_.Exception.Message)"
    }
}
$installed = Get-AgentVersion $exe
$offered = Get-AgentVersion $packaged
$keep = $installed -and $offered -and $installed -gt $offered
if ($keep) {
    Write-Host "Keeping good-runner $installed, which is newer than this package ($offered)."
} else {
    $files = @('good-runner.exe', 'gr-engine.exe', 'images.manifest', 'images.manifest.sig')
    $folders = @($bin)
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'node\node.exe')) {
        $files += 'node\node.exe'
        $folders += Join-Path $bin 'node'
    }
    $steps = @($folders | ForEach-Object { '(if not exist "{0}" mkdir "{0}")' -f $_ })
    $steps += $files | ForEach-Object { 'copy /y /b "{0}" "{1}" >nul' -f (Join-Path $PSScriptRoot $_), (Join-Path $bin $_) }
    Invoke-Donor ('({0}) || exit 1' -f ($steps -join ' && '))
    if ($LASTEXITCODE -ne 0) { throw "Could not copy Good Runner into $bin." }
}
if ($BareMetal) {
    Invoke-Donor ('"{0}" bare-metal on --state "{1}"' -f $packaged, $state)
    if ($LASTEXITCODE -ne 0) { throw 'Could not record the no-sandbox choice.' }
}

# Linux jobs run in a Hyper-V Linux VM, made through the Host Compute Service.
# Windows clients need only Virtual Machine Platform, which Home has too.
$version = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$homeEdition = $version.EditionID -like 'Core*'
# Administrator decisions read the package's manifest, not the donor's copy.
$manifest = Join-Path $PSScriptRoot 'images.manifest'
$hasLinux = Select-String -LiteralPath $manifest -SimpleMatch 'goodrunner.dev/linux-x64-hyperv@sha256:' -Quiet
$restartNeeded = $false
# A signed-in standard user's agent runs in that sign-in, which does not carry a
# group joined here until they sign in again.
$joined = $false
if ($hasLinux) {
    try {
        if ($version.InstallationType -eq 'Client') {
            # A PC with the Hyper-V role already has what it needs. Home has no
            # such role to ask about.
            $features = @('VirtualMachinePlatform')
            if (-not $homeEdition) { $features += 'Microsoft-Hyper-V' }
            $on = $features | Where-Object { (Get-WindowsOptionalFeature -Online -FeatureName $_).State -eq 'Enabled' }
            if (-not $on) {
                Write-Host 'Turning on Virtual Machine Platform for sandboxed jobs...'
                $result = Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart -WarningAction SilentlyContinue
                $restartNeeded = $result.RestartNeeded
            }
        } elseif (-not (Get-WindowsFeature -Name Hyper-V).Installed) {
            Write-Host 'Turning on Hyper-V for sandboxed jobs...'
            $result = Install-WindowsFeature -Name Hyper-V -IncludeManagementTools -WarningAction SilentlyContinue
            $restartNeeded = $result.RestartNeeded -ne 'No'
        }
        # Members may manage virtual machines without administrator rights.
        $hyperVAdmins = Get-LocalGroup -SID 'S-1-5-32-578'
        # Asking first is no good: Get-LocalGroupMember lists nobody once the
        # group holds an account that has since been deleted.
        try {
            Add-LocalGroupMember -Group $hyperVAdmins -Member $donor.Name
            $joined = $true
            # Only what setup added is removed on uninstall.
            New-Item -ItemType Directory -Force -Path $records | Out-Null
            Add-Content -LiteralPath (Join-Path $records 'hyperv-admin-added') -Value $donor.User.Value
        } catch [Microsoft.PowerShell.Commands.MemberExistsException] { }
        # After a restart the agent fetches the guest itself, as a newer agent does
        # when it starts.
        if (-not $keep -and -not $restartNeeded -and (Get-Service vmcompute -ErrorAction SilentlyContinue)) {
            Invoke-Donor ('"{0}" hyperv-image pull' -f $packaged)
            if ($LASTEXITCODE -ne 0) { Write-Warning 'Linux guest not downloaded yet; the agent will try again when it starts.' }
        }
    } catch {
        Write-Warning "Linux jobs on this PC are off: $($_.Exception.Message)"
    }
}
$global:LASTEXITCODE = 0

$hasImage = Select-String -LiteralPath $manifest -SimpleMatch '-job:windows@sha256:' -Quiet
# Hyper-V isolated Windows containers need the Hyper-V role on a client too;
# Home has neither.
if ($hasImage -and -not $homeEdition -and $version.InstallationType -eq 'Client') {
    try {
        if ((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V).State -ne 'Enabled') {
            Write-Host 'Turning on Hyper-V for Windows container jobs...'
            $result = Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -All -NoRestart -WarningAction SilentlyContinue
            if ($result.RestartNeeded) { $restartNeeded = $true }
        }
    } catch {
        Write-Warning "Windows container jobs on this PC are off: $($_.Exception.Message)"
    }
}
# Windows container jobs need Docker Engine: it starts containers through the same
# Windows service containerd would, without Docker Desktop. An existing Docker is
# left as it is.
if ($hasImage -and -not $homeEdition -and -not (Get-Service docker, com.docker.service -ErrorAction SilentlyContinue)) {
    try {
        Write-Host 'Installing Docker Engine for Windows container jobs...'
        if ($version.InstallationType -eq 'Client') {
            $result = Enable-WindowsOptionalFeature -Online -FeatureName Containers -All -NoRestart -WarningAction SilentlyContinue
            if ($result.RestartNeeded) { $restartNeeded = $true }
        } else {
            $result = Install-WindowsFeature -Name Containers -WarningAction SilentlyContinue
            if ($result.RestartNeeded -ne 'No') { $restartNeeded = $true }
        }
        $pins = @{}
        Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pins.env') | Where-Object { $_ -match '^([A-Za-z0-9_]+)=(.*)$' } | ForEach-Object { $pins[$Matches[1]] = $Matches[2] }
        # Only administrators can write under Program Files, so the archive
        # cannot change between the check and the unpacking.
        $staging = Join-Path $env:ProgramFiles "good-runner-docker-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $staging | Out-Null
        try {
            $zip = Join-Path $staging "docker-$($pins.DOCKER_VERSION).zip"
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest "https://download.docker.com/win/static/stable/x86_64/docker-$($pins.DOCKER_VERSION).zip" -OutFile $zip -UseBasicParsing
            if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $pins.DOCKER_SHA256) { throw 'Docker download does not match its checksum.' }
            Expand-Archive -LiteralPath $zip -DestinationPath $env:ProgramFiles -Force
        } finally {
            Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        }
        if (-not (Get-LocalGroup -Name docker-users -ErrorAction SilentlyContinue)) { New-LocalGroup -Name docker-users | Out-Null }
        try {
            Add-LocalGroupMember -Group docker-users -Member $donor.Name
            $joined = $true
        } catch [Microsoft.PowerShell.Commands.MemberExistsException] { }
        & (Join-Path $env:ProgramFiles 'docker\dockerd.exe') --register-service --group docker-users
        if ($LASTEXITCODE -ne 0) { throw 'Could not register the Docker service.' }
        New-Item -ItemType File -Force -Path (Join-Path $env:ProgramFiles 'Good Runner\docker-installed') | Out-Null
        if (-not $restartNeeded) { Start-Service docker }
    } catch {
        Write-Warning "Windows container jobs on this PC are off: $($_.Exception.Message)"
    }
}
$global:LASTEXITCODE = 0
# Whichever Docker service this PC has, Good Runner's or not: the person this is
# installed for is put in docker-users, and docker-users may ask the service its
# state (0x4) and start it (0x10), nothing else. Without that only an
# administrator can start Docker once it has stopped. The updater does the same
# (agent/updater_windows.iyi).
$dockerServices = @('docker', 'com.docker.service' | Where-Object { Get-Service -Name $_ -ErrorAction SilentlyContinue })
if ($dockerServices.Count -gt 0) {
    try {
        if (-not (Get-LocalGroup -Name docker-users -ErrorAction SilentlyContinue)) { New-LocalGroup -Name docker-users | Out-Null }
        $group = (Get-LocalGroup -Name docker-users).SID
        $sc = "$env:SystemRoot\System32\sc.exe"
        foreach ($name in $dockerServices) {
            $sddl = "$(& $sc sdshow $name)".Trim()
            if ($LASTEXITCODE -ne 0) { throw "cannot read the rights on $name" }
            $security = [Security.AccessControl.RawSecurityDescriptor]::new($sddl)
            $acl = $security.DiscretionaryAcl
            if (-not ($acl | Where-Object { $_.SecurityIdentifier -eq $group -and $_.AceType -eq 'AccessAllowed' -and ($_.AccessMask -band 0x14) -eq 0x14 })) {
                $acl.InsertAce($acl.Count, [Security.AccessControl.CommonAce]::new('None', 'AccessAllowed', 0x14, $group, $false, $null))
                & $sc sdset $name $security.GetSddlForm('All') | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "cannot change the rights on $name" }
            }
            Write-Host "Members of docker-users may start the $name service."
        }
        try {
            Add-LocalGroupMember -Group docker-users -Member $donor.Name
            $joined = $true
        } catch [Microsoft.PowerShell.Commands.MemberExistsException] { }
    } catch {
        Write-Warning "Only an administrator can start Docker on this PC: $($_.Exception.Message)"
    }
}
# The updater keeps itself and the Docker setup installed current. It runs as
# SYSTEM, so it is only ever made from a program the setup program put under
# Program Files: what was unpacked anywhere else is not checked by anything and
# could be changed while this runs, so it is never run elevated.
$fromSetup = [IO.Path]::GetFullPath($PSScriptRoot).StartsWith("$env:ProgramFiles\", [StringComparison]::OrdinalIgnoreCase)
if (-not $fromSetup) {
    Write-Host 'Docker is kept up to date only when Good Runner is installed with good-runner-setup.exe.'
}
if ($fromSetup) { try {
    $staging = Join-Path $env:ProgramFiles "good-runner-updater-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $staging | Out-Null
    try {
        $copy = Join-Path $staging 'good-runner.exe'
        Copy-Item -LiteralPath $packaged -Destination $copy
        $arguments = @('updater', 'install', '--donor', "*$($donor.User.Value)")
        if (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Good Runner\docker-installed')) { $arguments += '--manage-docker' }
        & $copy @arguments
        if ($LASTEXITCODE -ne 0) { throw "good-runner updater install exited $LASTEXITCODE." }
    } finally {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }
    $action = New-ScheduledTaskAction -Execute (Join-Path $updater 'good-runner.exe') -Argument 'updater run'
    $triggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Hours 1)))
    $system = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    # A run can wait hours for the computer to be idle; a second one is not started.
    $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'good-runner-updater' -Action $action -Trigger $triggers -Principal $system -Settings $settings -Force | Out-Null
} catch {
    Write-Warning "Automatic updates of Docker are off: $($_.Exception.Message)"
} }
$global:LASTEXITCODE = 0
if (-not $Package) {
    Invoke-Donor ('if not exist "{1}" "{0}" enrol --state "{1}"' -f $packaged, $state)
    if ($LASTEXITCODE -ne 0) { throw 'Enrollment failed.' }
}
Invoke-Donor ('if exist "{1}" "{0}" status --state "{1}"' -f $packaged, $state)
if ($LASTEXITCODE -ne 0) { throw 'Cannot load enrolled state.' }
# The agent pulls the Windows job image itself once Docker answers.
if ($donor.Logon -eq 'S4U') {
    $action = New-ScheduledTaskAction -Execute $exe -Argument ('run --state "{0}"' -f $state)
    # Sign-in starts it too, should it have stopped since the last boot; a
    # running one is left alone.
    $triggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -AtLogOn -User $donor.Name))
} else {
    # In their own session, so without a console window in front of them.
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" -Argument ('--headless "{0}" run --state "{1}"' -f $exe, $state)
    $triggers = @(New-ScheduledTaskTrigger -AtLogOn -User $donor.Name)
}
$taskPrincipal = New-ScheduledTaskPrincipal -UserId $donor.Name -LogonType $donor.Logon -RunLevel Limited
# Without the battery switches a laptop neither starts it nor keeps it running
# once unplugged.
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit (New-TimeSpan -Seconds 0)
Register-ScheduledTask -TaskName 'good-runner' -Action $action -Trigger $triggers -Principal $taskPrincipal -Settings $settings -Force | Out-Null
# The donor may start their own task, so that opening Good Runner after quitting
# it needs no administrator.
$scheduler = New-Object -ComObject Schedule.Service
$scheduler.Connect()
$task = $scheduler.GetFolder('\').GetTask('good-runner')
$sddl = $task.GetSecurityDescriptor(4)
# An upgrade keeps what is there. 0x20 is the right to start it.
$may = [Security.AccessControl.RawSecurityDescriptor]::new($sddl).DiscretionaryAcl | Where-Object { $_.SecurityIdentifier -eq $donor.User -and ($_.AccessMask -band 0x20) }
if (-not $may) { $task.SetSecurityDescriptor("$sddl(A;;GRGX;;;$($donor.User.Value))", 0) }
# A new group reaches their sign-in only after a restart, which starts the agent.
if ($joined -and $donor.Logon -ne 'S4U') { $restartNeeded = $true } else { Start-ScheduledTask -TaskName 'good-runner' }
# The menu app starts at the donor's sign-in, and after a restart the connect
# page opens. The setup program cannot write these itself: its own user registry
# is the administrator's.
if ($Package) {
    $run = 'HKCU\Software\Microsoft\Windows\CurrentVersion'
    Invoke-Donor ('reg add "{0}\Run" /v GoodRunnerApp /t REG_SZ /d "\"{1}\"" /f' -f $run, (Join-Path $records 'good-runner-app.exe'))
    if ($LASTEXITCODE -ne 0) { Write-Warning 'The menu app will not start at sign-in.' }
    if ($restartNeeded) {
        Invoke-Donor ('reg add "{0}\RunOnce" /v GoodRunnerSetup /t REG_SZ /d "\"{1}\" setup" /f' -f $run, (Join-Path $records 'good-runner.exe'))
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Open "Set up Good Runner" after restarting.' }
    }
    $global:LASTEXITCODE = 0
}
if ($Package) { Stop-Transcript | Out-Null }
if ($restartNeeded) { exit 3010 }
