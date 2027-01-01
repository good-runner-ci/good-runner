# Dot-sourced by install.ps1 and uninstall.ps1, which run elevated. The donor's
# jobs can write anywhere under the donor's profile, and a junction there would
# send an elevated read, write or delete wherever it points. So neither script
# opens a path in it: what has to happen there is a command the donor runs
# without administrator rights, through a one-off task.
#
# The donor is the person signed in where setup was started. That is not always
# the account this runs as: someone without administrator rights types an
# administrator's name and password at the prompt, and the elevated process is
# then the administrator's.
function Get-Donor {
    param([string]$Account)
    if ($Account) {
        return Resolve-Donor ([Security.Principal.NTAccount]::new($Account).Translate([Security.Principal.SecurityIdentifier]))
    }
    # The desktop of this session belongs to whoever signed in to it. A session
    # with no desktop (a remote shell, CI) has only the account this runs as.
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $desktop = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" -ErrorAction SilentlyContinue | Select-Object -First 1
    $owner = if ($desktop) { (Invoke-CimMethod -InputObject $desktop -MethodName GetOwnerSid -ErrorAction SilentlyContinue).Sid }
    if ($owner) { return Resolve-Donor ([Security.Principal.SecurityIdentifier]::new($owner)) }
    Resolve-Donor ([Security.Principal.WindowsIdentity]::GetCurrent().User)
}

# The profile folder comes from the machine's own list, which only
# administrators write, never from anything the donor can set.
function Resolve-Donor {
    param([Security.Principal.SecurityIdentifier]$Sid)
    $name = $Sid.Translate([Security.Principal.NTAccount]).Value
    $data = if ($Sid -eq [Security.Principal.WindowsIdentity]::GetCurrent().User) {
        $env:LOCALAPPDATA
    } else {
        $folder = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$($Sid.Value)" -ErrorAction SilentlyContinue).ProfileImagePath
        if ($folder) { Join-Path ([Environment]::ExpandEnvironmentVariables($folder)) 'AppData\Local' }
    }
    if (-not $data) { throw "$name has no profile on this PC. Sign in as them once, then run setup again." }
    # A task that runs while its account is signed out (S4U) can be registered
    # for the administrator running this, but Windows refuses it for a standard
    # user. Theirs run while they are signed in. So do those of an account that
    # turns out never to get one run: see Invoke-Donor.
    $logon = if ($Sid -eq [Security.Principal.WindowsIdentity]::GetCurrent().User) { 'S4U' } else { 'Interactive' }
    [pscustomobject]@{ Name = $name; User = $Sid; LocalAppData = $data; Logon = $logon }
}

# Runs $Command in cmd as the donor, shows what it prints (with -Quiet, returns
# it instead) and leaves its exit code in $LASTEXITCODE. The output comes back
# over a pipe, never a file. The donor's own programs write it, and any of the
# donor's processes could open the pipe, so it is only ever shown or matched,
# never trusted.
function Invoke-Donor {
    param([string]$Command, [switch]$Quiet, [int]$Minutes = 0)
    $identity = if ($script:donor) { $script:donor } else { Get-Donor }
    $name = 'good-runner-donor-step'
    $channel = "good-runner-$([guid]::NewGuid().ToString('N'))"
    # The donor's token without administrator rights may write to it. cmd opens
    # it as a file, which asks for the append bit a pipe calls CreateNewInstance.
    $security = [IO.Pipes.PipeSecurity]::new()
    $security.AddAccessRule([IO.Pipes.PipeAccessRule]::new($identity.User, [IO.Pipes.PipeAccessRights]'ReadWrite, CreateNewInstance', 'Allow'))
    $in = [IO.Pipes.PipeDirection]::In
    $bytes = [IO.Pipes.PipeTransmissionMode]::Byte
    $options = [IO.Pipes.PipeOptions]::Asynchronous
    # Windows takes an S4U task for some accounts and then never runs it (an
    # Entra ID account, as AzureAD\name is, or a policy against batch logons).
    $signedInInstead = $false
    $pipe = if ($PSVersionTable.PSVersion.Major -le 5) {
        [IO.Pipes.NamedPipeServerStream]::new($channel, $in, 1, $bytes, $options, 65536, 0, $security)
    } else {
        [IO.Pipes.NamedPipeServerStreamAcl]::Create($channel, $in, 1, $bytes, $options, 65536, 0, $security)
    }
    try {
        $connection = $pipe.BeginWaitForConnection($null, $null)
        $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument ('/d /s /c "({0}) > \\.\pipe\{1} 2>&1"' -f $Command, $channel)
        $limited = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType $identity.Logon -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName $name -Action $action -Principal $limited -Settings $settings -Force -ErrorAction Stop | Out-Null
        Start-ScheduledTask -TaskName $name -ErrorAction Stop
        $startBy = [DateTime]::UtcNow.AddSeconds(60)
        $deadline = if ($Minutes) { [DateTime]::UtcNow.AddMinutes($Minutes) } else { [DateTime]::MaxValue }
        $drainBy = $null
        $buffer = [byte[]]::new(4096)
        $chars = [char[]]::new(4097)
        $decoder = [Text.Encoding]::UTF8.GetDecoder()
        $said = [Text.StringBuilder]::new()
        $lines = [Collections.Generic.List[string]]::new()
        $taken = 0
        $read = $null
        $connected = $false
        do {
            Start-Sleep -Milliseconds 200
            $result = (Get-ScheduledTaskInfo -TaskName $name).LastTaskResult
            $running = (Get-ScheduledTask -TaskName $name).State -eq 'Running'
            if (-not $running -and $result -in 267011, 267045 -and [DateTime]::UtcNow -gt $startBy) {
                if ($identity.Logon -eq 'S4U') { $signedInInstead = $true; break }
                throw "Could not run $Command as $($identity.Name). Sign in to Windows as them, then run setup again."
            }
            if ([DateTime]::UtcNow -ge $deadline) { throw "$Command did not finish." }
            $busy = $running -or $result -in 267009, 267011, 267045
            if (-not $connected -and $connection.IsCompleted) {
                $pipe.EndWaitForConnection($connection)
                $connected = $true
                $read = $pipe.ReadAsync($buffer, 0, $buffer.Length)
            }
            while ($read -and $read.IsCompleted) {
                $count = $read.Result
                if ($count -eq 0) { $read = $null; break }
                # Bounded: what is past this is read and dropped.
                if ($said.Length -lt 262144) {
                    [void]$said.Append($chars, 0, $decoder.GetChars($buffer, 0, $count, $chars, 0))
                }
                $read = $pipe.ReadAsync($buffer, 0, $buffer.Length)
            }
            # A process the step left behind can hold the pipe open.
            if (-not $busy -and -not $drainBy) { $drainBy = [DateTime]::UtcNow.AddSeconds(5) }
            $done = -not $busy -and (-not $read -or [DateTime]::UtcNow -ge $drainBy)
            $all = $said.ToString()
            $end = if ($done) { $all.Length } else { $all.LastIndexOf("`n") + 1 }
            if ($end -gt $taken) {
                foreach ($line in ($all.Substring($taken, $end - $taken) -replace "`n\z", '') -split "`n") {
                    # No control characters reach the administrator's window.
                    $line = $line -replace '[\x00-\x08\x0B-\x1F\x7F-\x9F]', ''
                    if ($Quiet) { $lines.Add($line) } else { Write-Host $line }
                }
                $taken = $end
            }
        } while (-not $done)
        # cmd opens the pipe before it runs anything, so a failed task that never
        # opened it did not start at all, as when the logon is refused.
        if ($identity.Logon -eq 'S4U' -and -not $connected -and $result -ne 0) { $signedInInstead = $true }
        if (-not $signedInInstead) {
            $global:LASTEXITCODE = $result
            $lines
        }
    } finally {
        Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
        $pipe.Dispose()
    }
    if ($signedInInstead) {
        # Kept on the donor, so later steps and the agent's own task follow.
        Write-Warning "Windows does not run tasks for $($identity.Name) while signed out. Good Runner will run while they are signed in."
        $identity.Logon = 'Interactive'
        $script:donor = $identity
        Invoke-Donor @PSBoundParameters
    }
}
