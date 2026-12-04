# Smart Proxy v2.0 — Antigravity 专属独立代理通道

**简体中文** | [English](README_EN.md)

为 **Google Antigravity** 打造的完全隔离式独立代理与自动化守护方案（Windows 10 / 11）：

- **彻底隔离零干扰**：独立监听 `127.0.0.1:17897`（Mixed）与 `127.0.0.1:19090`（Mihomo REST API），**不改系统代理、不开虚拟网卡（TUN）、不劫持系统 DNS**，与 Clash Verge / v2rayN / 本地宽带完美共存。
- **零死锁首次启动**：全新电脑空节点安装时，自动探测本机可用宿主代理并验证 Google 204 连通性建立临时接力；若本机无其他代理则走安全直通并弹开独立面板，彻底消灭「没节点 → 连不上网 → Antigravity 打不开也看不到插件」的死循环。
- **双入口可视化管理**：
  - **Antigravity 原生侧边栏插件**：实时显示出口真实国家/城市/IP、Google 延迟（每 30 秒自动刷新）、上下行速率；
  - **独立浏览器控制台（`http://127.0.0.1:19091`）**：脱离 Antigravity 独立运行，即使客户端未打开或异常也能随时导节点、看日志、做 7 项体检、一键修复。
- **原生任务栏状态小图标（`smart-proxy-tray.exe`）**：22 KB 原生 WinForms 程序，蓝底白地球 + **绿 / 黄 / 红**三色实时健康指示灯，支持悬停看节点延迟、左键弹快捷菜单、双击直开面板。

![Smart Proxy 任务栏状态图标预览](docs/tray-icon-preview.png)

---

## 核心特性一览

| 模块 | 能力说明 |
| :--- | :--- |
| **自建节点 + 美/日灾备池** | 支持粘贴导入 `trojan://`、`vless://`、`ss://` 单节点；支持导入 Clash 订阅并自动正则清洗**仅保留美国与日本节点**（剔除港/台/新及流量信息节点） |
| **60s 运行期 Watchdog 自愈** | 跨进程防重锁 + 连续 2 次失败防抖确认，使用中节点突发断流 1 秒无感切换至健康备选（主力 → 备机 → 美/日订阅灾备） |
| **切网 / 休眠唤醒 / 更新脱轨自愈** | 注册开机 + 切网 + 睡眠唤醒 + 用户启动文件夹双保险自启；Antigravity 自动更新覆盖快捷方式时自动修复，若更新后拉起的进程丢失 `17897` 通道，托盘小地球立刻变黄灯弹气泡并支持一键重启重挂 |
| **Clash Verge 防冲突一键注入** | 自动识别 Clash Verge TUN 环境，将 `mihomo-google.exe` 与全部自建节点 IP/域名无损注入 `Script.js`（保留原脚本并备份 `.bak`） |
| **口令加密跨机迁移（`.spbak`）** | 基于 Node 内置 `scrypt` + `AES-256-GCM` 认证加密导出/还原个人节点与订阅；把 `.spbak` 放 `一键安装.bat` 旁即可 10 秒全量还原 |
| **通用 CF 动态优选** | 内置 `cf-optimize.ps1`，支持本地直测优选动态 Cloudflare 节点 IP（可选 `cf-config.json` 接入家庭 OpenWrt/OpenClash 路由器 `nftables` 热放行） |
| **100% 离线便携安装** | Release 成品包已内置 `mihomo-google.exe`、`Country.mmdb`、`smart-proxy-tray.exe` 与官方 `node.exe`（本机已有 Node >= 18 时自动复用并清理冗余文件） |

---

## 快速安装（推荐直接下载 Release 成品包）

1. 前往本仓库右侧 **Releases** 下载最新的 **`SmartProxy-Antigravity-v2.0-便携脱敏版.zip`**；
2. 将压缩包**完整解压**到任意目录；
   > 如果你从旧电脑导出了 `.spbak` 加密迁移包，直接放到 `一键安装.bat` 旁边即可在安装时一键还原。
3. 双击运行 **`一键安装.bat`**（或在终端执行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`）：
   - 自动检测/补齐 Node.js 环境（免管理员弹窗）；
   - 自动部署后台内核、Antigravity 插件、19091 独立控制台与任务栏小地球图标；
   - 自动注册双保险开机自启并输出 **6 项 `[PASS]` 验收体检**。
4. 点击右下角蓝色小地球图标（或浏览器打开 `http://127.0.0.1:19091`），导入你的节点链接 / 订阅链接 / `.spbak` 迁移包，等小地球亮起 **🟢 绿灯** 后双击桌面 **`Antigravity`** 即可使用！

### 交给 AI 智能体代装
解压后让智能体阅读根目录的 [`AGENT_INSTALL.md`](AGENT_INSTALL.md) 并执行单行静默安装命令：
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\install.ps1" -Silent
```

### 一键卸载
双击运行 **`一键卸载.bat`**（或执行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1 -Silent`），将干净停止所有进程、移除插件与双保险自启，并把 Antigravity 快捷方式恢复原状。

---

## 目录结构

```text
smart-proxy-antigravity/
├── install.ps1                 # 纯 PowerShell 一键安装器（支持 -Silent、6 项体检、离线 Node 部署）
├── uninstall.ps1               # 一键卸载器（恢复原版快捷方式与清理托管环境）
├── 一键安装.bat / 一键卸载.bat  # Windows CRLF 纯 ASCII 双击启动外壳
├── AGENT_INSTALL.md            # AI 智能体标准安装指南
├── 使用说明.txt                 # 简洁用户手册
├── plugin/smart-proxy/         # Antigravity 原生插件 & 独立控制台
│   ├── plugin.json             # 插件清单 (v2.0.0)
│   ├── assets/logo.svg         # 矢量图标
│   ├── skills/smart-proxy/     # Agent 技能说明
│   └── sidecars/dashboard/     # 共享引擎 core.mjs + Sidecar main.mjs + 独立页 web-console.mjs + index.html
├── backend/                    # 后台自愈与控制脚本
│   ├── auto-switch.ps1         # 切网/唤醒选优、零死锁宿主接力、快捷方式自愈
│   ├── cf-optimize.ps1         # 通用 CF 动态优选脚本（可选 cf-config.json 接入路由器热放行）
│   ├── 1-启动独立代理后台.vbs   # 静默拉起内核、19091 控制台与托盘图标
│   ├── 2-停止独立代理后台.bat   # 按端口 PID 精准停止全部组件
│   ├── 3-启动Antigravity(独立通道).vbs  # 动态探测路径、零死锁安全直通 / 17897 隔离挂载
│   ├── 打开独立控制台.bat       # 双击直开 127.0.0.1:19091
│   └── config.yaml             # 干净初始化模板（不含任何私人节点）
├── tray/
│   ├── smart-proxy-tray.cs     # Windows 任务栏三色状态托盘图标完整 C# 源码
│   └── build-tray.ps1          # 使用系统自带 .NET Framework csc.exe 一键编译脚本
└── scripts/
    └── build-release.ps1       # 组装离线 Release 便携包 + 全量隐私扫描打包脚本
```

---

## 从源码自行构建

1. **编译任务栏托盘图标**（仅需 Windows 自带 `.NET Framework 4.x`，无需安装 Visual Studio）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\tray\build-tray.ps1
   ```
2. **准备二进制依赖**：
   - 将 [Mihomo](https://github.com/MetaCubeX/mihomo) Windows amd64 二进制重命名为 `backend\mihomo-google.exe`，并放入 `backend\Country.mmdb`；
   - *(可选)* 放入 `runtime\node.exe`（Node.js >= 18）用于完全离线安装；若省略，`install.ps1` 会自动复用本机 Node 或从镜像在线拉取 LTS。
3. **打包 Release 便携脱敏版**：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-release.ps1
   ```

---

## 隐私与安全设计

- **严格脱敏**：本仓库与 Release 包不包含任何硬编码的私人节点、密码、订阅链接或路由器地址；所有个人配置仅保存在本机运行目录中（已被 `.gitignore` 忽略）。
- **本地回环防滥用**：`127.0.0.1:19091` 独立控制台仅监听本地回环，强制校验 `Host`（防 DNS 重绑定）与 `Origin`（防跨站 CSRF），拒绝一切非本机请求（返回 `HTTP 403`）。
- **加密迁移安全**：`.spbak` 迁移包采用随机 16 字节盐值 + `scrypt` 密钥派生 + `AES-256-GCM` 认证加密，无口令无法解密且防篡改。

## License

[MIT](LICENSE)
