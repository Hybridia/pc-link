$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
$dir = "$env:LOCALAPPDATA\PCLink"
New-Item -ItemType Directory -Force $dir | Out-Null
$file = "$dir\mac.json"
$conn = $env:SSH_CONNECTION -split ' '
$route = if ($conn[2] -like '100.*') { 'Tailscale' } else { 'Home network' }
$since = [DateTimeOffset]::Now.ToUnixTimeSeconds()
$last = 0
$next = 0
$port = [int]$conn[1]
while ($true) {
    $now = [DateTimeOffset]::Now.ToUnixTimeSeconds()
    $tcp = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpConnections()
    # Windows does not end this script when the Mac goes away, so stop once its connection is gone.
    if (-not ($tcp | Where-Object { $_.LocalEndPoint.Port -eq 22 -and $_.RemoteEndPoint.Port -eq $port -and $_.State -eq 'Established' })) { break }
    $open = @($tcp | Where-Object { $_.LocalEndPoint.Port -eq 22 -and $_.State -eq 'Established' }).Count
    # One of these is this status connection; any other is a command or a file copy.
    $busy = $open -gt 1
    if ($busy) { $last = $now }
    if ($now -ge $next) {
        $next = $now + 2
        $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } |
            ForEach-Object { @{ name = $_.Name.Substring(0, 2); freeGB = [math]::Round($_.AvailableFreeSpace / 1GB) } })
        $json = @{ host = $env:COMPUTERNAME; route = $route; address = $conn[2]; since = $since; now = $now
                   last = $last; busy = $busy; drives = $drives } | ConvertTo-Json -Compress -Depth 4
        try { [IO.File]::WriteAllText($file, $json) } catch { }
        [Console]::Out.WriteLine($json)
        [Console]::Out.Flush()
    }
    Start-Sleep -Milliseconds 500
}
[Environment]::Exit(0)
