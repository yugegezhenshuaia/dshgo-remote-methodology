# DSH Remote 自建服务端部署笔记

> **非官方文档**，与 DeepSeek、DSH 及上游插件作者均无关联。仅供学习和参考，按本文操作的风险自负。
>
> 记录如何在 Windows 上把 DSH 桌面端搭成一个自建 Remote Server，让手机上的 **DSH Go** 远程连上自己的电脑，**不经过上游默认的托管服务器**。提供两种入口：**Tailscale** 与 **Cloudflare Tunnel**。

---

## 1. 这是什么

DSH 桌面端可以通过 `ds-harness-remote` 插件实现「手机远程连接电脑上的 DSH」。插件默认使用上游的托管服务器，而它同时提供了一个开源的最小化 **自建 Server**（单账号），可以自己跑：

- 账号登录、设备授权
- WebSocket 信令与 Relayed 数据通道
- LAN / P2P / TURN / Relay 四种传输路径协商

本仓库总结了两条把手机连到这个自建 Server 的**入口**，以及实测中踩过的坑。

## 2. 架构

```text
                              ┌─ 入口 A：Tailscale（WireGuard 内网）
                              │     手机 DSH Go ──Tailscale──> tailscale serve :443
                              │                                      └──> 127.0.0.1:<HOST_PORT>
手机 DSH Go / DSH Remote ─────┤
                              │
                              └─ 入口 B：Cloudflare Tunnel（公网 HTTPS）
                                    手机 DSH Go ──HTTPS──> <DOMAIN>（Cloudflare 边缘）
                                                               └──出站隧道──> cloudflared
                                                                                └──> 127.0.0.1:<HOST_PORT>
                                                                                     （Docker 里的自建 Server）
```

两条入口**可以同时存在**，指向同一个容器；也可以只选一条。

## 3. 两种入口怎么选

| | 入口 A：Tailscale | 入口 B：Cloudflare Tunnel |
| --- | --- | --- |
| 需要什么 | Tailscale 账号（免费） | 域名 + Cloudflare 账号（免费版） |
| 手机要不要装 App | 要装 Tailscale 并常开 | 不用 |
| 依赖第三方代理 | 否 | **是**：国内网络下两端都需要挂代理才有好速度（见下） |
| 配置复杂度 | 低 | 中（多一层隧道和代理规则） |
| 实测延迟 | 直连 P2P 时 50~90ms；中继时 440ms~1.7s | 经香港边缘时 0.14~0.22s |
| 稳定性 | 中继受运营商到 DERP 线路影响，手机 5G 上易反复断连 | 配好后很稳（8/8 成功） |
| 适合 | 只想自己用、能接受手机常开 Tailscale | 追求速度、愿意折腾 |

> 结论：**先用入口 A 把链路跑通**，再决定要不要上入口 B。

## 4. 实测数据（同一台 Windows 电脑、同一条宽带）

| 路径 | 往返延迟 | 成功率 |
| --- | --- | --- |
| Tailscale 直连（WebRTC P2P，打洞成功） | 约 50~90ms | 打洞成功时稳定 |
| Tailscale 中继（经公共 DERP） | 440ms ~ 1.7s，偶发 2~4 秒 | 手机 5G 上会反复断连重连 |
| Cloudflare 隧道，落到境外边缘 | 2~15 秒 | 3/6 |
| Cloudflare 隧道，落到香港边缘 | **平均 0.22 秒（最快 0.14 秒）** | **8/8** |

> 为什么 Cloudflare 会落到境外边缘、又怎么让它落到香港边缘 —— 见 [`docs/cloudflare-tunnel.md`](docs/cloudflare-tunnel.md) 第 5、6 节。

## 5. 前置条件

| 项 | 要求 |
| --- | --- |
| 操作系统 | Windows 10/11 |
| Docker | Docker Desktop（WSL2 后端） |
| DSH | 桌面端已安装 `ds-harness-remote` 插件 |
| 手机 | Android，安装 DSH Go / DSH Remote 客户端 |
| 可选 | Tailscale 账号（入口 A）；域名 + Cloudflare 账号（入口 B） |

**先确认三件事**，能省掉大部分排错：

```powershell
docker version --format '{{.Server.Version}}'   # 引擎在跑
tailscale status                                 # 不是 Logged out（入口 A）
npm view ds-harness-remote version               # 插件最新版本
```

## 6. 快速开始（入口 A：Tailscale）

完整步骤见 [`docs/tailscale.md`](docs/tailscale.md)，这里只列主干：

1. **跑 Server 容器**（named volume 挂 `/data`，端口只绑回环）：

   ```powershell
   $acct = '<YOUR_EMAIL>'
   $pass = '<YOUR_PASSWORD_12+>'     # ≥12 位，建议随机生成
   docker run -d --name dsh-remote-server --restart unless-stopped `
     -p 127.0.0.1:18080:8080 `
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

2. **Tailscale 登录并开入口**：

   ```powershell
   tailscale up                 # 浏览器点授权
   tailscale serve --bg 18080   # 首次会提示开启 HTTPS Certificates
   tailscale serve status       # 必须显示 (tailnet only)
   ```

3. **配置插件**：DSH 桌面端 → 左侧栏 **Remote** → 面板底部铅笔图标 → 授权服务域名改成 `https://<NODE>.<TAILNET>.ts.net` → 保存 → 用账号密码登录。

4. **手机端**：DSH Go → 远程主机 → 退出旧账号 → 自建服务器 → 填上面的地址和账号密码 → 登录。

## 7. 快速开始（入口 B：Cloudflare Tunnel）

完整步骤见 [`docs/cloudflare-tunnel.md`](docs/cloudflare-tunnel.md)，主干是：

```powershell
winget install --id Cloudflare.cloudflared -e
cloudflared tunnel login
cloudflared tunnel create dsh-remote
cloudflared tunnel route dns dsh-remote <DOMAIN>

# 启动时必须带这两个参数（否则会落到境外边缘，2~15 秒）：
cloudflared --config <config.yml> --edge-ip-version 4 --protocol http2 tunnel run dsh-remote
```

并在代理软件里把 `cloudflared.exe` 的流量规则放到 `rules:` 的第一条、指向香港节点。然后把容器的 `DSH_SERVER_PUBLIC_URL` 改成 `https://<DOMAIN>` 并重建。

## 8. 实测踩坑精选

这是本仓库最主要的部分——**很多坑没有报错，排查全靠猜**。完整列表见两份 docs，这里列最关键的：

| 坑 | 现象 | 解法 |
| --- | --- | --- |
| named volume 权限 | 误以为 named volume 会 EACCES | 镜像已 `chown node:node /data`；**别**把 `DSH_SERVER_DATA_FILE` 改成 `/app/data` |
| 系统代理拦 tailnet | 浏览器打不开 `*.ts.net`，像服务挂了 | 把 `*.ts.net;100.*` 加进 Windows 代理绕过列表 |
| 中文输入法 | 账号变成 `you@前期。` | 输入法切英文，或粘贴 |
| Tailscale Funnel | 启用页默认勾了 Funnel（公网暴露） | **先取消勾选**再点 Enable HTTPS |
| 插件静默失效 | 重启后 Remote 入口消失、Host 不上线 | DSH 自动升级后，旧插件被版本门槛**静默**拦下；升级插件到兼容版本 |
| cloudflared 落境外边缘 | 隧道通了但 2~15 秒、大量超时 | 必须 `--edge-ip-version 4 --protocol http2`，并让代理规则接管 |
| 代理规则 | 加了 `PROCESS-NAME` 仍不生效 | 规则要在 `rules:` **第一条**、目标写香港分组；YAML 不能写两个 `rules:` |
| 手机也需代理 | 新域名在手机上很慢/连不上 | 两端都挂代理；或改用 Tailscale 入口 |
| 手机 5G 反复断 | 中继慢 + 运营商 CGNAT | 等 1~2 分钟让后台打洞成功；把省电策略设为「无限制」 |
| 计划任务闪窗 | 每 5 分钟闪一个终端窗口 | 用 VBS 隐藏启动器（wscript 不分配控制台） |
| PS1 静默失效 | 脚本变量为 null | `.ps1` 保存为 **UTF-8 with BOM**；`.vbs` 必须纯 ASCII |

## 9. 安全与隐私

- **务必设置 ≥12 位密码**，自建 Server 是**单账号**最小实现。
- **不要启用 Tailscale Funnel**；确认 `tailscale serve status` 带 `(tailnet only)`。
- **不要开启公网端口**：容器只绑 `127.0.0.1`，入口走 Tailscale 或 Cloudflare 出站隧道。
- **隧道凭据是密钥**（`<TUNNEL_ID>.json`），不要提交到仓库、不要发到聊天群。
- Cloudflare 侧能看到元数据（IP、时间、流量大小）；业务数据本身是端到端加密（Noise）。
- 不用某个入口时，及时撤销：Tailscale 用 `tailscale serve --https=443 off`，Cloudflare 删隧道或删 DNS 记录。

## 10. 已知限制

- 自建 Server 是单账号最小实现：**没有** OAuth / 扫码登录、多账号、完整 Remote Web 会话 UI、官方多 TURN 节点。
- 手机 App 的「网页版」入口在自建 Server 上不可用（设计边界）。
- 手机 App 一次只能保存一个自定义服务器地址，切换就是改一行地址。
- 插件与 DSH 版本强相关，DSH 每次大版本升级都可能需要同步升级插件。
- 国内网络下，Tailscale 公共中继与 Cloudflare 边缘都可能被运营商线路拖慢，**需要按 11 节的思路排查**。

## 11. 仓库内容

```
.
├── README.md                     # 本文件：总览与选择建议
├── docs/
│   ├── tailscale.md              # 入口 A：完整步骤 + 排错
│   └── cloudflare-tunnel.md      # 入口 B：完整步骤 + 为什么需要代理
├── examples/
│   ├── cloudflared.config.yml    # 隧道配置示例（占位符）
│   ├── clash-rule.yaml           # 代理规则示例
│   └── watchdog.ps1              # 可选：自愈看门狗（参数化模板）
└── LICENSE
```

## 12. 版本与验证

本文基于以下版本实测（2026-12）：

- DSH 桌面端 `0.3.0-rc.1`
- `ds-harness-remote` 插件 `0.6.11`
- DSH Go `1.0.9`
- `cloudflared` `2026.12.0`
- Tailscale `1.106.4`
- Docker Desktop（引擎 `29.5.3`）

上游项目与参考：

- 自建 Server 与插件：<https://github.com/liguobao/ds-harness-remote>
- Tailscale：<https://tailscale.com>
- Cloudflare Tunnel：<https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/>

## 13. 许可

本仓库的文档与示例脚本采用 [MIT License](LICENSE)。文中涉及的上游组件遵循其各自许可。
