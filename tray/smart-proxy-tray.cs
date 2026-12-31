using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace SmartProxyTray
{
    static class Program
    {
        private static Mutex _mutex;

        [STAThread]
        static void Main()
        {
            bool createdNew;
            _mutex = new Mutex(true, "Global\\SmartProxyTrayMutex", out createdNew);
            if (!createdNew) return;

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new TrayAppContext());
            GC.KeepAlive(_mutex);
        }
    }

    class TrayAppContext : ApplicationContext
    {
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool DestroyIcon(IntPtr handle);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        private static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

        private readonly string _baseDir;
        private readonly NotifyIcon _tray;
        private readonly ContextMenuStrip _menu;
        private readonly ToolStripMenuItem _miStatus;
        private readonly ToolStripMenuItem _miDetail;
        private readonly ToolStripMenuItem _miOpenConsole;
        private readonly ToolStripMenuItem _miLaunchAgy;
        private readonly ToolStripMenuItem _miRestartAgy;
        private readonly ToolStripMenuItem _miLaunchGemini;
        private readonly ToolStripMenuItem _miAutoSwitch;
        private readonly ToolStripMenuItem _miCfOpt;
        private readonly ToolStripMenuItem _miRepairLnk;
        private readonly ToolStripMenuItem _miSyncCv;
        private readonly ToolStripMenuItem _miRestartBg;
        private readonly ToolStripMenuItem _miExit;
        private readonly System.Windows.Forms.Timer _pollTimer;
        private readonly System.Windows.Forms.Timer _exitWatchTimer;
        private readonly Control _uiMarshal;

        private Icon _iconGreen;
        private Icon _iconAmber;
        private Icon _iconRed;
        private Font _fontNormal;
        private Font _fontBold;
        private string _lastState = "";
        private bool _lastAgyDetached = false;
        private long _lastFailoverNotifiedAt = 0;
        private int _polling = 0;

        public TrayAppContext()
        {
            _baseDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            _uiMarshal = new Control();
            IntPtr _ = _uiMarshal.Handle; // Force handle creation on UI thread

            _iconGreen = CreateStatusIcon("green");
            _iconAmber = CreateStatusIcon("amber");
            _iconRed   = CreateStatusIcon("red");

            _menu = new ContextMenuStrip();
            _menu.ShowImageMargin = false;
            _fontNormal = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Regular);
            _fontBold   = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold);
            _menu.Font = _fontNormal;

            _miStatus = new ToolStripMenuItem("检测代理状态中...");
            _miStatus.Enabled = false;
            _miDetail = new ToolStripMenuItem("端口: 127.0.0.1:17897");
            _miDetail.Enabled = false;

            _miOpenConsole = new ToolStripMenuItem("🌐 打开独立控制台 (127.0.0.1:19091)", null, OnOpenConsole);
            _miOpenConsole.Font = _fontBold;

            _miLaunchAgy = new ToolStripMenuItem("🚀 启动 Antigravity (独立通道)", null, OnLaunchAgy);
            _miRestartAgy = new ToolStripMenuItem("🔁 重启 Antigravity (独立通道)", null, OnRestartAgy);
            _miLaunchGemini = new ToolStripMenuItem("💎 刷新 PAC 并启动/重启哈基米", null, OnLaunchGemini);
            _miLaunchGemini.Visible = File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Google", "Gemini", "Gemini.exe"));
            _miAutoSwitch = new ToolStripMenuItem("⚡ 立即智能选优", null, OnAutoSwitch);
            _miCfOpt = new ToolStripMenuItem("🎯 立即优选动态 CF IP", null, OnCfOptimize);
            _miRepairLnk = new ToolStripMenuItem("🔗 一键修复快捷方式", null, OnRepairShortcuts);
            _miSyncCv = new ToolStripMenuItem("🛡️ 一键同步 Clash Verge 防冲突", null, OnSyncClashVerge);
            _miRestartBg = new ToolStripMenuItem("🔄 拉起 / 重启后台服务", null, OnRestartBackend);
            _miExit = new ToolStripMenuItem("❌ 退出托盘图标 (不影响代理)", null, OnExit);

            _menu.Items.Add(_miStatus);
            _menu.Items.Add(_miDetail);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(_miOpenConsole);
            _menu.Items.Add(_miLaunchAgy);
            _menu.Items.Add(_miRestartAgy);
            _menu.Items.Add(_miLaunchGemini);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(_miAutoSwitch);
            _menu.Items.Add(_miCfOpt);
            _menu.Items.Add(_miRepairLnk);
            _menu.Items.Add(_miSyncCv);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(_miRestartBg);
            _menu.Items.Add(_miExit);

            _tray = new NotifyIcon();
            _tray.Icon = _iconAmber;
            _tray.Text = "Smart Proxy 正在检测...";
            _tray.ContextMenuStrip = _menu;
            _tray.Visible = true;
            _tray.MouseUp += OnTrayMouseUp;
            _tray.DoubleClick += OnOpenConsole;

            try
            {
                IntPtr hTray = FindWindow("Shell_TrayWnd", null);
                File.WriteAllText(
                    Path.Combine(_baseDir, "tray-state.txt"),
                    "started=" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") +
                    " pid=" + Process.GetCurrentProcess().Id +
                    " shellTrayHwnd=" + hTray.ToInt64() + "\r\n",
                    Encoding.UTF8
                );
            }
            catch { }

            _pollTimer = new System.Windows.Forms.Timer();
            _pollTimer.Interval = 5000;
            _pollTimer.Tick += (s, e) => TriggerPoll();
            _pollTimer.Start();

            _exitWatchTimer = new System.Windows.Forms.Timer();
            _exitWatchTimer.Interval = 1200;
            _exitWatchTimer.Tick += (s, e) => CheckExitSignal();
            _exitWatchTimer.Start();

            TriggerPoll();
        }

        private void CheckExitSignal()
        {
            try
            {
                string sig = Path.Combine(_baseDir, "tray-exit.signal");
                if (File.Exists(sig))
                {
                    try { File.Delete(sig); } catch { }
                    OnExit(null, EventArgs.Empty);
                }
            }
            catch { }
        }

        private void OnTrayMouseUp(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                try
                {
                    MethodInfo mi = typeof(NotifyIcon).GetMethod("ShowContextMenu", BindingFlags.Instance | BindingFlags.NonPublic);
                    if (mi != null) mi.Invoke(_tray, null);
                }
                catch { }
            }
        }

        private void TriggerPoll()
        {
            if (Interlocked.Exchange(ref _polling, 1) == 1) return;
            ThreadPool.QueueUserWorkItem(_ =>
            {
                try { PollStatus(); }
                catch { }
                finally { Interlocked.Exchange(ref _polling, 0); }
            });
        }

        private static string HttpRequestText(string url, string method, string jsonBody, int timeoutMs)
        {
            var req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = method;
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.Proxy = null;
            if (!string.IsNullOrEmpty(jsonBody))
            {
                byte[] bytes = Encoding.UTF8.GetBytes(jsonBody);
                req.ContentType = "application/json; charset=utf-8";
                req.ContentLength = bytes.Length;
                using (var s = req.GetRequestStream()) s.Write(bytes, 0, bytes.Length);
            }
            using (var resp = (HttpWebResponse)req.GetResponse())
            using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
            {
                return sr.ReadToEnd();
            }
        }

        private void PollStatus()
        {
            string state = "red";
            string statusLine = "🔴 异常: 独立代理未运行";
            string detailLine = "请点击「拉起 / 重启后台服务」";
            string tooltip = "Smart Proxy [未运行]\n点击菜单启动后台";
            bool hasCfScript = File.Exists(Path.Combine(_baseDir, "cf-optimize.ps1"));
            bool cvInstalled = false;
            bool cvSynced = true;
            bool agyDetached = false;
            string balloonTitle = null;
            string balloonText = null;

            try
            {
                string raw = HttpRequestText("http://127.0.0.1:19091/api/status", "GET", null, 2500);
                var ser = new JavaScriptSerializer();
                var d = ser.Deserialize<Dictionary<string, object>>(raw);

                bool running = GetBool(d, "running", false);
                string activeNow = GetStr(d, "activeNow", "--");
                string bootstrapMode = GetStr(d, "bootstrapMode", "normal");

                var sys = GetDict(d, "sys");
                agyDetached = GetBool(sys, "agyDetached", false);

                var activeItem = GetDict(d, "activeItem");
                int delay = GetInt(activeItem, "delay", 0);
                var geo = GetDict(activeItem, "geo");
                string countryCn = GetStr(geo, "countryCn", "");
                string city = GetStr(geo, "city", "");
                string region = string.IsNullOrEmpty(city) ? countryCn : (countryCn + "·" + city);

                var wd = GetDict(d, "watchdog");
                object wdOkObj = (wd != null && wd.ContainsKey("googleOk")) ? wd["googleOk"] : null;
                bool? wdOk = wdOkObj is bool ? (bool?)((bool)wdOkObj) : null;
                int wdMs = GetInt(wd, "googleMs", 0);
                var lastFo = GetDict(wd, "lastFailover");
                if (lastFo != null)
                {
                    long foAt = GetLong(lastFo, "at", 0);
                    if (foAt > 0 && _lastFailoverNotifiedAt > 0 && foAt > _lastFailoverNotifiedAt)
                    {
                        balloonTitle = "Smart Proxy 自动自愈切换";
                        balloonText = "已从 " + GetStr(lastFo, "from", "?") + " 自动切换至 " + GetStr(lastFo, "to", "?") + " (" + GetInt(lastFo, "delay", 0) + "ms)";
                    }
                    if (foAt > _lastFailoverNotifiedAt) _lastFailoverNotifiedAt = foAt;
                }

                var cv = GetDict(d, "clashVerge");
                cvInstalled = GetBool(cv, "installed", false);
                cvSynced = GetBool(cv, "synced", true);
                int cvMissing = GetInt(cv, "missingCount", 0);

                if (!running)
                {
                    state = "red";
                    statusLine = "🔴 异常: Mihomo 内核未运行";
                    detailLine = "控制台 19091 在线，可一键拉起内核";
                    tooltip = "Smart Proxy [内核未运行]\n点击右键拉起服务";
                }
                else if (wdOk == false)
                {
                    state = "red";
                    statusLine = "🔴 断流告警: " + activeNow + " 无法访问 Google";
                    detailLine = "Watchdog 正在监测 · 可点立即选优";
                    tooltip = Truncate63("Smart Proxy [Google断流]\n" + activeNow + " · 正在自愈");
                }
                else if (bootstrapMode != "normal")
                {
                    state = "amber";
                    statusLine = "🟡 首次零死锁接力: " + activeNow;
                    detailLine = "打开 19091 导入节点或 .spbak 迁移包";
                    tooltip = Truncate63("Smart Proxy [首次接力]\n打开 19091 导入节点");
                }
                else if (agyDetached)
                {
                    state = "amber";
                    string delayStr = delay > 0 ? (delay + "ms") : "在线";
                    statusLine = "🟡 反重力脱轨: 当前窗口未走 17897 通道";
                    detailLine = "代理正常(" + activeNow + " " + delayStr + ") · 点下方一键重启重挂";
                    tooltip = Truncate63("Smart Proxy [反重力脱轨]\n升级丢失17897 · 点击一键重挂");
                    if (!_lastAgyDetached)
                    {
                        balloonTitle = "检测到 Antigravity 脱离 17897 通道";
                        balloonText = "可能是官方自动更新后重启导致。点击托盘菜单「重启 Antigravity 接入独立通道」即可 1 秒恢复。";
                    }
                }
                else if ((delay >= 800) || (cvInstalled && !cvSynced))
                {
                    state = "amber";
                    string delayStr = delay > 0 ? (delay + "ms") : "--";
                    statusLine = "🟡 提醒: " + activeNow + " (" + delayStr + ")";
                    detailLine = (cvInstalled && !cvSynced)
                        ? ("Clash Verge 缺 " + cvMissing + " 项防冲突规则")
                        : ("当前延迟偏高 · " + region);
                    tooltip = Truncate63("Smart Proxy [需关注]\n" + activeNow + " (" + delayStr + ")");
                }
                else
                {
                    state = "green";
                    string delayStr = delay > 0 ? (delay + "ms") : (wdMs > 0 ? (wdMs + "ms") : "在线");
                    statusLine = "🟢 运行完好: " + activeNow + " (" + delayStr + ")";
                    string wdText = wdOk == true ? "Google 204 正常" : "Watchdog 守护中";
                    detailLine = "🛡️ " + wdText + (string.IsNullOrEmpty(region) ? "" : (" · " + region));
                    tooltip = Truncate63("Smart Proxy [运行完好]\n" + activeNow + " (" + delayStr + ")\n17897 · " + wdText);
                }
            }
            catch
            {
                // Fallback: check if mihomo 19090 is alive even if 19091 web console is down
                try
                {
                    string v = HttpRequestText("http://127.0.0.1:19090/version", "GET", null, 1500);
                    if (!string.IsNullOrEmpty(v) && v.Contains("version"))
                    {
                        state = "amber";
                        statusLine = "🟡 代理内核在线，19091 控制台未启动";
                        detailLine = "点击「打开独立控制台」将自动拉起";
                        tooltip = "Smart Proxy [控制台待启动]\n17897 代理内核运行中";
                    }
                }
                catch { }
            }

            if (_lastState == "green" && state == "red" && balloonTitle == null)
            {
                balloonTitle = "Smart Proxy 状态异常";
                balloonText = statusLine;
            }
            _lastState = state;
            _lastAgyDetached = agyDetached;

            try
            {
                _uiMarshal.BeginInvoke((Action)(() =>
                {
                    _tray.Icon = state == "green" ? _iconGreen : (state == "amber" ? _iconAmber : _iconRed);
                    _tray.Text = Truncate63(tooltip);
                    _miStatus.Text = statusLine;
                    _miDetail.Text = detailLine;
                    _miLaunchAgy.Text = agyDetached ? "⚠️ 重启 Antigravity 接入独立通道 (检测到脱轨!)" : "🚀 启动 Antigravity (独立通道)";
                    _miLaunchAgy.Font = agyDetached ? _fontBold : _fontNormal;
                    _miRestartAgy.Visible = !agyDetached;
                    _miLaunchGemini.Visible = File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Google", "Gemini", "Gemini.exe"));
                    _miCfOpt.Visible = hasCfScript;
                    _miSyncCv.Visible = cvInstalled;
                    _miSyncCv.Text = cvSynced ? "🛡️ 重同步 Clash Verge 防冲突" : "⚠️ 一键同步 Clash Verge 防冲突";

                    if (!string.IsNullOrEmpty(balloonTitle))
                    {
                        _tray.ShowBalloonTip(4000, balloonTitle, balloonText ?? "", (state == "red" || agyDetached) ? ToolTipIcon.Warning : ToolTipIcon.Info);
                    }
                }));
            }
            catch { }
        }

        private void OnOpenConsole(object sender, EventArgs e)
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                bool up = false;
                try { HttpRequestText("http://127.0.0.1:19091/api/status", "GET", null, 800); up = true; } catch { }
                if (!up)
                {
                    RunHidden("wscript.exe", "\"" + Path.Combine(_baseDir, "1-启动独立代理后台.vbs") + "\"");
                    Thread.Sleep(1200);
                }
                try { Process.Start("http://127.0.0.1:19091"); } catch { }
                TriggerPoll();
            });
        }

        private void OnLaunchAgy(object sender, EventArgs e)
        {
            LaunchOrRestartAgy(_lastAgyDetached);
        }

        private void OnRestartAgy(object sender, EventArgs e)
        {
            _tray.ShowBalloonTip(2000, "Smart Proxy", "正在通过 17897 独立通道重启 Antigravity...", ToolTipIcon.Info);
            LaunchOrRestartAgy(true);
        }

        private void OnLaunchGemini(object sender, EventArgs e)
        {
            _tray.ShowBalloonTip(2200, "Smart Proxy", "正在刷新本地 PAC 并启动/重启哈基米 (Gemini)...", ToolTipIcon.Info);
            ThreadPool.QueueUserWorkItem(_ =>
            {
                bool up = false;
                try { HttpRequestText("http://127.0.0.1:19091/api/status", "GET", null, 800); up = true; } catch { }
                if (!up)
                {
                    RunHidden("wscript.exe", "\"" + Path.Combine(_baseDir, "1-启动独立代理后台.vbs") + "\"");
                    Thread.Sleep(1500);
                }
                try { HttpRequestText("http://127.0.0.1:19091/api/launch-gemini", "POST", "{\"restart\":true}", 15000); } catch { }
                TriggerPoll();
            });
        }

        private void LaunchOrRestartAgy(bool forceRelaunch)
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                RunHiddenAndWait("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + Path.Combine(_baseDir, "auto-switch.ps1") + "\" -RepairShortcutsOnly");
                string vbsArgs = "\"" + Path.Combine(_baseDir, "3-启动Antigravity(独立通道).vbs") + "\"" + (forceRelaunch ? " /relaunch" : "");
                RunHidden("wscript.exe", vbsArgs);
                Thread.Sleep(3500);
                TriggerPoll();
            });
        }

        private void OnAutoSwitch(object sender, EventArgs e)
        {
            _tray.ShowBalloonTip(2000, "Smart Proxy", "正在执行智能选优与快捷方式校验...", ToolTipIcon.Info);
            ThreadPool.QueueUserWorkItem(_ =>
            {
                RunHiddenAndWait("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + Path.Combine(_baseDir, "auto-switch.ps1") + "\" -Immediate");
                TriggerPoll();
            });
        }

        private void OnCfOptimize(object sender, EventArgs e)
        {
            _tray.ShowBalloonTip(2500, "Smart Proxy", "正在测速优选动态 CF IP（约 20 秒，固定主力不动）...", ToolTipIcon.Info);
            ThreadPool.QueueUserWorkItem(_ =>
            {
                RunHiddenAndWait("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + Path.Combine(_baseDir, "cf-optimize.ps1") + "\" -Force");
                TriggerPoll();
            });
        }

        private void OnRepairShortcuts(object sender, EventArgs e)
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                RunHiddenAndWait("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + Path.Combine(_baseDir, "auto-switch.ps1") + "\" -RepairShortcutsOnly");
                try { _uiMarshal.BeginInvoke((Action)(() => _tray.ShowBalloonTip(2500, "Smart Proxy", "桌面与开始菜单快捷方式已校验修复！", ToolTipIcon.Info))); } catch { }
                TriggerPoll();
            });
        }

        private void OnSyncClashVerge(object sender, EventArgs e)
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                try
                {
                    HttpRequestText("http://127.0.0.1:19091/api/clash-verge-sync", "POST", "{}", 6000);
                    _uiMarshal.BeginInvoke((Action)(() => _tray.ShowBalloonTip(2500, "Smart Proxy", "已自动同步全部节点到 Clash Verge 防冲突脚本！", ToolTipIcon.Info)));
                }
                catch
                {
                    _uiMarshal.BeginInvoke((Action)(() => _tray.ShowBalloonTip(2500, "Smart Proxy", "同步失败，请先打开独立控制台检查。", ToolTipIcon.Warning)));
                }
                TriggerPoll();
            });
        }

        private void OnRestartBackend(object sender, EventArgs e)
        {
            _tray.ShowBalloonTip(2000, "Smart Proxy", "正在拉起/刷新代理后台与独立控制台...", ToolTipIcon.Info);
            ThreadPool.QueueUserWorkItem(_ =>
            {
                RunHidden("wscript.exe", "\"" + Path.Combine(_baseDir, "1-启动独立代理后台.vbs") + "\"");
                Thread.Sleep(1500);
                TriggerPoll();
            });
        }

        private void OnExit(object sender, EventArgs e)
        {
            _pollTimer.Stop();
            if (_exitWatchTimer != null) _exitWatchTimer.Stop();
            _tray.Visible = false;
            _tray.Dispose();
            if (_iconGreen != null) _iconGreen.Dispose();
            if (_iconAmber != null) _iconAmber.Dispose();
            if (_iconRed != null) _iconRed.Dispose();
            Application.Exit();
        }

        private static void RunHidden(string file, string args)
        {
            try
            {
                var psi = new ProcessStartInfo(file, args)
                {
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                };
                Process.Start(psi);
            }
            catch { }
        }

        private static void RunHiddenAndWait(string file, string args)
        {
            try
            {
                var psi = new ProcessStartInfo(file, args)
                {
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                };
                using (var p = Process.Start(psi))
                {
                    if (p != null) p.WaitForExit(120000);
                }
            }
            catch { }
        }

        private static string Truncate63(string s)
        {
            if (string.IsNullOrEmpty(s)) return "Smart Proxy";
            return s.Length <= 63 ? s : s.Substring(0, 62) + "…";
        }

        private static Dictionary<string, object> GetDict(Dictionary<string, object> d, string key)
        {
            if (d != null && d.ContainsKey(key)) return d[key] as Dictionary<string, object>;
            return null;
        }
        private static string GetStr(Dictionary<string, object> d, string key, string def)
        {
            if (d != null && d.ContainsKey(key) && d[key] != null) return d[key].ToString();
            return def;
        }
        private static bool GetBool(Dictionary<string, object> d, string key, bool def)
        {
            if (d != null && d.ContainsKey(key) && d[key] is bool) return (bool)d[key];
            return def;
        }
        private static int GetInt(Dictionary<string, object> d, string key, int def)
        {
            if (d != null && d.ContainsKey(key) && d[key] != null)
            {
                int v;
                if (int.TryParse(d[key].ToString(), out v)) return v;
            }
            return def;
        }
        private static long GetLong(Dictionary<string, object> d, string key, long def)
        {
            if (d != null && d.ContainsKey(key) && d[key] != null)
            {
                long v;
                if (long.TryParse(d[key].ToString(), out v)) return v;
            }
            return def;
        }

        private static Icon CreateStatusIcon(string state)
        {
            const int size = 32;
            using (var bmp = new Bitmap(size, size))
            using (var g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.Clear(Color.Transparent);

                float s = size;
                float pad = s * 0.05f;
                float w = s - 2f * pad;
                float rad = w * 0.24f;
                using (var path = new GraphicsPath())
                {
                    path.AddArc(pad, pad, rad * 2, rad * 2, 180, 90);
                    path.AddArc(pad + w - rad * 2, pad, rad * 2, rad * 2, 270, 90);
                    path.AddArc(pad + w - rad * 2, pad + w - rad * 2, rad * 2, rad * 2, 0, 90);
                    path.AddArc(pad, pad + w - rad * 2, rad * 2, rad * 2, 90, 90);
                    path.CloseFigure();

                    Color c1 = state == "red" ? Color.FromArgb(71, 85, 105) : Color.FromArgb(26, 115, 232);
                    Color c2 = state == "red" ? Color.FromArgb(30, 41, 59)  : Color.FromArgb(13, 71, 161);
                    using (var br = new LinearGradientBrush(new PointF(0, 0), new PointF(s, s), c1, c2))
                    {
                        g.FillPath(br, path);
                    }
                }

                float cx = s * 0.44f, cy = s * 0.55f, r = s * 0.27f;
                using (var pen = new Pen(Color.FromArgb(245, 255, 255, 255), 1.8f))
                using (var penThin = new Pen(Color.FromArgb(215, 255, 255, 255), 1.3f))
                {
                    g.DrawEllipse(pen, cx - r, cy - r, r * 2, r * 2);
                    g.DrawEllipse(penThin, cx - r * 0.46f, cy - r, r * 0.92f, r * 2);
                    g.DrawLine(penThin, cx - r, cy, cx + r, cy);
                }

                float bx = s * 0.76f, by = s * 0.24f;
                float brOut = s * 0.25f, brIn = s * 0.19f;
                using (var ring = new SolidBrush(Color.FromArgb(11, 37, 69)))
                {
                    g.FillEllipse(ring, bx - brOut, by - brOut, brOut * 2, brOut * 2);
                }
                Color dotColor = state == "green"
                    ? Color.FromArgb(34, 211, 94)
                    : (state == "amber" ? Color.FromArgb(250, 204, 21) : Color.FromArgb(239, 68, 68));
                using (var dot = new SolidBrush(dotColor))
                {
                    g.FillEllipse(dot, bx - brIn, by - brIn, brIn * 2, brIn * 2);
                }

                IntPtr hIcon = bmp.GetHicon();
                try
                {
                    using (var tmp = Icon.FromHandle(hIcon))
                    {
                        return (Icon)tmp.Clone();
                    }
                }
                finally
                {
                    DestroyIcon(hIcon);
                }
            }
        }
    }
}
