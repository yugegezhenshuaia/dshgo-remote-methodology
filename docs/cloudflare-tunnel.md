# 入口 B：Cloudflare Tunnel 公网方案

Tailscale 入口的局限：手机必须装并常开 Tailscale，且国内到公共 DERP 中继很慢。Cloudflare Tunnel 给自建 Server 加一个**普通公网 HTTPS 入口**，手机不装 Tailscale 也能连；而且如果两端能 P2P 打洞成功，业务数据直连，不经过 Cloudflare。

> 本文所有 `<尖括号>` 都是占位符，请替换成你自己的值。**不要把你填好的版本、隧道凭据发到公开仓库。**

---

## 1. 架构

```text
手机 DSH Go ──HTTPS──> <DOMAIN>（Cloudflare 边缘）
                              │
                              └──出站隧道──> cloudflared ──> 127.0.0.1:<HOST_PORT>
                                                            （自建 Server 容器）
```

隧道是**出站连接**：不需要公网 IP、不需要路由器开入站端口、不需要端口转发。

> 隧道只承载信令与（必要时）中继；如果手机和电脑 P2P 打洞成功，业务数据是直连的。

## 2. 前置条件

| 项 | 要求 |
| --- | --- |
| 域名 | 任意注册商购买，**NS 指向 Cloudflare**（免费版即可，不需要付费 Zero Trust 套餐） |
| Cloudflare 账号 | 免费账号 |
| cloudflared | 已安装 |
| Server 容器 | 已按 README 第 6 节或 `docs/tailscale.md` 跑在 `127.0.0.1:<HOST_PORT>` |
| 网络环境 | 国内网络下**电脑与手机两端都需要挂代理**才有好速度，原因见第 5、8 节 |

## 3. 安装与创建隧道

```powershell
winget install --id Cloudflare.cloudflared -e --accept-source-agreements --accept-package-agreements
```

用命令行创建（**不要走 Zero Trust 的网页向导**——那个流程要先选套餐，中途关页面就得重来）：

```powershell
cloudflared tunnel login                 # 浏览器里选你的域名 → 点 Authorize
cloudflared tunnel create dsh-remote     # 记下输出的隧道 ID
cloudflared tunnel route dns dsh-remote <DOMAIN>
```

- `login` 会在 `%USERPROFILE%\.cloudflared\cert.pem` 写入授权
- `create` 会在同目录生成 `<TUNNEL_ID>.json` 凭据文件（**这是密钥，不要外传**）
- `route dns` 会自动创建一条指向 `TUNNEL_ID.cfargotunnel.com` 的 CNAME，并开启代理

建议把程序和凭据放到非系统盘（例如 `D:\tools\cloudflared\`），并在配置里写绝对路径。

## 4. 配置文件

`D:\tools\cloudflared\config.yml`：

```yaml
tunnel: <TUNNEL_ID>
credentials-file: D:\tools\cloudflared\<TUNNEL_ID>.json

no-autoupdate: true
loglevel: info

ingress:
  - hostname: <DOMAIN>
    service: http://127.0.0.1:<HOST_PORT>
  - service: http_status:404        # 未匹配一律 404，避免隧道变成开放代理
```

## 5. 启动：这两个参数必须带

```powershell
cloudflared --config D:\tools\cloudflared\config.yml `
            --edge-ip-version 4 `
            --protocol http2 `
            tunnel run dsh-remote
```

| 参数 | 为什么必须带 |
| --- | --- |
| `--edge-ip-version 4` | 代理软件的 TUN 常常是 `ipv6: false`，**IPv6 流量完全绕过代理**。不带这个参数时 cloudflared 会优先走 IPv6 直连出去，落到很远的边缘（实测落到洛杉矶：200ms + 丢包） |
| `--protocol http2` | 默认走 QUIC（UDP 7844）。mihomo / Clash 系代理的 `PROCESS-NAME` 规则**对 UDP 流基本不生效**，UDP 隧道同样会绕过代理。换成 TCP/443 才能被规则接管 |

**这两个参数缺任何一个，代理规则都白配。**

> 另一个坑：用 Python/Node 之类跨平台工具启动时，注意 Windows 上没有 `nohup`，用 `Start-Process` 或计划任务保持后台运行。

## 6. 代理规则（让 Cloudflare 分配香港边缘）

在代理配置 profile 的 `rules:` **下面紧挨着的第一行**插入（`HK` 换成你自己的香港分组名）：

```yaml
- PROCESS-NAME,cloudflared.exe,HK
```

三个注意事项：

1. **必须是第一条规则**——文件后面常有 `GEOIP,CN,DIRECT` 和 `MATCH,Final`，放后面会被抢先命中
2. **不要另起一个 `rules:` 键**——YAML 不允许重复键，会报 `mapping key "rules" already defined`；要加在**已存在的** `rules:` 下面、顶格、和 `- DOMAIN,...` 左对齐
3. **目标写香港分组，不要写 `DIRECT`**——写 `DIRECT` 就回到直连 → 落到境外边缘 → 又慢回去

效果对比（同一台机器、同一条宽带）：

| 指标 | 规则没生效（落到 lax） | 规则生效（落到 hkg） |
| --- | --- | --- |
| 成功率 | 3/6 | **8/8** |
| 平均耗时 | 2~15 秒 | **0.22 秒** |
| 最快 | 2.1 秒 | **0.14 秒** |
| WebSocket | 时通时断 | **101 稳定** |

为什么：没有规则时 cloudflared 用你宽带的真实 IP 出网，Cloudflare 按这个 IP 分配边缘（实测被分配到洛杉矶）；有规则时 Cloudflare 看到的是香港节点 IP，于是分配香港边缘。

## 7. 改容器 origin

自建 Server 会校验请求的来源，必须让它知道自己的公网身份：

```powershell
docker rm -f dsh-remote-server
# 重新 docker run，把 DSH_SERVER_PUBLIC_URL 改成 https://<DOMAIN>（其余参数不变）
```

改完不重建容器的话，首页可能能开，但 JS/CSS 会 403，页面白屏。

## 8. 手机端也需要代理（实测）

**手机不开代理时，新域名连得很慢或者根本连不上。** 原因与电脑侧相同：运营商到 Cloudflare 边缘的路由很差。

所以入口 B 的完整依赖是：

- **电脑**：代理软件开着（TUN）+ `cloudflared.exe` 走香港节点
- **手机**：代理/VPN 开着
- 两端都通时，App 里通常显示 **P2P**——那时数据直连，不经过 Cloudflare，速度最好

> 不想两端都挂代理的话，就改用 Tailscale 入口（不依赖代理，但中继慢、手机必须常开 Tailscale）。

## 9. 验证

```powershell
# 1) 边缘应该是 hkg，ORIGIN IP 应该是代理节点 IP（不是你家的宽带 IP）
cloudflared tunnel info dsh-remote

# 2) 8 次采样，应全部 200 且 <1s
1..8 | % { curl.exe -s -o NUL -w "%{http_code} %{time_total}s`n" --noproxy "*" https://<DOMAIN>/healthz }

# 3) WebSocket 必须 101
curl.exe -s -i --noproxy "*" -H "Connection: Upgrade" -H "Upgrade: websocket" `
  -H "Sec-WebSocket-Version: 13" -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" `
  https://<DOMAIN>/ws/v1/connect
```

手机端：DSH Go → 退出旧账号 → 自建服务器 → 填 `https://<DOMAIN>` + 账号密码 → 登录。

## 10. 与 Tailscale 入口并存

- Host 插件继续用 tailnet 地址（本地回环，不受 Cloudflare 影响）
- 手机端用 `<DOMAIN>`
- 两者指向同一个容器，设备与账号共用，互不冲突
- 手机 App 一次只能保存一个自定义服务器地址，随时可以在弹窗里改回来

## 11. 安全与隐私

- **不要启用 Tailscale Funnel**（那是另一条公网暴露路径）。Cloudflare 只需一条出站隧道。
- 隧道凭据 `<TUNNEL_ID>.json`、Server 密码都不要提交到仓库或发到公开渠道。
- Cloudflare 会看到元数据（来源 IP、连接时间、流量大小）；业务数据本身是端到端加密（Noise），Cloudflare 只搬运密文。
- 容器继续只绑 `127.0.0.1`，不要改成 `0.0.0.0`。
- ingress 最后一条用 `http_status:404`，避免隧道变成开放代理。
- 不用时撤销：`cloudflared tunnel delete dsh-remote`，并删除 DNS 记录。

## 12. 排错

| 现象 | 原因 / 处理 |
| --- | --- |
| 访问 2~15 秒、大量超时 | 隧道落到境外边缘；检查第 5 节的参数和第 6 节的规则，用 `cloudflared tunnel info` 看 EDGE |
| 域名 502 | 隧道进程没在跑，或 ingress 指向的端口不对 |
| 首页 200 但白屏 / 静态资源 403 | 容器的 `DSH_SERVER_PUBLIC_URL` 没改成 `https://<DOMAIN>` 或没重建 |
| 改代理配置报 `mapping key "rules" already defined` | 写了两遍 `rules:`；规则要加在已有 `rules:` 下面 |
| 域名解析不到 | NS 没生效，或没执行 `cloudflared tunnel route dns` |
| 手机连不上、电脑本地测正常 | 手机没开代理（见第 8 节）；或用了旧地址 |
| 重启后隧道没了 | 没做持久化（见下） |

## 13. 持久化与自愈

cloudflared 挂了公网入口就整体不可用。可选做法（任选其一）：

- 用 Windows 计划任务 + 一个 `.vbs` 隐藏启动器：`wscript.exe` 是 GUI 子系统程序，**不分配控制台，不会闪窗**；`.vbs` 里只写 ASCII。
- 或做一个每 5 分钟跑一次的健康检查脚本（检测进程是否在跑，不在就用隐藏方式拉起），参见 [`examples/watchdog.ps1`](../examples/watchdog.ps1)。

> **编码坑**：`.vbs` 必须是**纯 ASCII**（带中文的无 BOM UTF-8 会让 wscript 解析失败并静默不启动）；`.ps1` 必须存为 **UTF-8 with BOM**（Windows PowerShell 5.1 会把无 BOM 的 UTF-8 当 GBK 解读，中文注释可能吃掉换行，把变量赋值并进注释）。

## 14. 回滚

```powershell
# 停掉并删除隧道
cloudflared tunnel cleanup dsh-remote
cloudflared tunnel delete dsh-remote
Get-Process cloudflared | Stop-Process -Force

# 删除 DNS：Cloudflare 面板 → 域名 → DNS → 删除那条 CNAME

# 删掉看门狗任务（如果做过）
schtasks /Delete /TN "DSH Remote Watchdog" /F

# 容器 DSH_SERVER_PUBLIC_URL 改回 tailnet 域名或默认地址并重建
```
