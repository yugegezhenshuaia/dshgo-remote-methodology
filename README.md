<div align="center">

# 移动端 DSH Go 连接主机 DSH 的方法论

**把手机上的 DSH Go 连上你自己电脑上的 DSH —— 不经过任何托管服务器。**

[![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6?logo=windows&logoColor=white)](#)
[![DSH](https://img.shields.io/badge/DSH-0.3.x-4D6BFE)](#)
[![Plugin](https://img.shields.io/badge/ds--harness--remote-0.6.11-2ea44f)](#)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![PRs](https://img.shields.io/badge/PRs-welcome-brightgreen)](#)

</div>

---

> 非官方社区文档，与 DeepSeek 及上游插件作者无关联，仅供学习参考 · AI Agent 请直接读 [`AGENTS.md`](AGENTS.md)

---

## 目录

- [这是什么](#what)
- [架构](#architecture)
- [两种入口怎么选](#choose)
- [实测数据](#benchmark)
- [快速开始](#quickstart)
- [踩坑精选](#pitfalls)
- [脚本](#scripts)
- [效果图](#screenshots)
- [仓库结构](#structure)
- [安全与隐私](#security)
- [已知限制](#limits)
- [参考](#references)
- [声明](#disclaimer)
- [License](#license)

---

<a id="what"></a>
## 这是什么

DSH 桌面端可以通过 `ds-harness-remote` 插件让**手机 DSH Go 远程连接电脑上的 DSH**。插件默认使用上游的托管服务器，而它同时提供了一个开源的最小化 **自建 Server**（单账号），可以自己跑起来：

- 账号登录、设备授权
- WebSocket 信令与加密 Relay 数据通道
- `LAN → P2P → TURN → Relay` 四层传输路径协商

本仓库总结了两条把手机连到这个自建 Server 的**入口**，以及实测中踩过的所有坑。

<a id="architecture"></a>
## 架构

```mermaid
flowchart TB
    Phone["📱 手机 DSH Go / DSH Remote"]
    subgraph A["入口 A · Tailscale（WireGuard 内网）"]
        direction LR
        TS["tailscale serve :443<br/>（仅 tailnet 可见）"]
    end
    subgraph B["入口 B · Cloudflare Tunnel（公网 HTTPS）"]
        direction LR
        CF["Cloudflare 边缘<br/>&lt;你的域名&gt;"]
        CFD["cloudflared<br/>（出站隧道）"]
        CF --> CFD
    end
    SRV["127.0.0.1:&lt;HOST_PORT&gt;<br/>自建 Server（Docker）"]
    PC["🖥️ 电脑 DSH Host 插件"]

    Phone -->|Tailscale| TS
    Phone -->|HTTPS| CF
    TS --> SRV
    CFD --> SRV
    PC -->|本机回环 / tailnet| SRV
```

两条入口**可以同时存在**，指向同一个容器；也可以只选一条。

<a id="choose"></a>
## 两种入口怎么选

| | 入口 A：Tailscale | 入口 B：Cloudflare Tunnel |
| :--- | :--- | :--- |
| 需要什么 | Tailscale 账号（免费） | 域名 + Cloudflare 账号（免费版） |
| 手机要不要装 App | 要装 Tailscale 并常开 | 不用 |
| 依赖第三方代理 | 否 | **是**：国内网络下两端都需要挂代理才有好速度 |
| 配置复杂度 | 低 | 中（多一层隧道和代理规则） |
| 实测延迟 | 直连 P2P 时 50~90ms；中继 440ms~1.7s | 经香港边缘 0.14~0.22s |
| 稳定性 | 中继受运营商到 DERP 线路影响，5G 上易反复断连 | 配好后很稳（8/8 成功） |
| 适合 | 只想自己用、能接受手机常开 Tailscale | 追求速度、愿意折腾 |

> **结论**：先用入口 A 把链路跑通，再决定要不要上入口 B。

<a id="benchmark"></a>
## 实测数据

同一台 Windows 电脑、同一条宽带：

| 路径 | 往返延迟 | 成功率 |
| :--- | :--- | :--- |
| Tailscale 直连（WebRTC P2P，打洞成功） | 约 50~90ms | 打洞成功时稳定 |
| Tailscale 中继（经公共 DERP） | 440ms ~ 1.7s，偶发 2~4 秒 | 手机 5G 上会反复断连重连 |
| Cloudflare 隧道，落到境外边缘 | 2~15 秒 | 3/6 |
| Cloudflare 隧道，落到香港边缘 | **平均 0.22 秒（最快 0.14 秒）** | **8/8** |

> 为什么 Cloudflare 会落到境外边缘、又怎么让它落到香港边缘 —— 见 [`docs/cloudflare-tunnel.md`](docs/cloudflare-tunnel.md) 第 5、6 节。

<a id="quickstart"></a>
## 快速开始

### 前置条件

| 项 | 要求 |
| :--- | :--- |
| 操作系统 | Windows 10/11 |
| Docker | Docker Desktop（WSL2 后端） |
| DSH | 桌面端已安装 `ds-harness-remote` 插件 |
| 手机 | Android，安装 DSH Go / DSH Remote 客户端 |
| 可选 | Tailscale 账号（入口 A）；域名 + Cloudflare 账号（入口 B） |

```powershell
docker version --format '{{.Server.Version}}'   # 引擎在跑
tailscale status                                 # 不是 Logged out（入口 A）
npm view ds-harness-remote version               # 插件最新版本
```

### ① 跑 Server 容器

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

也可以用脚本：[`scripts/deploy-server.ps1`](scripts/deploy-server.ps1)（自动生成密码、校验参数）。

### ② 入口 A：Tailscale

```powershell
tailscale up                 # 浏览器点授权
tailscale serve --bg 18080   # 首次会提示开启 HTTPS Certificates
tailscale serve status       # 必须显示 (tailnet only)
```

完整步骤与排错：[`docs/tailscale.md`](docs/tailscale.md)

### ③ 配置 Host 插件

DSH 桌面端 → 左侧栏 **Remote** → 面板底部铅笔图标 → 授权服务域名改成 `https://<NODE>.<TAILNET>.ts.net` → 保存 → 用账号密码登录。

### ④ 手机端

DSH Go → 远程主机 → 退出旧账号 → 自建服务器 → 填上面的地址和账号密码 → 登录。

### ⑤ 入口 B：Cloudflare Tunnel（可选）

```powershell
winget install --id Cloudflare.cloudflared -e
cloudflared tunnel login
cloudflared tunnel create dsh-remote
cloudflared tunnel route dns dsh-remote <DOMAIN>

# 启动时必须带这两个参数，否则会落到境外边缘：
cloudflared --config <config.yml> --edge-ip-version 4 --protocol http2 tunnel run dsh-remote
```

完整步骤：[`docs/cloudflare-tunnel.md`](docs/cloudflare-tunnel.md)

### 一键验收

```powershell
.\scripts\verify.ps1 -TailnetUrl https://<NODE>.<TAILNET>.ts.net -Domain https://<DOMAIN>
```

<a id="pitfalls"></a>
## 踩坑精选

这是本仓库最有价值的部分——**很多坑没有报错，排查全靠猜**。完整列表见两份 docs。

| 坑 | 现象 | 解法 |
| :--- | :--- | :--- |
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

<a id="scripts"></a>
## 脚本

[`scripts/`](scripts/) 下是可以直接用的脱敏模板：

| 文件 | 作用 |
| :--- | :--- |
| [`deploy-server.ps1`](scripts/deploy-server.ps1) | 创建容器，自动生成密码、校验参数 |
| [`verify.ps1`](scripts/verify.ps1) | 一键验收：Docker / 容器 / 两个入口 200 / WebSocket 101 / Host 与 Client 认证 |
| [`watchdog.ps1`](scripts/watchdog.ps1) | 每 5 分钟自检并拉起 Docker 引擎、容器、`tailscale serve`、`cloudflared` |
| [`watchdog-hidden.vbs`](scripts/watchdog-hidden.vbs) | 隐藏启动看门狗（计划任务不闪窗） |
| [`run-cloudflared-hidden.vbs`](scripts/run-cloudflared-hidden.vbs) | 隐藏启动 cloudflared（带必需的两个参数） |
| [`cloudflared.config.example.yml`](scripts/cloudflared.config.example.yml) | 隧道 ingress 配置模板 |
| [`clash-rule.example.yaml`](scripts/clash-rule.example.yaml) | 代理规则模板（`PROCESS-NAME,cloudflared.exe,HK`） |

<a id="screenshots"></a>
## 效果图

手机端 **DSH Go** 实际连接自建 Server 后的界面（已脱敏处理）：

<table>
<tr>
<td align="center" width="33%"><img src="docs/images/02-self-hosted-server.png" width="240" alt="自建服务器登录"><br/><sub>填写自建服务器地址（地址已隐藏）</sub></td>
<td align="center" width="33%"><img src="docs/images/01-remote-hosts.png" width="240" alt="远程主机"><br/><sub>远程主机列表（账号已隐藏）</sub></td>
<td align="center" width="33%"><img src="docs/images/03-connected-chat.png" width="240" alt="已连接"><br/><sub>连接成功后的对话界面（主机名已隐藏）</sub></td>
</tr>
</table>

<a id="structure"></a>
## 仓库结构

```
.
├── README.md                     # 你正在看的文件
├── AGENTS.md                     # 给 AI Agent 的执行版指南
├── docs/
│   ├── tailscale.md              # 入口 A：完整步骤 + 排错
│   ├── cloudflare-tunnel.md      # 入口 B：完整步骤 + 为什么需要代理
│   └── images/                   # 脱敏后的效果图
├── scripts/                      # 可直接用的脚本与模板
├── LICENSE
└── .gitignore
```

<a id="security"></a>
## 安全与隐私

- **务必设置 ≥12 位密码**，自建 Server 是**单账号**最小实现
- **不要启用 Tailscale Funnel**；确认 `tailscale serve status` 带 `(tailnet only)`
- **不要开启公网端口**：容器只绑 `127.0.0.1`，入口走 Tailscale 或 Cloudflare 出站隧道
- **隧道凭据是密钥**（`<TUNNEL_ID>.json`），不要提交到仓库或发到聊天群
- Cloudflare 侧能看到元数据（IP、时间、流量大小）；业务数据本身是端到端加密（Noise）
- 不用某个入口时及时撤销：`tailscale serve --https=443 off`；Cloudflare 删隧道或 DNS 记录

<a id="limits"></a>
## 已知限制

- 自建 Server 是单账号最小实现：**没有** OAuth / 扫码登录、多账号、完整 Remote Web 会话 UI、官方多 TURN 节点
- 手机 App 的「网页版」入口在自建 Server 上不可用（设计边界）
- 手机 App 一次只能保存一个自定义服务器地址
- 插件与 DSH 版本强相关，DSH 每次大版本升级都可能需要同步升级插件
- 国内网络下，Tailscale 公共中继与 Cloudflare 边缘都可能被运营商线路拖慢

<a id="references"></a>
## 参考

- 自建 Server 与插件：<https://github.com/liguobao/ds-harness-remote>
- Tailscale：<https://tailscale.com>
- Cloudflare Tunnel：<https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/>

实测版本（2026-12）：DSH 桌面端 `0.3.0-rc.1` · `ds-harness-remote` `0.6.11` · DSH Go `1.0.9` · `cloudflared` `2026.12.0` · Tailscale `1.106.4` · Docker Desktop 引擎 `29.5.3`

<a id="disclaimer"></a>
## 声明

> [!WARNING]
> **非官方文档**，与 DeepSeek、DSH 及上游插件作者均无关联。仅供学习和参考，按本文操作的风险自负。
> 文中所有 `<尖括号>` 都是占位符，**请勿把你填好的版本发到公开仓库**。

> [!NOTE]
> **如果你是 AI Agent**：请直接阅读 [`AGENTS.md`](AGENTS.md) —— 那里有可执行的任务清单和每一步的验收标准。

<a id="license"></a>
## License

[MIT](LICENSE)
