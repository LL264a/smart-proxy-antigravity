---
name: smart-proxy
description: 管理 Antigravity 专属独立代理通道 v2.0（端口 127.0.0.1:17897、独立控制台 127.0.0.1:19091）：查看节点国家/地区与 Google 延迟、运行期 Watchdog 自动故障转移、快捷方式防覆盖自愈、Clash Verge 防冲突一键注入、加密配置迁移包 (.spbak) 导入导出、以及 CF 动态 IP 优选。当用户提到独立代理、查看节点延迟、切换节点、防冲突或迁移配置时使用。
---

# Smart Proxy v2.0 独立代理通道管理

当用户询问独立代理状态、想切换/导入节点、做通道体检、同步 Clash Verge 防冲突或迁移配置时：

1. **优先提供可视化面板入口**（Sidecar 与独立浏览器双入口）：
   - 在 Antigravity 内点击：[独立代理](sidecar://smart-proxy/dashboard/)
   - 若 Antigravity 异常或离线，直接在浏览器打开独立控制台：`http://127.0.0.1:19091`

2. **核心文件位置**（默认 `D:\Clash-Google` 或 `%LOCALAPPDATA%\Clash-Google`，以 `install-path.txt` 为准）：
   - 核心引擎与 API：`127.0.0.1:17897`（Mixed 代理）、`127.0.0.1:19090`（Mihomo REST API）、`127.0.0.1:19091`（独立 Web 控制台）
   - 节点与订阅数据：`nodes.json`、`subscriptions.json`、`mode.json`、`cf-config.json`（可选，本机专属路由器配置）
   - 切网/唤醒/快捷方式自愈：`auto-switch.ps1`（计划任务 `ClashGoogle-AutoSwitch`）
   - 动态 CF 优选：`cf-optimize.ps1`（计划任务 `ClashGoogle-CFOptimize`，严格保护固定主力不改动）

3. **v2.0 核心自动化能力**：
   - **零死锁首启**：空节点状态下自动探测本机已有代理（如 Clash Verge 7897 / 系统代理）临时接力，或安全直通启动，绝不锁死反重力。
   - **Watchdog 运行期自愈**：每 60 秒低开销探活 Google 204，连续 2 次失败自动分级秒切至健康备选节点。
   - **快捷方式自愈**：开机/切网/唤醒或一键体检时自动修复被官方更新覆盖的 `Antigravity.lnk`。
   - **Clash Verge 自动注入**：自动把 `mihomo-google.exe` 与全部自建节点 IP/域名同步到 Clash Verge `Script.js`。
   - **加密迁移包 (`.spbak`)**：支持 AES-256-GCM 口令加密导出与跨机一键还原。

4. **安全提示**：
   - 永远不要在在线会话中粗暴 `taskkill mihomo-google.exe`，优先使用 `PUT http://127.0.0.1:19090/configs?force=true` 热重载。
   - 便携脱敏包严禁包含任何私人 IP、域名、密码、订阅 URL 或路由器配置。
