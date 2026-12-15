# AGENTS.md — Agent 执行版指南

> **读者是 AI Agent。** 本文告诉你在用户 Windows 电脑上要做什么，才能让**用户手机上的 DSH Go 连上用户电脑上的 DSH**。
> 完整原理、实测数据与排错细节在 [`README.md`](README.md)、[`docs/tailscale.md`](docs/tailscale.md)、[`docs/cloudflare-tunnel.md`](docs/cloudflare-tunnel.md)。
> 文中的 `<尖括号>` 是占位符，请让用户提供或自行生成后填入；**不要把任何真实账号/密码/域名写进仓库或提交记录**。

---

## 0. 执行须知（先读）

1. **通读完全文再动手**；每完成一步先验证，通过再继续。
2. 默认环境：Windows 10/11 + PowerShell + Docker Desktop + 已装 DSH 桌面端。
3. **密码由你生成**（≥12 位、随机字母数字、20 位），**只在对话里告诉用户一次**，不写入文件。
4. **需要用户亲手做的事**（你不能代做）：Tailscale 网页授权、Cloudflare 登录/域名付款、手机端操作、任何短信/支付验证。
5. 改动任何已有文件前先备份。
6. 交付时给用户「验收清单」（第 9 节）和「回滚方法」（第 11 节）。

### 先问用户的 4 个问题

| # | 问题 | 用途 |
| --- | --- | --- |
| 1 | 装了 Docker Desktop 吗？ | 没有就先装 |
| 2 | 装了 Tailscale 并登录了吗？ | 入口 A 需要 |
| 3 | 有域名 + Cloudflare 账号吗？ | 入口 B 需要；没有就只做 A |
| 4 | 电脑上开着代理软件（Clash/FlClash 等）吗？ | 会影响 `*.ts.net` 与隧道选路 |

---

## 1. 路线选择

本仓库提供两种入口，**可以并存**，也可以只选一个。先做 **入口 A** 保证可用，再按需上 **入口 B**。

| | 入口 A：Tailscale | 入口 B：Cloudflare Tunnel |
| --- | --- | --- |
| 需要 | Tailscale 账号（免费） | 域名 + Cloudflare 账号（免费版） |
| 手机 | 装 Tailscale 并常开 | 不需要 Tailscale |
| 代理 | 不需要 | **电脑和手机两端都需要代理**（国内网络下） |
| 速度 | P2P 直连时 50~90ms；中继 440ms~1.7s | 走香港边缘时 0.14~0.22s |

---

## 2. 前置检查

```powershell
docker version --format '{{.Server.Version}}'          # 引擎在跑
tailscale status                                       # 入口 A
npm view ds-harness-remote version                     # 插件最新版
npm view ds-harness-remote peerDependencies --json     # 是否兼容当前 DSH
```

> ⚠️ **插件版本必须兼容当前 DSH 运行时**。不兼容时 DSH 会**静默不加载**插件（无报错），现象是「Remote 入口消失 / Host 不上线」。实测 DSH 升级到 `0.3.0-rc.1` 后插件 0.6.9 被挡，升到 **0.6.11** 恢复。**每次 DSH 大版本升级都要复查。**

---

## 3. 部署自建 Server

用仓库脚本（推荐）或手动 `docker run`。

```powershell
# 推荐
.\scripts\deploy-server.ps1 -Email <EMAIL> -PublicUrl https://<NODE>.<TAILNET>.ts.net -HostPort 18080
```

或手动：

```powershell
docker run -d --name dsh-remote-server --restart unless-stopped `
  -p 127.0.0.1:18080:8080 `
  -v dsh-remote-data:/data `
  -e "DSH_SERVER_ACCOUNT=<EMAIL>" `
  -e "DSH_SERVER_PASSWORD=<PASSWORD_12+>" `
  -e "DSH_SERVER_PUBLIC_URL=https://<NODE>.<TAILNET>.ts.net" `
  -e "DSH_SERVER_STUN_URLS=stun:stun.miwifi.com:3478,stun:stun.chat.bilibili.com:3478" `
  -e "DSH_SERVER_LOG_LEVEL=info" `
  -e "DSH_SERVER_HELLO_TIMEOUT_MS=15000" `
  -e "DSH_SERVER_HEARTBEAT_INTERVAL_MS=30000" `
  -e "DSH_SERVER_HEARTBEAT_DISCONNECT_MS=120000" `
  ghcr.io/liguobao/ds-harness-remote/server:latest
```

**必须避开的两件事**：
- 不要覆盖 `DSH_SERVER_DATA_FILE` 到 `/app/data`，直接用 **named volume 挂 `/data`**（镜像已 `chown node:node /data`）。
- `DSH_SERVER_PUBLIC_URL` 必须与客户端访问的 origin **完全一致**（含协议、不含端口）；改它必须**重建容器**。

验证：`docker inspect` 显示 `healthy`，`curl http://127.0.0.1:18080/healthz` 返回 200。

---

## 4. 入口 A：Tailscale

详细步骤看 [`docs/tailscale.md`](docs/tailscale.md)。要点：

```powershell
tailscale up                                  # 浏览器授权；不要把输出截断（会杀掉进程）
tailscale serve --bg 18080                    # 首次会要求开启 HTTPS Certificates
tailscale serve status                        # 必须显示 (tailnet only)
```

- 开启页**默认勾了 Tailscale Funnel（公网暴露）**，务必先取消再点 Enable HTTPS。
- 如果电脑开着系统代理：把 `*.ts.net;100.*` 加进代理绕过列表。
- 验证：HTTPS 200 + WebSocket 101。

---

## 5. Host 插件配置

1. 安装 / 升级 `ds-harness-remote` 插件（版本与 DSH 兼容）。
2. DSH 桌面端 → 左侧栏 **Remote** → 底部「授权服务域名」右侧**铅笔图标** → 填入 `https://<NODE>.<TAILNET>.ts.net` → 保存。
3. 切到 **账号密码** 页，填账号密码登录。

> 坑：**不要只靠手写 `cordis.patch.yml` 的补丁块改 serverUrl**（某些 DSH 版本不生效）；**中文输入法会污染账号/密码字段**，先切英文或粘贴。

成功标志（服务端日志）：出现 `role=host` 的 `ws_hello_authenticated`。

---

## 6. 手机端 DSH Go

1. 打开 DSH Go → 远程主机 → 如有旧账号先 **退出**。
2. 自建服务器弹窗填：

   | 字段 | 值 |
   | --- | --- |
   | 服务器地址 | `https://<NODE>.<TAILNET>.ts.net` 或 `https://<DOMAIN>` |
   | 邮箱 | `<EMAIL>` |
   | 密码 | `<PASSWORD>` |

3. 登录 → 主机列表出现电脑 → 点进去。

> App **一次只能保存一个**自定义服务器地址。
> 传输路径会显示 `LAN / P2P / TURN / Relay`；**移动网络下 P2P 可能需要等 1~2 分钟**（先走中继，后台持续打洞，成功后会无缝切直连），别急着判定失败。

---

## 7. 入口 B：Cloudflare Tunnel（可选）

详细步骤看 [`docs/cloudflare-tunnel.md`](docs/cloudflare-tunnel.md)。要点：

```powershell
winget install --id Cloudflare.cloudflared -e
cloudflared tunnel login
cloudflared tunnel create dsh-remote
cloudflared tunnel route dns dsh-remote <DOMAIN>
cloudflared --config <config.yml> --edge-ip-version 4 --protocol http2 tunnel run dsh-remote
```

- **两个参数必须带**：`--edge-ip-version 4`（IPv6 会绕过代理）、`--protocol http2`（UDP 的进程匹配不生效）。
- 代理规则加在 `rules:` 的**第一条**：`- PROCESS-NAME,cloudflared.exe,HK`（`HK` 换成用户的香港分组名）。不要另起一个 `rules:` 键。
- 把容器 `DSH_SERVER_PUBLIC_URL` 改成 `https://<DOMAIN>` 并重建。
- 验证：`cloudflared tunnel info dsh-remote` 的 EDGE 应为 `hkg`；8/8 采样 <1s；WS 101。
- **手机端也要开代理**，否则很慢或连不上（实测）。

---

## 8. 一键验收

```powershell
.\scripts\verify.ps1 -TailnetUrl https://<NODE>.<TAILNET>.ts.net -Domain https://<DOMAIN>
```

检查项：Docker 引擎、容器 healthy、回环 healthz、两个入口的 HTTPS 200 与 WebSocket 101、`cloudflared` 进程、Host/Client 认证日志。

---

## 9. 验收清单（交付给用户）

- [ ] 容器 `Up (healthy)`，回环 200
- [ ] 入口 A：`(tailnet only)`、HTTPS 200、WS 101
- [ ] （若做 B）`EDGE=hkg`、8/8 成功、WS 101
- [ ] 服务端日志有 `role=host` 与 `role=client`
- [ ] 手机 DSH Go 能看到主机、进入工作区、开会话
- [ ] 重启电脑后自动恢复（Docker 自启 + 看门狗）
- [ ] 已告知用户账号/密码（一次）与回滚方法

---

## 10. 长期稳定（可选）

- Docker Desktop 开启开机自启（Settings → General）。
- 注册计划任务跑 `scripts\watchdog.ps1`（每 5 分钟；通过 `scripts\watchdog-hidden.vbs` 启动，避免闪窗）：

  ```powershell
  schtasks /Create /TN "DSH Remote Watchdog" /SC MINUTE /MO 5 /TR "wscript.exe <PATH>\scripts\watchdog-hidden.vbs" /F
  ```

- 编码坑：`.ps1` 含中文注释时**存为 UTF-8 with BOM**；`.vbs` 必须**纯 ASCII**。

---

## 11. 安全与回滚

- 密码 ≥12 位；**不要启用 Funnel**；容器只绑 `127.0.0.1`。
- 隧道凭据（`<TUNNEL_ID>.json`）是密钥；Cloudflare 只看到元数据，业务数据是端到端加密。
- 回滚：`docker stop dsh-remote-server`；`tailscale serve --https=443 off`；`cloudflared tunnel delete dsh-remote`；DSH 面板把授权服务域名改回默认。
