# Builds the PC Link tray app, adds it to the Start menu, and starts it now and at login.
# Run in a normal PowerShell window. Needs the .NET 8 SDK or newer.
$ErrorActionPreference = 'Stop'
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'Install the .NET 8 SDK first: https://dotnet.microsoft.com/download' }
$out = "$env:LOCALAPPDATA\Programs\PCLink"
$exe = "$out\PCLink.exe"
Get-Process PCLink -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force
Start-Sleep -Seconds 1
dotnet publish "$PSScriptRoot\PCLink.csproj" -c Release -o $out --nologo
if ($LASTEXITCODE -ne 0) { throw 'The build failed.' }
$link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'PC Link.lnk'))
$link.TargetPath = $exe
$link.WorkingDirectory = $out
$link.Save()
Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name PCLink -Value "`"$exe`""
Start-Process $exe
Write-Host 'PC Link is running. Look for the coloured dot next to the clock.' -ForegroundColor Green
