# 入口 A：Tailscale 内网方案

本方案让手机与电脑通过 Tailscale（WireGuard）组成一个私有网络，手机通过 `tailscale serve` 暴露的 HTTPS 地址访问电脑上的自建 Server。**不需要公网 IP、不需要第三方账号，也不经过上游托管服务器。**

> 本文所有 `<尖括号>` 都是占位符，请替换成你自己的值。**不要把你填好的版本发到公开仓库。**

---

## 0. 前置条件

- Windows 10/11
- Docker Desktop（WSL2 后端）已启动
- DSH 桌面端已安装 `ds-harness-remote` 插件
- 手机端已安装 DSH Go
- 一台手机，与电脑登录**同一个 Tailscale 账号**

## 1. 部署自建 Server（Docker）

### 1.1 数据目录：named volume 挂 `/data`

镜像里已经做了两件事：

```dockerfile
ENV DSH_SERVER_DATA_FILE=/data/state.json
RUN mkdir /data && chown node:node /data
```

所以：

- ✅ `-v dsh-remote-data:/data`（named volume），**不要**覆盖 `DSH_SERVER_DATA_FILE`
- ❌ 不要改成 `/app/data/state.json` 再 bind mount——`/app/data` 在镜像里不存在，新建目录属主是 root，会报 `EACCES: /app/data/state.json.tmp`

### 1.2 启动

选一个宿主机端口 `<HOST_PORT>`（示例用 18080；**别用 8080**，容易被本地模型/其它服务占用）。

```powershell
$acct = '<YOUR_EMAIL>'            # 建议邮箱格式
$pass = '<YOUR_PASSWORD_12+>'     # 至少 12 位，建议随机
$port = 18080

docker run -d --name dsh-remote-server --restart unless-stopped `
  -p 127.0.0.1:${port}:8080 `
  -v dsh-remote-data:/data `
  -e "DSH_SERVER_ACCOUNT=$acct" `
  -e "DSH_SERVER_PASSWORD=$pass" `
  -e "DSH_SERVER_PUBLIC_URL=https://<NODE>.<TAILNET>.ts.net" `
  -e "DSH_SERVER_STUN_URLS=stun:stun.miwifi.com:3478,stun:stun.chat.bilibili.com:3478" `
  -e "DSH_SERVER_LOG_LEVEL=info" `
  -e "DSH_SERVER_HELLO_TIMEOUT_MS=15000" `
  -e "DSH_SERVER_HEARTBEAT_INTERVAL_MS=30000" `
  -e "DSH_SERVER_HEARTBEAT_DISCONNECT_MS=120000" `
  ghcr.io/liguobao/ds-harness-remote/server:latest
```

关键参数：

| 参数 | 说明 |
| --- | --- |
| `DSH_SERVER_PASSWORD` | **必须 ≥12 字符**，否则容器无限重启 |
| `DSH_SERVER_PUBLIC_URL` | 必须与客户端实际访问的 origin 完全一致（含协议、不含端口），否则静态资源 403 / 白屏 |
| `DSH_SERVER_STUN_URLS` | 提高 P2P 打洞成功率；国内建议用 `stun.miwifi.com`、`stun.chat.bilibili.com`，**不要用 `stun.l.google.com`** |
| `DSH_SERVER_HELLO_TIMEOUT_MS` | 默认 5000；移动网络高延迟时握手易超时，调到 15000 |
| `DSH_SERVER_HEARTBEAT_*` | 心跳阈值必须 ≥ 2×间隔；移动网络建议 30000 / 120000 |

> 改任何环境变量都要**重建容器**（`docker rm -f` + 重新 `docker run`），`docker restart` 不会重读环境变量。

### 1.3 验证

```powershell
docker inspect --format 'status={{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{end}}' dsh-remote-server
curl.exe -s -o NUL -w "code=%{http_code}`n" --max-time 10 --noproxy "*" http://127.0.0.1:18080/
```

必须是 `healthy` 且 `code=200`。

## 2. Tailscale 登录

```powershell
tailscale up
```

会打印授权链接并在浏览器打开。用浏览器里已登录的身份点一下即可。

> ⚠️ **不要把 `tailscale up` / `tailscale login` 的输出用 `| Select-Object -First N` 之类截断**：管道被截断会杀掉进程，授权失效，状态停在 `NeedsLogin`，看起来像授权页的问题。

记录你的三个标识：

```powershell
tailscale status --json | ConvertFrom-Json |
  Select-Object -ExpandProperty Self | Select-Object DNSName, TailscaleIPs
```

- `<NODE>`：节点名
- `<NODE>.<TAILNET>.ts.net`：tailnet DNS 名
- `100.x.y.z`：tailnet IPv4

把第 1.2 步里的 `DSH_SERVER_PUBLIC_URL` 换成这里的域名（`<NODE>.<TAILNET>.ts.net`）。

## 3. 开启 HTTPS 证书并配置 serve

```powershell
tailscale serve --bg 18080
tailscale serve status
```

首次执行可能提示：

```
Serve is not enabled on your tailnet.
To enable, visit: https://login.tailscale.com/f/serve?node=...
```

打开这个启用页——⚠️ **页面默认勾选了 "Tailscale Funnel (optional)"**（把服务暴露到公网）。**务必先取消勾选**，再点 "Enable HTTPS"（取消后按钮会从 "Enable HTTPS and Funnel" 变成 "Enable HTTPS"）。

成功标志：

```
https://<NODE>.<TAILNET>.ts.net (tailnet only)
|-- / proxy http://127.0.0.1:18080
```

**必须有 `(tailnet only)`**。

验证：

```powershell
curl.exe -s -o NUL -w "code=%{http_code}`n" --max-time 15 --noproxy "*" https://<NODE>.<TAILNET>.ts.net/
curl.exe -s -o NUL -w "tls=%{ssl_verify_result} code=%{http_code}`n" --max-time 15 --noproxy "*" https://<NODE>.<TAILNET>.ts.net/healthz

# WebSocket 必须 101
curl.exe -s -i --max-time 15 --noproxy "*" `
  -H "Connection: Upgrade" -H "Upgrade: websocket" `
  -H "Sec-WebSocket-Version: 13" -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" `
  https://<NODE>.<TAILNET>.ts.net/ws/v1/connect
```

> 首次 HTTPS 请求可能因为证书刚签发而失败一次，重试即可。

## 4. 如果电脑开着系统代理

Clash / FlClash 等软件设置的 Windows「系统代理」会让浏览器把 `*.ts.net` 交给代理去解析——而 `*.ts.net` 只在 tailnet 内可解析，**必然打不开**，现象看起来像服务挂了。

先确认：

```powershell
Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" |
  Select-Object ProxyEnable, ProxyServer, ProxyOverride
```

修复：把 `*.ts.net;100.*` 加进绕过列表：

```powershell
$p = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
$old = (Get-ItemProperty $p).ProxyOverride
Set-Content "$env:TEMP\proxyoverride.bak.txt" $old
Set-ItemProperty $p -Name ProxyOverride -Value ($old.TrimEnd(';') + ';*.ts.net;100.*')

Add-Type -Namespace Win32 -Name Inet -MemberDefinition @'
[DllImport("wininet.dll", SetLastError = true)]
public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
'@
[Win32.Inet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0)   # SETTINGS_CHANGED
[Win32.Inet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0)   # REFRESH
```

> 代理软件重启时可能覆盖这个键。长期可靠的做法是在代理软件里加一条让 `*.ts.net` 与 `100.64.0.0/10` 直连（DIRECT）的规则。

## 5. Host 侧：配置 DSH 插件

### 5.1 安装

用 DSH 的插件管理安装 `ds-harness-remote`（当前版本见仓库 README）。

安装后 DSH 左侧栏底部应出现 **Remote** 入口。

### 5.2 改 serverUrl：用面板铅笔图标

1. 打开 DSH 桌面端 → 左侧栏 **Remote**
2. 面板底部「授权服务域名」右侧有**铅笔图标** → 填入 `https://<NODE>.<TAILNET>.ts.net` → 保存

> ⚠️ **不要只靠在 `cordis.patch.yml` 里手写 `- id: ds-harness-remote` 追加来改 serverUrl**：不同 DSH 版本里 profile patch 层与插件包自带 `insert` 的求值顺序不同，手写覆盖可能完全不生效（实测在某个 DSH 桌面版本上不生效）。面板保存会把完整配置写回 profile 的 patch 文件，这是可靠路径。

验证：

```powershell
Select-String -Path "$env:DSH_HOME\profiles\desktop\cordis.patch.yml" -Pattern "serverUrl"
```

### 5.3 登录

在 Remote 面板：

- 确认「授权服务域名」是新地址
- 切到 **账号密码** 页（自建 Server 只有账号密码，没有第三方 OAuth/扫码，这是单账号最小实现的正常表现）
- 填第 1.2 步的账号密码 → 登录

> ⚠️ **中文输入法会把邮箱/密码吃坏**（例如 `you@前期。`）。把输入法切到英文，或用剪贴板粘贴。

成功标志：

```powershell
docker logs dsh-remote-server --tail 20
# 应出现 role=host 的 ws_hello_authenticated
```

## 6. 手机端

1. 手机安装 Tailscale，登录**同一个账号**，保持开启
2. 打开 DSH Go → 远程主机 → 如已有旧账号，先**退出**
3. 在「自建服务器」弹窗里填：

   | 字段 | 值 |
   | --- | --- |
   | 服务器地址 | `https://<NODE>.<TAILNET>.ts.net` |
   | 邮箱 | `<YOUR_EMAIL>` |
   | 密码 | `<YOUR_PASSWORD>` |

4. 点 **登录** → 主机列表出现电脑 → 点进去

> 手机 App 一次只能存一个自建服务器地址，换地址就在这个弹窗里改。

## 7. 验证整条链路

```powershell
# 服务端认证记录：应有 role=host 和 role=client 两条 ws_hello_authenticated
docker logs dsh-remote-server --tail 40

# 设备表（只读）
docker exec dsh-remote-server node -e "const s=require('/data/state.json');for(const[k,v]of Object.entries(s.devices||{}))console.log(k, v.descriptor&&v.descriptor.role, 'revoked='+v.revoked)"
```

手机端：主机列表能看到电脑、能进入工作区、能开会话即成功。

### 传输路径说明

手机进入主机后客户端会显示当前路径：`LAN / P2P / TURN / Relay`。

- `P2P` 最好（直连，不经过服务器）
- `Relay` 是经服务器的加密中继，能用但慢

**移动网络下**：不是「打不通就永久失败」。客户端会先连上（走中继），后台持续重试打洞，成功后会无缝切到 P2P（实测 5G 上等待几十秒到几分钟，从 440ms 切到 87ms 直连）。所以**别急着判定连不上，等 1~2 分钟**，并让 DSH Go 保持在前台。

## 8. 排错表

| 现象 | 原因 / 处理 |
| --- | --- |
| 容器 `Restarting (1)`，`at least 12 characters` | 密码不足 12 位 |
| 容器 `Restarting (1)`，`EACCES: /app/data/state.json.tmp` | 覆盖了 `DSH_SERVER_DATA_FILE` 到 `/app/data`；改回 `/data` + named volume |
| 浏览器打不开 `https://<NODE>.<TAILNET>.ts.net` | 系统代理没绕过 `*.ts.net`（`curl --noproxy "*"` 能通、浏览器不通即是） |
| 页面能开但 JS/CSS 403、白屏 | `DSH_SERVER_PUBLIC_URL` 与实际 origin 不一致；改完必须**重建容器** |
| `tailscale serve` 报证书错误 / `Serve is not enabled` | tailnet 未开启 HTTPS Certificates；去启用页开（**先取消 Funnel 勾选**） |
| 首次 HTTPS 请求 `code=000` | 证书刚签发，重试即可 |
| Remote 入口不出现 / Host 不上线 | 插件与 DSH 版本不兼容；升级插件 |
| 登录成功但主机列表空 | 电脑端 Remote 面板没登录，或 Host 掉线；看服务端日志有无 `role=host` |
| 手机保存地址时报「无法访问」 | 手机 Tailscale 没连；或 `DSH_SERVER_PUBLIC_URL` 与访问域名不一致 |
| 手机能看到主机但连不上 | Host 未上线；或客户端降级成 Relay only |
| 手机在 5G 上连不上、Wi-Fi 上正常 | 移动网络 CGNAT 严格；见「传输路径说明」与 README 的实测数据 |
| 重启电脑后连不上 | Docker Desktop 没开机自启；容器或 serve 掉了 |

## 9. 日常运维

```powershell
# 状态
docker ps --filter name=dsh-remote-server
tailscale serve status

# 重启（设备不用重新登录）
docker restart dsh-remote-server

# 日志
docker logs dsh-remote-server --tail 40

# 备份设备与账号表
docker run --rm -v dsh-remote-data:/data alpine cat /data/state.json > .\dsh_remote_state_backup.json

# 改密码 / 改账号：删 state 后重建容器（所有设备需重新登录）
docker run --rm -v dsh-remote-data:/data alpine rm -f /data/state.json
docker rm -f dsh-remote-server
# 再按 1.2 重新 docker run
```

## 10. 回滚

```powershell
tailscale serve --https=443 off
docker stop dsh-remote-server
# DSH 面板把授权服务域名改回默认，重新登录
```
