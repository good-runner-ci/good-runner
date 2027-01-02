# Hosted Windows runner only, once setup or the updater has made its grant: a
# member of docker-users who is no administrator starts the stopped service, and
# can neither stop, reconfigure nor delete it; somebody outside the group cannot
# start it at all. -Unstartable is for a service registered with a program that
# is no service: Windows lets the member ask, and the start then fails.
param([string]$Service = 'docker', [switch]$Unstartable)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This stops Docker and adds accounts; it runs only on a hosted runner.' }

$sc = "$env:SystemRoot\System32\sc.exe"
$shell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$logs = Join-Path $env:RUNNER_TEMP ('gr-docker-start-' + [guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $logs | Out-Null

function New-Account([string]$name) {
    $secret = ConvertTo-SecureString "Gr1!$([guid]::NewGuid().ToString('N').Substring(0, 20))" -AsPlainText -Force
    New-LocalUser -Name $name -Password $secret | Out-Null
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name
    [Management.Automation.PSCredential]::new("$env:COMPUTERNAME\$name", $secret)
}
# The exit code of $script in Windows PowerShell as that account, in a new sign-in.
function Invoke-As($credential, [string]$script) {
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes("`$env:PSModulePath = `"`$env:SystemRoot\System32\WindowsPowerShell\v1.0\Modules`"; $script"))
    $log = Join-Path $logs ([guid]::NewGuid().ToString('N'))
    $process = Start-Process -FilePath $shell -ArgumentList '-NoProfile', '-NonInteractive', '-EncodedCommand', $encoded -Credential $credential -LoadUserProfile `
        -WorkingDirectory $env:SystemRoot -RedirectStandardOutput "$log.out" -RedirectStandardError "$log.err" -PassThru
    $null = $process.Handle
    if (-not $process.WaitForExit(180000)) { $process.Kill(); throw "did not finish: $script" }
    Write-Host "$($credential.UserName)> $script => $($process.ExitCode)"
    Get-Content -LiteralPath "$log.out", "$log.err" -ErrorAction SilentlyContinue | Where-Object { $_ -notmatch '^#< CLIXML|^<Objs' } | Out-Host
    $process.ExitCode
}
function Assert-Exit([int]$expected, $credential, [string]$script) {
    $code = Invoke-As $credential $script
    if ($code -ne $expected) { throw "$script exited $code, not $expected." }
}
function Get-Status { (Get-Service -Name $Service -ErrorAction SilentlyContinue).Status }

$member = New-Account 'grstart'
Add-LocalGroupMember -Group docker-users -Member 'grstart'
$outsider = New-Account 'grnot'
try {
    $group = (Get-LocalGroup -Name docker-users).SID.Value
    if (-not "$(& $sc sdshow $Service)".Contains("(A;;LCRP;;;$group)")) { throw "docker-users has no start grant on ${Service}: $(& $sc sdshow $Service)" }
    if ((Get-Status) -ne 'Stopped') {
        Stop-Service -Name $Service -Force
        (Get-Service -Name $Service).WaitForStatus('Stopped', '00:02:00')
    }
    # 5 is access denied.
    Assert-Exit 5 $outsider "& sc.exe start $Service; exit `$LASTEXITCODE"
    if ((Get-Status) -ne 'Stopped') { throw "Somebody outside docker-users started $Service." }
    if ($Unstartable) {
        $code = Invoke-As $member "& sc.exe start $Service; exit `$LASTEXITCODE"
        if ($code -in 0, 5) { throw "Starting $Service as a member exited $code, not a failure to start." }
    } else {
        Assert-Exit 0 $member "Start-Service -Name $Service -ErrorAction Stop; (Get-Service -Name $Service).WaitForStatus('Running', '00:02:00'); exit 0"
        if ((Get-Status) -ne 'Running') { throw "$Service is not running." }
    }
    Assert-Exit 5 $member "& sc.exe stop $Service; exit `$LASTEXITCODE"
    Assert-Exit 5 $member "& sc.exe config $Service start= disabled; exit `$LASTEXITCODE"
    Assert-Exit 5 $member "& sc.exe sdset $Service 'D:(A;;GA;;;WD)'; exit `$LASTEXITCODE"
    Assert-Exit 5 $member "& sc.exe delete $Service; exit `$LASTEXITCODE"
    if (-not $Unstartable -and (Get-Status) -ne 'Running') { throw "$Service did not stay running." }
    Write-Host "A docker-users member may start $Service, and can neither stop nor change it."
} finally {
    if (-not $Unstartable -and (Get-Status) -eq 'Stopped') { Start-Service -Name $Service }
    # Out of the group first: a deleted member stays in it as a bare SID.
    Remove-LocalGroupMember -Group docker-users -Member 'grstart' -ErrorAction SilentlyContinue
    Remove-LocalUser -Name 'grstart', 'grnot' -ErrorAction SilentlyContinue
}
$global:LASTEXITCODE = 0
