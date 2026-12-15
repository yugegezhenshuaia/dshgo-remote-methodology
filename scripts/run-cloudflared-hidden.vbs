' run-cloudflared-hidden.vbs - start the Cloudflare Tunnel with no console window.
'
' Keep this file ASCII-only. Adjust the three variables below.
' The two flags are required when the traffic goes through a proxy TUN:
'   --edge-ip-version 4  : FlClash/TUN often runs with ipv6:false, IPv6 bypasses the proxy
'   --protocol http2     : QUIC/UDP does not match PROCESS-NAME rules reliably

Dim shell, exe, cfg, tunnel
Set shell = CreateObject("WScript.Shell")
exe = "D:\tools\cloudflared\cloudflared.exe"
cfg = "D:\tools\cloudflared\config.yml"
tunnel = "dsh-remote"

If Not CreateObject("Scripting.FileSystemObject").FileExists(exe) Then WScript.Quit 1

shell.Run """" & exe & """ --config """ & cfg & """ --edge-ip-version 4 --protocol http2 tunnel run " & tunnel, 0, False
