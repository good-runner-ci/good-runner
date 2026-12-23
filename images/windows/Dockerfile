# escape=`
# Windows job image for the Hyper-V isolated sandbox. The same engine as Linux,
# plus what a windows job expects: PowerShell 7, Git with bash, and Node.
FROM mcr.microsoft.com/windows/servercore:ltsc2022
SHELL ["powershell", "-NoProfile", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]

RUN function Get-Pinned($url, $sha, $out) { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $out; if ((Get-FileHash $out -Algorithm SHA256).Hash -ne $sha) { throw ('digest mismatch for ' + $url) } }; `
    Get-Pinned 'https://nodejs.org/dist/v24.14.1/node-v24.14.1-win-x64.zip' '6e50ce5498c0cebc20fd39ab3ff5df836ed2f8a31aa093cecad8497cff126d70' C:\node.zip; `
    Expand-Archive C:\node.zip C:\; Rename-Item C:\node-v24.14.1-win-x64 C:\node; `
    Get-Pinned 'https://github.com/PowerShell/PowerShell/releases/download/v7.4.22/PowerShell-7.4.22-win-x64.zip' '5f89f51860a1a3b07937945663afd7cbd44387361ff9985f5758939cb9bd6359' C:\pwsh.zip; `
    Expand-Archive C:\pwsh.zip C:\pwsh; `
    Get-Pinned 'https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/PortableGit-2.56.1.2-64-bit.7z.exe' '61c3b2828a05e801c8b0f70abfd6df3d8af8c25dfd117d96aadb28f6f326f391' C:\git.exe; `
    Start-Process -Wait C:\git.exe -ArgumentList '-y', '-oC:\Git'; `
    Remove-Item C:\node.zip, C:\pwsh.zip, C:\git.exe; `
    [Environment]::SetEnvironmentVariable('Path', 'C:\pwsh;C:\node;C:\Git\cmd;C:\Git\bin;' + [Environment]::GetEnvironmentVariable('Path', 'Machine'), 'Machine')

# A container fetches root certificates on demand, which the engine's own TLS does
# not trigger, so install Microsoft's current set now while the build has network.
RUN certutil -generateSSTFromWU C:\roots.sst; if ($LASTEXITCODE) { throw 'cannot fetch roots' }; `
    certutil -addstore -f Root C:\roots.sst | Out-Null; if ($LASTEXITCODE) { throw 'cannot add roots' }; `
    Remove-Item C:\roots.sst
# Schannel cannot check revocation with no network card: Windows reports the server
# offline without trying. Use OpenSSL for git, as the Linux image does, and tell the
# system curl.exe to skip the check it cannot perform.
RUN git config --system http.sslBackend openssl; if ($LASTEXITCODE) { throw 'cannot configure git' }; `
    New-Item -ItemType Directory C:\gr\etc | Out-Null; Set-Content -Path C:\gr\etc\.curlrc -Value 'ssl-no-revoke'; `
    [Environment]::SetEnvironmentVariable('CURL_HOME', 'C:\gr\etc', 'Machine')

COPY .build/ C:/gr/
