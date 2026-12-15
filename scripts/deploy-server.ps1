# deploy-server.ps1 - create the self-hosted DSH Remote Server container.
#
# Usage:
#   .\deploy-server.ps1 -Email you@example.com -PublicUrl https://<NODE>.<TAILNET>.ts.net
#   .\deploy-server.ps1 -Email you@example.com -Password 'a-long-password' -HostPort 18080 -PublicUrl https://example.com
#
# Notes:
#   - If -Password is omitted, a random 20-char password is generated and printed ONCE.
#   - DSH_SERVER_PASSWORD must be >= 12 characters or the container will restart forever.
#   - DSH_SERVER_PUBLIC_URL must exactly match the origin clients use (scheme + host, no port).

param(
    [Parameter(Mandatory = $true)][string]$Email,
    [string]$Password = '',
    [int]$HostPort = 18080,
    [Parameter(Mandatory = $true)][string]$PublicUrl,
    [string]$ContainerName = 'dsh-remote-server',
    [string]$VolumeName = 'dsh-remote-data',
    [string]$Image = 'ghcr.io/liguobao/ds-harness-remote/server:latest',
    [string]$StunUrls = 'stun:stun.miwifi.com:3478,stun:stun.chat.bilibili.com:3478'
)

$ErrorActionPreference = 'Stop'

if (-not (docker version --format '{{.Server.Version}}' 2>$null)) {
    throw 'Docker engine is not responding. Start Docker Desktop first.'
}

if (-not $Password) {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
    $bytes = New-Object byte[] 20
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $Password = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}
if ($Password.Length -lt 12) { throw 'Password must be at least 12 characters.' }
if ($PublicUrl -notmatch '^https?://[^/]+$') { throw 'PublicUrl must look like https://host (no trailing slash, no path).' }

$existing = docker ps -a --filter "name=^/$ContainerName$" -q 2>$null
if ($existing) {
    throw "Container '$ContainerName' already exists. Remove it first (docker rm -f $ContainerName) if you really want to recreate it."
}

docker pull $Image
$runArgs = @(
    'run', '-d', '--name', $ContainerName, '--restart', 'unless-stopped',
    '-p', "127.0.0.1:${HostPort}:8080",
    '-v', "${VolumeName}:/data",
    '-e', "DSH_SERVER_ACCOUNT=$Email",
    '-e', "DSH_SERVER_PASSWORD=$Password",
    '-e', "DSH_SERVER_PUBLIC_URL=$PublicUrl",
    '-e', "DSH_SERVER_STUN_URLS=$StunUrls",
    '-e', 'DSH_SERVER_LOG_LEVEL=info',
    '-e', 'DSH_SERVER_HELLO_TIMEOUT_MS=15000',
    '-e', 'DSH_SERVER_HEARTBEAT_INTERVAL_MS=30000',
    '-e', 'DSH_SERVER_HEARTBEAT_DISCONNECT_MS=120000',
    $Image
)
& docker @runArgs | Out-Null

Start-Sleep -Seconds 10
$st = (docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' $ContainerName 2>$null)
Write-Host "Container: $st"
Write-Host "Account:  $Email"
Write-Host "Password: $Password"
Write-Host "Origin:   $PublicUrl"
Write-Host ''
Write-Host 'Next: configure the DSH plugin Remote panel (server URL + login), then the phone app.'
