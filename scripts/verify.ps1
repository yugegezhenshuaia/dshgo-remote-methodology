# verify.ps1 - one-command health check for the DSH Remote self-hosted stack.
#
# Usage:
#   .\verify.ps1 -TailnetUrl https://<NODE>.<TAILNET>.ts.net
#   .\verify.ps1 -Domain https://<YOUR_DOMAIN>
#
# Exit code 0 = all checks passed; non-zero = something failed.

param(
    [string]$ContainerName = 'dsh-remote-server',
    [int]$HostPort = 18080,
    [string]$TailnetUrl = '',
    [string]$Domain = ''
)

$ErrorActionPreference = 'Continue'
$results = @()

function Add-Result([string]$Name, [bool]$Ok, [string]$Detail = '') {
    $script:results += [PSCustomObject]@{ Check = $Name; Ok = $Ok; Detail = $Detail }
    $mark = if ($Ok) { '[ OK ]' } else { '[FAIL]' }
    Write-Host ("  {0} {1}  {2}" -f $mark, $Name, $Detail)
}

Write-Host "== Docker =="
$engine = (docker version --format '{{.Server.Version}}' 2>$null)
Add-Result 'docker engine' ([bool]$engine) $(if ($engine) { "server $engine" } else { 'not responding' })
if (-not $engine) { $results | Format-Table -AutoSize | Out-String | Write-Host; exit 1 }

Write-Host "`n== Container =="
$st = (docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}no-healthcheck{{end}}' $ContainerName 2>$null)
Add-Result 'container status' ($st -like 'running healthy*') $st

$code = (curl.exe -s -o NUL -w '%{http_code}' --max-time 10 --noproxy '*' "http://127.0.0.1:$HostPort/healthz" 2>$null)
Add-Result "loopback :$HostPort" ($code -eq '200') "healthz=$code"

function Test-Https([string]$Label, [string]$BaseUrl) {
    if (-not $BaseUrl) { return }
    $u = $BaseUrl.TrimEnd('/')
    $c = (curl.exe -s -o NUL -w '%{http_code}' --max-time 20 --noproxy '*' "$u/healthz" 2>$null)
    Add-Result "$Label healthz" ($c -eq '200') $c

    $ws = (curl.exe -s -o NUL -w '%{http_code}' --max-time 12 --noproxy '*' `
        -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' `
        -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' "$u/ws/v1/connect" 2>$null)
    Add-Result "$Label websocket" ($ws -eq '101') "upgrade=$ws"
}

Write-Host "`n== Entry A: tailnet =="
if ($TailnetUrl) { Test-Https 'tailnet' $TailnetUrl } else { Write-Host '  (skipped, pass -TailnetUrl to enable)' }

Write-Host "`n== Entry B: Cloudflare Tunnel =="
if ($Domain) {
    Test-Https 'tunnel' $Domain
    $cf = Get-Process cloudflared -ErrorAction SilentlyContinue
    Add-Result 'cloudflared process' ([bool]$cf) $(if ($cf) { "pid=$($cf[0].Id)" } else { 'not running' })
} else {
    Write-Host '  (skipped, pass -Domain to enable)'
}

Write-Host "`n== Host plugin =="
$log = (docker logs --tail 200 $ContainerName 2>&1 | Out-String)
$hostHello = $log -match '"role":"host"'
$clientHello = $log -match '"role":"client"'
Add-Result 'host authenticated (recent)' $hostHello $(if ($hostHello) { 'role=host seen' } else { 'no role=host in last 200 log lines' })
Add-Result 'client authenticated (recent)' $clientHello $(if ($clientHello) { 'role=client seen' } else { 'no role=client in last 200 log lines' })

Write-Host "`n== Summary =="
$results | Format-Table -AutoSize
$failed = ($results | Where-Object { -not $_.Ok }).Count
if ($failed -eq 0) { Write-Host "All checks passed."; exit 0 } else { Write-Host "$failed check(s) failed."; exit 1 }
