# Lets your Mac connect to this PC over SSH with its key. Run in PowerShell as administrator.
# It installs OpenSSH Server, allows the Mac's key, turns password login over SSH off,
# and opens port 22 only to your home network (and to your Mac's Tailscale address, if given).
param([string]$MacKey, [string]$MacTailscaleIP)
$ErrorActionPreference = 'Stop'

$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Open PowerShell with "Run as administrator" and try again.' }
if (-not $MacKey) { $MacKey = Read-Host 'Paste the ssh-ed25519 line from mac/setup.sh' }
$MacKey = $MacKey.Trim()
if ($MacKey -notmatch '^ssh-ed25519 [A-Za-z0-9+/=]+( .*)?$') { throw 'That is not an ssh-ed25519 public key.' }
if (-not $PSBoundParameters.ContainsKey('MacTailscaleIP')) { $MacTailscaleIP = Read-Host "Your Mac's Tailscale address (100.x.y.z, or press Enter to skip)" }
if ($MacTailscaleIP -and $MacTailscaleIP -notmatch '^100(\.\d{1,3}){3}$') { throw 'That is not a Tailscale IPv4 address.' }

Write-Host '1/4 OpenSSH Server (installing can take a few minutes)...'
if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
    Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' | Out-Null
}
Start-Service sshd
Set-Service sshd -StartupType Automatic

Write-Host "2/4 Allowing the Mac's key, turning password login over SSH off..."
$dir = Join-Path $env:ProgramData 'ssh'
$keys = Join-Path $dir 'administrators_authorized_keys'
$old = @(Get-Content $keys -ErrorAction SilentlyContinue | Where-Object { $_ -and $_ -ne $MacKey })
Set-Content -Path $keys -Value ($old + $MacKey) -Encoding ascii
icacls.exe $keys /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
$config = Join-Path $dir 'sshd_config'
for ($i = 0; $i -lt 20 -and -not (Test-Path $config); $i++) { Start-Sleep -Milliseconds 500 }
if (-not (Test-Path "$config.before-pclink")) { Copy-Item $config "$config.before-pclink" }
$kept = Get-Content $config | Where-Object { $_ -notmatch '^\s*#?\s*(PasswordAuthentication|KbdInteractiveAuthentication)\s' }
Set-Content -Path $config -Value (@('PasswordAuthentication no', 'KbdInteractiveAuthentication no') + $kept) -Encoding ascii

Write-Host '3/4 Firewall...'
$rules = @(Get-NetFirewallRule -Direction Inbound | Where-Object { $_.Name -like '*OpenSSH*' -or $_.DisplayName -like '*OpenSSH*' })
if ($rules.Count -eq 0) {
    $rules = @(New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22)
}
foreach ($r in $rules) { Set-NetFirewallRule -Name $r.Name -Enabled True -Profile Any -RemoteAddress LocalSubnet }
if ($MacTailscaleIP) {
    Get-NetFirewallRule -Name 'PC-Link-SSH-Tailscale' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -Name 'PC-Link-SSH-Tailscale' -DisplayName 'PC Link: SSH from Mac via Tailscale' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Profile Any -RemoteAddress $MacTailscaleIP | Out-Null
}

Write-Host '4/4 Using PowerShell for remote commands...'
if (-not (Test-Path 'HKLM:\SOFTWARE\OpenSSH')) { New-Item -Path 'HKLM:\SOFTWARE\OpenSSH' | Out-Null }
New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -PropertyType String -Force -Value "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" | Out-Null
Restart-Service sshd

Write-Host "`nDone. mac/setup.sh asks for these:" -ForegroundColor Green
Write-Host "User name: $env:USERNAME"
Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | ForEach-Object { Write-Host "Home address: $($_.IPv4Address.IPAddress) ($($_.InterfaceAlias))" }
Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias 'Tailscale*' -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "Tailscale address: $($_.IPAddress)" }
