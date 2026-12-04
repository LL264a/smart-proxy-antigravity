# Smart Proxy v2.0 — Dedicated Isolated Proxy for Google Antigravity

[简体中文](README.md) | **English**

A zero-DLL-injection, completely isolated dedicated proxy & automated self-healing suite for **Google Antigravity** on Windows 10 / 11.

- **True Isolation (Zero System Hijack)**: Runs a dedicated Mihomo core on `127.0.0.1:17897` (Mixed) & `127.0.0.1:19090` (REST API) — **no system proxy changes, no TUN virtual adapter, no DNS hijacking**. Keep your daily Clash Verge / v2rayN running on its own nodes while Antigravity exclusively uses clean US/JP routes.
- **Zero-Deadlock First Launch**: On a fresh PC with no nodes yet, automatically probes existing local proxies (verifying real Google `HTTP 204`) to establish a temporary upstream relay — or launches in safe passthrough mode — eliminating the chicken-and-egg deadlock where Antigravity cannot sign in to load its plugin UI.
- **Tri-Surface Control**:
  - **Native Antigravity Sidebar Plugin**: Real-time exit country/city/IP detection, Google latency (30s auto-refresh), and live traffic stats;
  - **Standalone Browser Console (`http://127.0.0.1:19091`)**: Works independently even when Antigravity is closed or unable to start (strict localhost Host/Origin CSRF protection);
  - **Native Windows Taskbar Tray Icon (`smart-proxy-tray.exe`, 22 KB)**: Live Green / Amber / Red health indicator with hover summary, 1-click quick menu, and double-click to open the console.

![Smart Proxy Taskbar Tray Preview](docs/tray-icon-preview.png)

---

## Key Features

| Module | Highlights |
| :--- | :--- |
| **Custom Nodes + US/JP Clean Fallback** | Paste `trojan://`, `vless://`, `ss://` links directly; external Clash subscriptions are automatically filtered via regex to retain **US & Japan nodes only** |
| **60s Runtime Watchdog** | Cross-process lock + 2-strike confirmation; auto-fails over within 1s (`Tier 1 Custom → Tier 2 Custom → US/JP Subscription Fallback`) |
| **Dual-Layer Autostart & Update Detach Alert** | Scheduled Task (Logon + Network Change + Sleep/Wake) + User Startup Folder shortcut (no Admin needed); auto-repairs `Antigravity.lnk` after updates and immediately alerts via amber tray icon + 1-click relaunch if an auto-updated Antigravity process detaches from `17897` |
| **Clash Verge Anti-Conflict Sync** | Detects Clash Verge TUN mode and non-destructively injects `mihomo-google.exe` + all custom node IPs/domains into `Script.js` (with `.bak` backup) |
| **Encrypted Migration (`.spbak`)** | Password-encrypted cross-PC backup/restore (`scrypt` + `AES-256-GCM`) using built-in `node:crypto` |
| **Dynamic Cloudflare IP Optimizer** | `cf-optimize.ps1` optimizes dynamic CF nodes locally (optional `cf-config.json` for OpenWrt/OpenClash router `nftables` hot-bypass) |
| **100% Offline Portable Release** | Release ZIP bundles `mihomo-google.exe`, `Country.mmdb`, `smart-proxy-tray.exe`, and standalone `node.exe` (reuses existing Node >= 18 and auto-cleans unused bundled runtime) |

---

## Quick Start (Windows 10 / 11)

1. Download **`SmartProxy-Antigravity-v2.0-Portable.zip`** from [**Releases**](../../releases);
2. Extract the entire archive to any folder;
   > Optional: place your `.spbak` backup right next to `一键安装.bat` to restore everything during install.
3. Double-click **`一键安装.bat`** (or run `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`):
   - Automatically provisions Node.js if missing (no UAC/Admin required);
   - Installs backend, Antigravity plugin, `19091` web console, taskbar tray icon, and runs a 6-point verification check.
4. Click the blue globe tray icon (or open `http://127.0.0.1:19091`), import your nodes / subscription / `.spbak`, wait for the green dot, and launch **Antigravity** from your Desktop shortcut!

### AI-Agent Silent Install
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\install.ps1" -Silent
```

### Uninstall
Double-click **`一键卸载.bat`** (or run `powershell -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1 -Silent`).

---

## Build from Source

1. Compile the Windows tray icon (uses built-in `.NET Framework 4.x`, no Visual Studio needed):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\tray\build-tray.ps1
   ```
2. Place [Mihomo](https://github.com/MetaCubeX/mihomo) Windows amd64 binary at `backend\mihomo-google.exe` and `backend\Country.mmdb`.
3. Package a clean portable release ZIP:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-release.ps1
   ```

## License

[MIT](LICENSE)
