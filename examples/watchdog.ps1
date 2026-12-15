# DSH Remote watchdog - optional self-healing helper for Windows.
#
# Keeps four things alive:
#   1. Docker engine (starts Docker Desktop if it is not running)
#   2. the dsh-remote-server container
#   3. `tailscale serve` proxy on the host port
#   4. cloudflared tunnel process (optional)
#
# How to use:
#   - Edit the Configuration block below.
#   - Run it manually once to check: powershell -ExecutionPolicy Bypass -File watchdog.ps1
#   - Register it as a scheduled task every 5 minutes, started through wscript.exe + a
#     hidden .vbs launcher so no console window flashes.
#
# IMPORTANT: keep this file ASCII-only (or save as UTF-8 WITH BOM). Windows PowerShell 5.1
# reads BOM-less UTF-8 as the system ANSI code page; non-ASCII comments can swallow line
# breaks and silently break the script.

# ---------------- Configuration ----------------
$ContainerName   = 'dsh-remote-server'
$DataVolume      = 'dsh-remote-data'
$HostPort        = 18080
$TailscaleNeeded = $true          # set $false if you only use Cloudflare Tunnel
$CloudflaredExe  = ''             # e.g. 'D:\tools\cloudflared\cloudflared.exe' (empty = skip)
$CloudflaredCfg  = ''             # e.g. 'D:\tools\cloudflared\config.yml'
$TunnelName      = 'dsh-remote'
$DockerDesktop   = 'C:\Program Files\Docker\Docker\Docker Desktop.exe'
$LogFile         = Join-Path $PSScriptRoot 'watchdog.log'
# -----------------------------------------------

function Write-Log([string]$Message) {
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
    if ((Get-Item $LogFile -ErrorAction SilentlyContinue).Length -gt 1MB) {
        Move-Item $LogFile "$LogFile.old" -Force -ErrorAction SilentlyContinue
    }
}

# 1. Docker engine
$engine = (docker version --format '{{.Server.Version}}' 2>$null)
if (-not $engine) {
    Write-Log 'engine down -> starting Docker Desktop'
    if (Test-Path $DockerDesktop) { Start-Process $DockerDesktop -ErrorAction SilentlyContinue }
    for ($i = 0; $i -lt 36; $i++) {
        Start-Sleep -Seconds 5
        $engine = (docker version --format '{{.Server.Version}}' 2>$null)
        if ($engine) { break }
    }
    if (-not $engine) { Write-Log 'engine STILL down after 180s -> abort'; exit 1 }
    Write-Log "engine recovered $engine"
}

# 2. Container
$running = (docker ps --filter "name=$ContainerName" --filter 'status=running' -q 2>$null)
if (-not $running) {
    if (docker ps -a --filter "name=$ContainerName" -q 2>$null) {
        Write-Log 'container not running -> docker start'
        docker start $ContainerName 2>&1 | Out-Null
        Start-Sleep -Seconds 12
        if (docker ps --filter "name=$ContainerName" --filter 'status=running' -q 2>$null) {
            Write-Log 'container started'
        } else {
            Write-Log 'container start FAILED'
        }
    } else {
        Write-Log "container MISSING (volume $DataVolume may still hold state; recreate it manually)"
    }
}

# 3. tailscale serve (check by host port, not by public URL)
if ($TailscaleNeeded) {
    $needle = "127.0.0.1:$HostPort"
    $serve = (tailscale serve status 2>&1 | Out-String)
    if ($serve -notmatch [regex]::Escape($needle)) {
        Write-Log "serve missing for $needle -> tailscale serve --bg $HostPort"
        tailscale serve --bg $HostPort 2>&1 | Out-Null
    }
}

# 4. cloudflared (optional)
if ($CloudflaredExe -and $CloudflaredCfg -and (Test-Path $CloudflaredExe)) {
    if (-not (Get-Process cloudflared -ErrorAction SilentlyContinue)) {
        Write-Log 'cloudflared not running -> starting tunnel'
        $args = @('--config', $CloudflaredCfg, '--edge-ip-version', '4', '--protocol', 'http2', 'tunnel', 'run', $TunnelName)
        Start-Process -FilePath $CloudflaredExe -ArgumentList $args -WindowStyle Hidden
    }
}

# 5. Hourly heartbeat when everything is healthy
$last = Get-Content $LogFile -Tail 1 -ErrorAction SilentlyContinue
$needBeat = $true
if ($last -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}') {
    $ts = [datetime]::ParseExact($Matches[0], 'yyyy-MM-dd HH:mm:ss', $null)
    if (((Get-Date) - $ts).TotalMinutes -lt 60) { $needBeat = $false }
}
if ($needBeat) { Write-Log 'ok' }
