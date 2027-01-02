# Runs the Hyper-V driver as a person who is no administrator, through every
# answer a hosted runner can give for real: no rights, rights this sign-in
# does not have yet, rights and no guest, and rights enough to boot a VM. CI only.
$ErrorActionPreference = 'Stop'
foreach ($name in @('GR_HV_STATE', 'RUNNER_TEMP')) {
    if (-not [Environment]::GetEnvironmentVariable($name)) { throw "missing $name" }
}
$off = 'blocked: Linux jobs are off: '
$root = 'C:\gr-account'
$state = "$root\state"
New-Item -ItemType Directory -Force "$root\bin", "$state\hyperv", "$root\empty\hyperv" | Out-Null
Copy-Item -LiteralPath "$env:RUNNER_TEMP\gr-hyperv-canary.exe" -Destination "$root\bin\canary.exe"
Copy-Item -Recurse -LiteralPath "$env:GR_HV_STATE\hyperv\images", "$env:GR_HV_STATE\hyperv\installed" -Destination "$state\hyperv"

$name = 'grdonor'
$password = "Gr1!$([guid]::NewGuid().ToString('N').Substring(0, 20))"
$secret = ConvertTo-SecureString $password -AsPlainText -Force
New-LocalUser -Name $name -Password $secret | Out-Null
Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name
icacls $root /grant "${name}:(OI)(CI)F" /T /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'cannot grant the account its folder' }
$credential = [Management.Automation.PSCredential]::new("$env:COMPUTERNAME\$name", $secret)

$runs = 0
function Start-AsAccount([string[]]$Arguments) {
    $script:runs++
    $log = "$root\run$script:runs"
    # A new process with a password is a new sign-in, with the groups of now.
    $process = Start-Process -FilePath "$root\bin\canary.exe" -ArgumentList $Arguments -Credential $credential -LoadUserProfile `
        -WorkingDirectory $root -RedirectStandardError "$log.err" -RedirectStandardOutput "$log.out" -PassThru
    # Without its handle a process that has ended no longer says how.
    $null = $process.Handle
    [pscustomobject]@{ Process = $process; Log = "$log.err" }
}
function Receive-AsAccount($run) {
    if (-not $run.Process.WaitForExit(300000)) { $run.Process.Kill(); throw "the run did not finish: $(Get-Content -Raw $run.Log)" }
    $said = (Get-Content -Raw -LiteralPath $run.Log)
    Write-Host $said
    if ($run.Process.ExitCode -ne 0) { throw "the run exited $($run.Process.ExitCode)" }
    $said
}
function Assert-Said([string]$said, [string]$expected) {
    if (-not $said.Contains($expected)) { throw "expected: $expected" }
}

Write-Host '--- an account without the rights'
$said = Receive-AsAccount (Start-AsAccount 'account', $state)
Assert-Said $said 'hypervisor=True'
Assert-Said $said 'member=False'
Assert-Said $said "${off}this account is not in Hyper-V Administrators. Run the Good Runner installer again, then sign out and back in."

Write-Host '--- a sign-in older than the rights'
$older = Start-AsAccount 'account', $state, 'wait', "$root\go"
$waited = 0
while (-not (Select-String -LiteralPath $older.Log -SimpleMatch 'signed in' -Quiet -ErrorAction SilentlyContinue)) {
    if ($older.Process.HasExited -or ++$waited -gt 300) { throw 'the waiting run did not start' }
    Start-Sleep -Milliseconds 100
}
Add-LocalGroupMember -SID 'S-1-5-32-578' -Member $name
New-Item -ItemType File "$root\go" | Out-Null
$said = Receive-AsAccount $older
Assert-Said $said 'member=True'
Assert-Said $said "${off}this sign-in does not have its new Hyper-V rights yet. Sign out of Windows and back in, or restart this PC."

Write-Host '--- the rights, and no guest yet'
$said = Receive-AsAccount (Start-AsAccount 'account', "$root\empty")
Assert-Said $said "${off}the Linux guest has not finished downloading."

Write-Host '--- the rights and the guest: boots a VM'
$said = Receive-AsAccount (Start-AsAccount 'account', $state, 'boot')
Assert-Said $said 'offers: linux-x64'
Assert-Said $said 'booted and destroyed a VM'

Write-Host '--- a download that fails, through the real curl and PowerShell'
$said = & "$root\bin\canary.exe" fetch "$root\fetch" 'http://127.0.0.1:9' 2>&1 | Out-String
Write-Host $said
if ($LASTEXITCODE -ne 0) { throw 'the fetch check failed' }
Assert-Said $said 'words: the download server could not be reached (curl 7)'

if ((Get-Service vmms).Status -ne 'Stopped') { throw 'vmms started' }
Remove-LocalGroupMember -SID 'S-1-5-32-578' -Member $name
Remove-LocalUser -Name $name
$global:LASTEXITCODE = 0
