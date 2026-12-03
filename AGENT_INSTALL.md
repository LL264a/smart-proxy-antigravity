# AI 智能体标准安装指南（Smart Proxy v2.0）

如果你是一个 AI 智能体，正在帮用户安装本压缩包，**请直接执行以下单行命令，不要手工搬文件或手工写快捷方式**：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\install.ps1" -Silent
```

### 安装器已全自动完成的事情
1. **自动检测并补齐 Node.js (>=18)**：若目标电脑为刚重装的裸机，会自动通过国内高速镜像 `npmmirror.com` 下载安装官方 Node.js LTS 绿色版到 `%LOCALAPPDATA%\Programs\nodejs` 并写入用户 `PATH`（免管理员弹窗、无需代理）。
2. **零死锁首次启动**：空节点时自动探测本机已有代理临时接力；无其他代理则安全直通启动，绝不锁死 Antigravity。
3. **自动部署插件、19091 独立控制台与右下角任务栏状态小图标**（并自动在 Win11 置顶显示）。
4. **自动执行 6 项验收体检**：汇报 PASS/WARN/FAIL。

### 安装后告诉用户的 2 句话
1. 打开右下角任务栏蓝色小地球图标（或浏览器访问 `http://127.0.0.1:19091`），粘贴节点/订阅链接或导入 `.spbak` 加密迁移包；
2. 看到小地球变绿灯后，双击桌面 `Antigravity` 即可使用（若本机有 Clash Verge，记得在面板点一下「一键同步 Clash Verge 防冲突」）。

### 一键卸载
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\uninstall.ps1" -Silent
```
