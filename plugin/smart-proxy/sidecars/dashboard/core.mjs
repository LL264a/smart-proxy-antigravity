import { execFile, spawn } from 'node:child_process';
import { createCipheriv, createDecipheriv, randomBytes, scryptSync } from 'node:crypto';
import { lookup } from 'node:dns/promises';
import { copyFileSync, existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { request as httpRequest } from 'node:http';
import { createConnection } from 'node:net';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const __dirname = dirname(fileURLToPath(import.meta.url));

export const WEB_CONSOLE_PORT = 19091;
export const MIXED_PORT = 17897;
export const API_PORT = 19090;
export const GEMINI_PAC_URL = `http://127.0.0.1:${WEB_CONSOLE_PORT}/gemini.pac`;

export function resolveBaseDir() {
  if (process.env.SMART_PROXY_BASE_DIR && existsSync(process.env.SMART_PROXY_BASE_DIR)) {
    return process.env.SMART_PROXY_BASE_DIR;
  }
  const candidates = [
    join(__dirname, '..', '..', 'install-path.txt'),
    join(__dirname, 'install-path.txt'),
  ];
  for (const f of candidates) {
    try {
      if (existsSync(f)) {
        const p = readFileSync(f, 'utf-8').replace(/^\uFEFF/, '').trim();
        if (p) return p;
      }
    } catch {}
  }
  if (existsSync('D:\\Clash-Google\\mihomo-google.exe') || existsSync('D:\\Clash-Google')) {
    return 'D:\\Clash-Google';
  }
  return join(process.env.LOCALAPPDATA || 'C:\\Clash-Google', 'Clash-Google');
}

export const BASE_DIR = resolveBaseDir();
export const PROVIDERS_DIR = join(BASE_DIR, 'providers');
export const CONFIG_YAML = join(BASE_DIR, 'config.yaml');
export const NODES_JSON = join(BASE_DIR, 'nodes.json');
export const SUBS_JSON = join(BASE_DIR, 'subscriptions.json');
export const GEO_CACHE_JSON = join(BASE_DIR, 'geo-cache.json');
export const MODE_JSON = join(BASE_DIR, 'mode.json');
export const CF_CONFIG_JSON = join(BASE_DIR, 'cf-config.json');
export const CF_LAST_RESULT_JSON = join(BASE_DIR, 'cf-last-result.json');
export const UPDATE_CONFIG_JSON = join(BASE_DIR, 'update-config.json');
export const TRAY_EXIT_SIGNAL = join(BASE_DIR, 'tray-exit.signal');
export const WATCHDOG_LOCK = join(BASE_DIR, 'watchdog.lock');
export const WATCHDOG_STATE_JSON = join(BASE_DIR, 'watchdog-state.json');
export const AUTO_LOG = join(BASE_DIR, 'auto-switch.log');
export const MIHOMO_EXE = join(BASE_DIR, 'mihomo-google.exe');
export const TUN_DEVICE_NAME = 'SmartProxy-Google';
export const TUN_TASK_NAME = 'ClashGoogle-Tun';
export const GROUP_NAME = 'Google专线';
export const GROUP_ENC = encodeURIComponent(GROUP_NAME);
export const FALLBACK_GROUP = '🆘 订阅灾备';
export const RELAY_NODE_NAME = '🔄 宿主代理接力';

const SUB_FILTER_REGEX = '(?i)(美国|美西|美东|洛杉矶|西雅图|圣何塞|硅谷|纽约|芝加哥|达拉斯|日本|东京|大阪|品川|US|USA|JP|JPN|America|Japan|Tokyo|Osaka|Seattle)';
const SUB_EXCLUDE_REGEX = '(?i)(香港|台湾|新加坡|韩国|马来西亚|澳门|中国|英国|德国|剩余|到期|重置|官网|套餐|流量|网址|群组)';

const COUNTRY_CN = {
  US: '美国', JP: '日本', SG: '新加坡', HK: '中国香港', TW: '中国台湾',
  KR: '韩国', GB: '英国', DE: '德国', NL: '荷兰', FR: '法国',
  CA: '加拿大', AU: '澳大利亚', IN: '印度', MY: '马来西亚', TH: '泰国',
  RU: '俄罗斯', CH: '瑞士', SE: '瑞典', IE: '爱尔兰', CN: '中国本地',
};

const METRO_CITY_MAP = {
  'kent': '西雅图', '肯特': '西雅图', 'tukwila': '西雅图', 'renton': '西雅图', 'seattle': '西雅图',
  'los angeles': '洛杉矶', 'el segundo': '洛杉矶', 'tustin': '洛杉矶',
  'san jose': '圣何塞(硅谷)', 'santa clara': '硅谷', 'sunnyvale': '硅谷', 'fremont': '硅谷',
  'secaucus': '纽约(新泽西)', 'piscataway': '纽约(新泽西)', 'clifton': '纽约(新泽西)', 'new york': '纽约',
  'ashburn': '弗吉尼亚', 'elk grove village': '芝加哥', 'chicago': '芝加哥',
  'dallas': '达拉斯', 'richardson': '达拉斯', 'miami': '迈阿密', 'atlanta': '亚特兰大',
  'tokyo': '东京', 'inzai': '东京', '印西': '东京', 'shinagawa': '东京', '品川': '东京', 'ebara': '东京',
  'osaka': '大阪', 'seoul': '首尔', 'singapore': '新加坡', 'frankfurt': '法兰克福',
  'london': '伦敦', 'amsterdam': '阿姆斯特丹', 'schiphol': '阿姆斯特丹',
};

let geoCache = loadJson(GEO_CACHE_JSON, {});
let prevTraffic = { ts: 0, up: 0, down: 0 };
let probingPromise = null;
let lastProbeAt = 0;
let watchdogTimer = null;
let watchdogBusy = false;
let lastAutoCfTriggerAt = 0;

export function loadJson(path, fallback) {
  try {
    if (existsSync(path)) return JSON.parse(readFileSync(path, 'utf-8').replace(/^\uFEFF/, ''));
  } catch {}
  return fallback;
}

export function saveJson(path, obj) {
  try {
    mkdirSync(BASE_DIR, { recursive: true });
    writeFileSync(path, JSON.stringify(obj, null, 2), 'utf-8');
  } catch {}
}

export function appendLog(msg) {
  try {
    mkdirSync(BASE_DIR, { recursive: true });
    const d = new Date();
    const pad = (n) => String(n).padStart(2, '0');
    const ts = `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
    const prev = existsSync(AUTO_LOG) ? readFileSync(AUTO_LOG, 'utf-8').replace(/^\uFEFF/, '').split(/\r?\n/).filter(Boolean) : [];
    prev.push(`[${ts}] ${msg}`);
    const trimmed = prev.length > 200 ? prev.slice(-150) : prev;
    writeFileSync(AUTO_LOG, trimmed.join('\r\n') + '\r\n', 'utf-8');
  } catch {}
}

function normalizeCity(cityRaw, regionRaw) {
  const c = String(cityRaw || '').trim();
  const r = String(regionRaw || '').trim();
  const key = c.toLowerCase();
  if (METRO_CITY_MAP[key]) return METRO_CITY_MAP[key];
  if (METRO_CITY_MAP[c]) return METRO_CITY_MAP[c];
  if (/shinagawa|ebara|chiyoda|shinjuku|shibuya|minato|ota|koto|tokyo/i.test(key) || /tokyo|东京/i.test(r)) return '东京';
  if (/seattle|kent|tukwila|renton/i.test(key)) return '西雅图';
  return c || r;
}

function inferCountryFromName(name) {
  const s = String(name || '');
  if (/日本|东京|大阪|品川|\bJP\b|JPN|Japan|Tokyo|Osaka/i.test(s)) return { countryCode: 'JP', countryCn: '日本' };
  if (/美国|美西|美东|洛杉矶|西雅图|圣何塞|硅谷|纽约|芝加哥|达拉斯|\bUS\b|USA|America|Seattle/i.test(s)) return { countryCode: 'US', countryCn: '美国' };
  return { countryCode: 'US', countryCn: '美/日订阅' };
}

export function loadSubs() {
  return loadJson(SUBS_JSON, []);
}

export function getCurrentVersion() {
  try {
    const pj = loadJson(join(__dirname, '..', '..', 'plugin.json'), null);
    if (pj && pj.version) return String(pj.version).trim();
  } catch {}
  return '2.1.0';
}

export function compareSemver(a, b) {
  const pa = String(a || '').replace(/^v/i, '').split('.').map((x) => parseInt(x, 10) || 0);
  const pb = String(b || '').replace(/^v/i, '').split('.').map((x) => parseInt(x, 10) || 0);
  const len = Math.max(pa.length, pb.length, 3);
  for (let i = 0; i < len; i++) {
    const da = pa[i] || 0;
    const db = pb[i] || 0;
    if (da > db) return 1;
    if (da < db) return -1;
  }
  return 0;
}

const DEFAULT_GITHUB_REPO = 'LL264a/smart-proxy-antigravity';
const MIHOMO_CORE_REPO = 'MetaCubeX/mihomo';
let updateCheckCache = null;
let coreUpdateCheckCache = null;
let coreVersionCache = { ts: 0, version: '' };

async function fetchJsonWithCurl(url, useProxyMode = 'auto') {
  const baseArgs = [
    '-fsSL', '--ssl-no-revoke',
    '--connect-timeout', '8', '--max-time', '15',
    '-H', 'User-Agent: SmartProxy-Updater',
    '-H', 'Accept: application/json',
  ];
  const attempts = [];
  if (useProxyMode === false) {
    attempts.push([...baseArgs, '--noproxy', '*', url]);
  } else {
    const proxyUp = await testTcpPort('127.0.0.1', MIXED_PORT, 250);
    if (proxyUp) attempts.push([...baseArgs, '-x', `http://127.0.0.1:${MIXED_PORT}`, url]);
    attempts.push([...baseArgs, '--noproxy', '*', url]);
  }
  let lastErr = null;
  for (const args of attempts) {
    try {
      const { stdout } = await execFileAsync('curl.exe', args, { windowsHide: true, timeout: 18000, maxBuffer: 4 * 1024 * 1024 });
      return JSON.parse(String(stdout || '').trim());
    } catch (e) {
      lastErr = e;
    }
  }
  throw lastErr || new Error('请求更新源失败');
}

function getUpdateSources() {
  const sources = [];
  const custom = loadJson(UPDATE_CONFIG_JSON, null);
  if (custom && custom.repo) {
    sources.push({
      provider: String(custom.provider || 'gitea').toLowerCase(),
      apiBase: String(custom.apiBase || '').replace(/\/+$/, ''),
      repo: String(custom.repo).trim(),
      useProxy: custom.useProxy === undefined ? false : custom.useProxy,
      label: String(custom.label || (custom.provider === 'github' ? 'GitHub' : '私有镜像')),
    });
  }
  if (!sources.some((s) => s.provider === 'github' && s.repo === DEFAULT_GITHUB_REPO)) {
    sources.push({
      provider: 'github',
      apiBase: 'https://api.github.com',
      repo: DEFAULT_GITHUB_REPO,
      useProxy: 'auto',
      label: 'GitHub',
    });
  }
  return sources;
}

function isAllowedUpdateUrl(rawUrl) {
  try {
    const u = new URL(String(rawUrl || ''));
    if (u.protocol !== 'https:') return false;
    const host = u.hostname.toLowerCase();
    if (host === 'github.com' || host === 'api.github.com' || host === 'codeload.github.com') return true;
    const custom = loadJson(UPDATE_CONFIG_JSON, null);
    if (custom && custom.apiBase) {
      const cu = new URL(custom.apiBase);
      if (cu.protocol === 'https:' && cu.hostname.toLowerCase() === host) return true;
    }
  } catch {}
  return false;
}

export async function checkForUpdates(force = false) {
  const currentVersion = getCurrentVersion();
  if (!force && updateCheckCache && (Date.now() - updateCheckCache.checkedAt) < 10 * 60 * 1000) {
    return {
      ...updateCheckCache,
      currentVersion,
      hasUpdate: compareSemver(updateCheckCache.latestVersion, currentVersion) > 0,
    };
  }

  const sources = getUpdateSources();
  const errors = [];
  for (const src of sources) {
    try {
      let rel = null;
      if (src.provider === 'gitea' && src.apiBase) {
        try {
          rel = await fetchJsonWithCurl(`${src.apiBase}/api/v1/repos/${src.repo}/releases/latest`, src.useProxy);
        } catch {
          const list = await fetchJsonWithCurl(`${src.apiBase}/api/v1/repos/${src.repo}/releases?limit=1`, src.useProxy);
          if (Array.isArray(list) && list.length) rel = list[0];
        }
      } else {
        rel = await fetchJsonWithCurl(`https://api.github.com/repos/${src.repo}/releases/latest`, src.useProxy);
      }

      if (!rel || !rel.tag_name) continue;
      const tag = String(rel.tag_name).trim();
      const latestVersion = tag.replace(/^v/i, '');
      const downloadUrl = src.provider === 'gitea' && src.apiBase
        ? (rel.zipball_url || `${src.apiBase}/${src.repo}/archive/${encodeURIComponent(tag)}.zip`)
        : `https://github.com/${src.repo}/archive/refs/tags/${encodeURIComponent(tag)}.zip`;
      const releaseUrl = rel.html_url || (src.provider === 'gitea' && src.apiBase
        ? `${src.apiBase}/${src.repo}/releases/tag/${encodeURIComponent(tag)}`
        : `https://github.com/${src.repo}/releases/tag/${encodeURIComponent(tag)}`);

      const result = {
        ok: true,
        currentVersion,
        latestVersion,
        tag,
        hasUpdate: compareSemver(latestVersion, currentVersion) > 0,
        source: src.label,
        provider: src.provider,
        useProxy: src.useProxy,
        releaseName: String(rel.name || tag),
        releaseNotes: String(rel.body || '').trim(),
        releaseUrl,
        downloadUrl,
        publishedAt: String(rel.published_at || rel.created_at || ''),
        checkedAt: Date.now(),
      };
      updateCheckCache = result;
      return result;
    } catch (e) {
      errors.push(`${src.label}: ${e?.message || e}`);
    }
  }

  return {
    ok: false,
    currentVersion,
    latestVersion: currentVersion,
    hasUpdate: false,
    error: `检查更新失败（${errors.join('；')}）`,
    checkedAt: Date.now(),
  };
}

export async function applySelfUpdate(opts = {}) {
  const updaterScript = join(BASE_DIR, 'update-self.ps1');
  if (!existsSync(updaterScript)) {
    throw new Error('未找到 update-self.ps1，请先手动更新一次便携包');
  }

  let downloadUrl = String(opts?.downloadUrl || '').trim();
  let targetVersion = String(opts?.targetVersion || '').trim();
  let useProxy = opts?.useProxy;

  if (!downloadUrl) {
    const info = await checkForUpdates(true);
    if (!info.ok || !info.downloadUrl) throw new Error(info.error || '未能获取到更新下载地址');
    downloadUrl = info.downloadUrl;
    targetVersion = info.latestVersion;
    useProxy = info.useProxy;
  }

  if (!isAllowedUpdateUrl(downloadUrl)) {
    throw new Error('拒绝下载不受信任的更新地址');
  }

  const args = [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
    '-File', updaterScript,
    '-DownloadUrl', downloadUrl,
    '-TargetVersion', targetVersion,
    '-BaseDir', BASE_DIR,
    '-PluginDir', join(__dirname, '..', '..'),
  ];

  if (useProxy !== false && await testTcpPort('127.0.0.1', MIXED_PORT, 250)) {
    args.push('-ProxyUrl', `http://127.0.0.1:${MIXED_PORT}`);
  }

  const { stdout } = await execFileAsync('powershell.exe', args, { windowsHide: true, timeout: 100000, maxBuffer: 4 * 1024 * 1024 });
  const lines = String(stdout || '').trim().split(/\r?\n/).filter(Boolean);
  let parsed = null;
  for (let i = lines.length - 1; i >= 0; i--) {
    try { parsed = JSON.parse(lines[i]); break; } catch {}
  }
  if (!parsed) throw new Error('更新脚本未返回有效结果，请查看 auto-switch.log');
  if (!parsed.ok) throw new Error(parsed.message || '更新失败');

  updateCheckCache = null;
  const isWebConsole = process.env.__SP_IS_WEB_CONSOLE === '1';

  // Schedule clean detached restart of 19091 console + tray (NEVER touches mihomo-google.exe!)
  setTimeout(() => {
    const startVbs = join(BASE_DIR, '1-启动独立代理后台.vbs');
    const restartPs = isWebConsole
      ? `Start-Sleep -Milliseconds 1200; Start-Process wscript.exe -ArgumentList '"${startVbs}"' -WindowStyle Hidden`
      : `Get-NetTCPConnection -LocalPort ${WEB_CONSOLE_PORT} -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }; Start-Sleep -Milliseconds 900; Start-Process wscript.exe -ArgumentList '"${startVbs}"' -WindowStyle Hidden`;
    try {
      spawn('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', restartPs], {
        detached: true,
        stdio: 'ignore',
        windowsHide: true,
      }).unref();
    } catch {}
    if (isWebConsole) {
      setTimeout(() => process.exit(0), 250);
    }
  }, 800);

  return { ...parsed, isStandaloneConsole: isWebConsole };
}

export async function getCoreVersion(liveApiVersion = '', forceLive = false) {
  if (liveApiVersion) {
    const v = String(liveApiVersion).trim();
    const norm = v.startsWith('v') ? v : `v${v}`;
    coreVersionCache = { ts: Date.now(), version: norm };
    return norm;
  }
  if (!forceLive && coreVersionCache.version && (Date.now() - coreVersionCache.ts) < 10_000) {
    return coreVersionCache.version;
  }
  try {
    const rv = await mihomoApi('GET', '/version', null, 1200);
    if (rv && rv.version) {
      const v = String(rv.version).trim();
      const norm = v.startsWith('v') ? v : `v${v}`;
      coreVersionCache = { ts: Date.now(), version: norm };
      return norm;
    }
  } catch {}
  if (coreVersionCache.version && (Date.now() - coreVersionCache.ts) < 60_000) {
    return coreVersionCache.version;
  }
  if (existsSync(MIHOMO_EXE)) {
    try {
      const { stdout } = await execFileAsync(MIHOMO_EXE, ['-v'], { windowsHide: true, timeout: 4000 });
      const m = String(stdout || '').match(/(v?\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.]+)?)/);
      if (m) {
        const norm = m[1].startsWith('v') ? m[1] : `v${m[1]}`;
        coreVersionCache = { ts: Date.now(), version: norm };
        return norm;
      }
    } catch {}
  }
  return coreVersionCache.version || '';
}

function isAllowedCoreUpdateUrl(rawUrl) {
  try {
    const u = new URL(String(rawUrl || ''));
    if (u.protocol !== 'https:') return false;
    const host = u.hostname.toLowerCase();
    return host === 'github.com'
      || host === 'api.github.com'
      || host === 'objects.githubusercontent.com'
      || host === 'release-assets.githubusercontent.com';
  } catch {}
  return false;
}

function pickWindowsMihomoAsset(assets = [], tag = '') {
  const list = Array.isArray(assets) ? assets : [];
  const patterns = [
    /^mihomo-windows-amd64-compatible-v\d+\.\d+\.\d+.*\.zip$/i,
    /^mihomo-windows-amd64-v\d+\.\d+\.\d+\.zip$/i,
    /^mihomo-windows-amd64-v1-v\d+\.\d+\.\d+.*\.zip$/i,
  ];
  for (const re of patterns) {
    const hit = list.find((a) => re.test(String(a?.name || '')) && !/go12[0-9]/i.test(String(a?.name || '')));
    if (hit && hit.browser_download_url) return hit;
  }
  // Fallback if tag is prefixed/suffixed differently
  return list.find((a) => /^mihomo-windows-amd64/i.test(String(a?.name || '')) && /\.zip$/i.test(String(a?.name || '')) && !/go12[0-9]/i.test(String(a?.name || '')) && (!tag || String(a?.name || '').includes(tag))) || null;
}

export async function checkCoreUpdate(force = false) {
  const currentVersion = await getCoreVersion('', force);
  if (!force && coreUpdateCheckCache && (Date.now() - coreUpdateCheckCache.checkedAt) < 30 * 60 * 1000) {
    return {
      ...coreUpdateCheckCache,
      currentVersion,
      hasUpdate: Boolean(currentVersion && compareSemver(coreUpdateCheckCache.latestVersion, currentVersion) > 0),
    };
  }

  try {
    const rel = await fetchJsonWithCurl(`https://api.github.com/repos/${MIHOMO_CORE_REPO}/releases/latest`, 'auto');
    if (!rel || !rel.tag_name) throw new Error('上游未返回有效版本信息');
    const tag = String(rel.tag_name).trim();
    const latestVersion = tag.startsWith('v') ? tag : `v${tag}`;
    const asset = pickWindowsMihomoAsset(rel.assets, tag);
    const shaMatch = String(asset?.digest || '').match(/^sha256:([0-9a-f]{64})$/i);
    const result = {
      ok: true,
      currentVersion,
      latestVersion,
      tag,
      hasUpdate: Boolean(currentVersion && compareSemver(latestVersion, currentVersion) > 0),
      source: 'MetaCubeX/mihomo',
      assetName: String(asset?.name || ''),
      assetSize: Number(asset?.size || 0),
      expectedSha256: shaMatch ? shaMatch[1] : '',
      downloadUrl: String(asset?.browser_download_url || ''),
      releaseUrl: String(rel.html_url || `https://github.com/${MIHOMO_CORE_REPO}/releases/tag/${encodeURIComponent(tag)}`),
      releaseNotes: String(rel.body || '').trim(),
      publishedAt: String(rel.published_at || ''),
      checkedAt: Date.now(),
    };
    coreUpdateCheckCache = result;
    return result;
  } catch (e) {
    return {
      ok: false,
      currentVersion,
      latestVersion: currentVersion,
      hasUpdate: false,
      error: `检查 Mihomo 内核更新失败: ${e?.message || e}`,
      checkedAt: Date.now(),
    };
  }
}

export async function applyCoreUpdate(opts = {}) {
  const updaterScript = join(BASE_DIR, 'update-core.ps1');
  if (!existsSync(updaterScript)) {
    throw new Error('未找到 update-core.ps1，请先升级 Smart Proxy 插件或手动更新内核');
  }

  let downloadUrl = String(opts?.downloadUrl || '').trim();
  let targetVersion = String(opts?.targetVersion || '').trim();
  let expectedSha256 = String(opts?.expectedSha256 || '').trim();

  if (!downloadUrl) {
    const info = await checkCoreUpdate(true);
    if (!info.ok || !info.downloadUrl) throw new Error(info.error || '未能获取到内核下载地址');
    downloadUrl = info.downloadUrl;
    targetVersion = info.latestVersion;
    expectedSha256 = info.expectedSha256 || '';
  }

  if (!isAllowedCoreUpdateUrl(downloadUrl)) {
    throw new Error('拒绝下载不受信任的内核地址');
  }

  const args = [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
    '-File', updaterScript,
    '-DownloadUrl', downloadUrl,
    '-TargetVersion', targetVersion,
    '-BaseDir', BASE_DIR,
  ];
  if (/^[0-9a-f]{64}$/i.test(expectedSha256)) {
    args.push('-ExpectedSha256', expectedSha256);
  }
  if (await testTcpPort('127.0.0.1', MIXED_PORT, 250)) {
    args.push('-ProxyUrl', `http://127.0.0.1:${MIXED_PORT}`);
  }

  const { stdout } = await execFileAsync('powershell.exe', args, { windowsHide: true, timeout: 160000, maxBuffer: 4 * 1024 * 1024 });
  const lines = String(stdout || '').trim().split(/\r?\n/).filter(Boolean);
  let parsed = null;
  for (let i = lines.length - 1; i >= 0; i--) {
    try { parsed = JSON.parse(lines[i]); break; } catch {}
  }
  if (!parsed) throw new Error('内核更新脚本未返回有效结果，请查看 auto-switch.log');
  if (!parsed.ok) throw new Error(parsed.message || '内核更新失败');

  coreUpdateCheckCache = null;
  coreVersionCache = { ts: Date.now(), version: String(parsed.toVersion || targetVersion) };
  await probeAll(false).catch(() => {});
  return parsed;
}

export function getModeState() {
  const raw = loadJson(MODE_JSON, {});
  return {
    mode: raw?.mode || 'auto',
    lockedProxy: raw?.lockedProxy || '',
    lifecycle: raw?.lifecycle === 'always-on' ? 'always-on' : 'on-demand',
    tunMode: Boolean(raw?.tunMode),
    geminiPac: Boolean(raw?.geminiPac),
  };
}

export function generateGeminiPacScript(fallbackProxy = '') {
  const fb = normalizeSystemProxyHostPort(fallbackProxy);
  const fallbackReturn = fb ? `PROXY ${fb}; DIRECT` : 'DIRECT';
  return [
    `// Generated by Smart Proxy for Antigravity (Gemini / Google scoped PAC; fallback=${fallbackReturn})`,
    'function FindProxyForURL(url, host) {',
    '  var h = (host || "").toLowerCase();',
    '  if (!h || isPlainHostName(h) || h === "localhost" || h === "127.0.0.1" || h === "::1" ||',
    '      shExpMatch(h, "192.168.*") || shExpMatch(h, "10.*") ||',
    '      shExpMatch(h, "172.1[6-9].*") || shExpMatch(h, "172.2[0-9].*") || shExpMatch(h, "172.3[0-1].*")) {',
    '    return "DIRECT";',
    '  }',
    '  var domains = [',
    '    "google.com",',
    '    "google.com.hk",',
    '    "googleapis.com",',
    '    "gstatic.com",',
    '    "googleusercontent.com",',
    '    "ggpht.com",',
    '    "gvt1.com",',
    '    "gvt2.com",',
    '    "recaptcha.net",',
    '    "antigravity.google"',
    '  ];',
    '  for (var i = 0; i < domains.length; i++) {',
    '    var d = domains[i];',
    '    if (h === d || dnsDomainIs(h, "." + d)) {',
    `      return "PROXY 127.0.0.1:${MIXED_PORT}; DIRECT";`,
    '    }',
    '  }',
    `  return "${fallbackReturn}";`,
    '}',
    '',
  ].join('\r\n');
}

function normalizeSystemProxyHostPort(rawServer) {
  const raw = String(rawServer || '').trim();
  if (!raw) return '';
  let candidate = raw;
  if (raw.includes('=')) {
    const parts = raw.split(';').map((s) => s.trim()).filter(Boolean);
    const pick = parts.find((p) => /^https?=/i.test(p)) || parts[0] || '';
    candidate = pick.replace(/^[a-z0-9]+=/i, '').trim();
  }
  candidate = candidate.replace(/^https?:\/\//i, '').replace(/\/.*$/, '').trim();
  const m = candidate.match(/^([a-zA-Z0-9.-]+):(\d{1,5})$/);
  if (!m) return '';
  const host = m[1];
  const port = Number(m[2]);
  if (!port || port < 1 || port > 65535) return '';
  if ((host === '127.0.0.1' || host.toLowerCase() === 'localhost') && port === MIXED_PORT) return '';
  return `${host}:${port}`;
}

async function resolveActiveFallbackProxy(systemProxyEnabled, proxyServer) {
  if (!systemProxyEnabled) return '';
  const hp = normalizeSystemProxyHostPort(proxyServer);
  if (!hp) return '';
  const idx = hp.lastIndexOf(':');
  const host = hp.slice(0, idx);
  const port = Number(hp.slice(idx + 1));
  if (host === '127.0.0.1' || host.toLowerCase() === 'localhost') {
    const alive = await testTcpPort('127.0.0.1', port, 120);
    if (!alive) return '';
  }
  return hp;
}

export async function getDynamicGeminiPacScript() {
  const st = await getGeminiPacStatus(true);
  const fb = await resolveActiveFallbackProxy(st.systemProxyEnabled, st.systemProxyServer);
  return generateGeminiPacScript(fb);
}

function isOwnedPacUrl(urlStr) {
  return String(urlStr || '').trim().toLowerCase().startsWith(GEMINI_PAC_URL.toLowerCase());
}

let geminiPacCache = { ts: 0, value: null };
let geminiPacTransitioning = false;
let pacGuardTimer = null;
let lastPacGuardSysKey = '';

export async function getGeminiPacStatus(force = false) {
  const configured = Boolean(getModeState().geminiPac);
  if (!force && geminiPacCache.value && (Date.now() - geminiPacCache.ts) < 4000) {
    return { ...geminiPacCache.value, configured };
  }
  let currentAutoConfigUrl = '';
  let systemProxyEnabled = false;
  let systemProxyServer = '';
  try {
    const { stdout } = await execFileAsync('reg.exe', [
      'query', 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings',
    ], { windowsHide: true, timeout: 2500 });
    const text = String(stdout || '');
    const mPac = text.match(/^\s*AutoConfigURL\s+REG_\w+\s+(.+?)\s*$/mi);
    if (mPac) currentAutoConfigUrl = mPac[1].trim();
    const mEn = text.match(/^\s*ProxyEnable\s+REG_DWORD\s+0x([0-9a-f]+)/mi);
    if (mEn) systemProxyEnabled = parseInt(mEn[1], 16) !== 0;
    const mSrv = text.match(/^\s*ProxyServer\s+REG_\w+\s+(.+?)\s*$/mi);
    if (mSrv) systemProxyServer = mSrv[1].trim();
  } catch {}
  const active = isOwnedPacUrl(currentAutoConfigUrl);
  const conflictOtherPac = (currentAutoConfigUrl && !active) ? currentAutoConfigUrl : '';
  const fallbackProxy = active ? await resolveActiveFallbackProxy(systemProxyEnabled, systemProxyServer) : '';
  const value = {
    configured,
    active,
    pacUrl: GEMINI_PAC_URL,
    currentAutoConfigUrl,
    conflictOtherPac,
    systemProxyEnabled,
    systemProxyServer,
    fallbackProxy,
  };
  geminiPacCache = { ts: Date.now(), value };
  return value;
}

async function applyWindowsPacRegistry(enable, { cacheBust = false } = {}) {
  const targetPacUrl = cacheBust ? `${GEMINI_PAC_URL}?v=${Date.now()}` : GEMINI_PAC_URL;
  const ps = `
$ErrorActionPreference = 'Stop'
$regPath = 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings'
$pacBase = ${JSON.stringify(GEMINI_PAC_URL)}
$pacUrl = ${JSON.stringify(targetPacUrl)}
$enable = ${enable ? '$true' : '$false'}
$cur = ''
try {
  $p = Get-ItemProperty -Path $regPath -Name AutoConfigURL -ErrorAction SilentlyContinue
  if ($p -and $p.AutoConfigURL) { $cur = [string]$p.AutoConfigURL }
} catch {}
$isOwned = $cur -and $cur.Trim().ToLowerInvariant().StartsWith($pacBase.ToLowerInvariant())

if ($enable) {
  if ($cur -and -not $isOwned) {
    throw "检测到系统已配置其他自动代理脚本 ($cur)，已中止修改以免覆盖"
  }
  Set-ItemProperty -Path $regPath -Name AutoConfigURL -Value $pacUrl -Type String
} else {
  if ($isOwned) {
    Remove-ItemProperty -Path $regPath -Name AutoConfigURL -ErrorAction SilentlyContinue
  }
}

try {
  Add-Type -MemberDefinition '[DllImport("wininet.dll", SetLastError=true)] public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);' -Name WinInet -Namespace SpPac -ErrorAction SilentlyContinue | Out-Null
  [SpPac.WinInet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
  [SpPac.WinInet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
} catch {}
Write-Output 'OK'
`;
  await execFileAsync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', ps], { windowsHide: true, timeout: 12000 });
  geminiPacCache = { ts: 0, value: null };
}

export async function cleanupGeminiPacIfOwned() {
  geminiPacTransitioning = true;
  try {
    await applyWindowsPacRegistry(false);
  } catch {} finally {
    geminiPacTransitioning = false;
  }
}

export async function syncGeminiPacOnStartup(reason = 'startup') {
  if (geminiPacTransitioning || lifecycleShuttingDown) return;
  const { geminiPac } = getModeState();
  if (!geminiPac) return;
  try {
    const st = await getGeminiPacStatus(true);
    const curSysKey = `${st.systemProxyEnabled ? '1' : '0'}|${normalizeSystemProxyHostPort(st.systemProxyServer)}`;
    if (!st.active && !st.conflictOtherPac) {
      geminiPacTransitioning = true;
      try {
        await applyWindowsPacRegistry(true, { cacheBust: true });
      } finally {
        geminiPacTransitioning = false;
      }
      lastPacGuardSysKey = curSysKey;
      appendLog(reason === 'guard'
        ? `[哈基米PAC自愈] 检测到系统 PAC 被清空（如关闭 Clash），已自动恢复 17897 分流`
        : `[哈基米PAC] 已自动恢复本地 PAC 分流 (${GEMINI_PAC_URL} -> 127.0.0.1:${MIXED_PORT})`);
    } else if (st.active && lastPacGuardSysKey && curSysKey !== lastPacGuardSysKey) {
      geminiPacTransitioning = true;
      try {
        await applyWindowsPacRegistry(true, { cacheBust: true });
      } finally {
        geminiPacTransitioning = false;
      }
      lastPacGuardSysKey = curSysKey;
      const fb = await resolveActiveFallbackProxy(st.systemProxyEnabled, st.systemProxyServer);
      appendLog(fb
        ? `[哈基米PAC联动] 检测到系统代理开启 (${fb})，已自动刷新 PAC（Google 走 17897，其余转交 ${fb}）`
        : '[哈基米PAC联动] 检测到系统代理已关闭，已刷新 PAC（Google 走 17897，其余直连）');
    } else if (st.active) {
      lastPacGuardSysKey = curSysKey;
    }
  } catch {}
}

export function startGeminiPacGuard() {
  if (pacGuardTimer || process.env.__SP_IS_WEB_CONSOLE !== '1') return;
  let busy = false;
  const tick = async () => {
    if (busy || geminiPacTransitioning || lifecycleShuttingDown) return;
    if (!getModeState().geminiPac) {
      lastPacGuardSysKey = '';
      return;
    }
    busy = true;
    try {
      await syncGeminiPacOnStartup('guard');
    } finally {
      busy = false;
    }
  };
  pacGuardTimer = setInterval(() => { tick().catch(() => {}); }, 5000);
}

export function stopGeminiPacGuard() {
  if (pacGuardTimer) {
    clearInterval(pacGuardTimer);
    pacGuardTimer = null;
  }
}

export async function applyGeminiPacMode(enable, { forceRefresh = false } = {}) {
  const target = Boolean(enable);
  geminiPacTransitioning = true;
  try {
    const cur = getModeState();
    if (!target) {
      // Persist disabled state FIRST so the 5s PAC guard never races to re-enable it
      saveJson(MODE_JSON, { ...cur, geminiPac: false });
      lastPacGuardSysKey = '';
      await applyWindowsPacRegistry(false);
    } else {
      const consoleUp = process.env.__SP_IS_WEB_CONSOLE === '1' || await testTcpPort('127.0.0.1', WEB_CONSOLE_PORT, 400);
      if (!consoleUp) {
        await ensureStandaloneConsole();
        await new Promise((r) => setTimeout(r, 700));
      }
      await applyWindowsPacRegistry(true, { cacheBust: true });
      saveJson(MODE_JSON, { ...cur, geminiPac: true });
    }
  } finally {
    geminiPacTransitioning = false;
  }
  const st = await getGeminiPacStatus(true);
  if (target) {
    lastPacGuardSysKey = `${st.systemProxyEnabled ? '1' : '0'}|${normalizeSystemProxyHostPort(st.systemProxyServer)}`;
  }
  appendLog(target
    ? (forceRefresh
      ? `[哈基米PAC] 已刷新本地 PAC 分流 (${GEMINI_PAC_URL} -> 127.0.0.1:${MIXED_PORT}${st.fallbackProxy ? '，其余联动 ' + st.fallbackProxy : '，其余直连'})`
      : `[哈基米PAC] 已开启 Google/Gemini 域名本地 PAC 分流 (${GEMINI_PAC_URL} -> 127.0.0.1:${MIXED_PORT}${st.fallbackProxy ? '，其余联动 ' + st.fallbackProxy : '，其余直连'})`)
    : '[哈基米PAC] 已关闭本地 PAC 分流并恢复 Windows 自动代理设置');
  return st;
}

export function findGeminiDesktopExe() {
  const localAppData = process.env.LOCALAPPDATA || '';
  if (!localAppData) return '';
  const rootDir = join(localAppData, 'Google', 'Gemini');
  const direct = join(rootDir, 'Gemini.exe');
  if (existsSync(direct)) return direct;
  return '';
}

let geminiProcCache = { ts: 0, running: false };
async function checkGeminiDesktopState(force = false) {
  const exePath = findGeminiDesktopExe();
  const installed = Boolean(exePath);
  if (!installed) return { installed: false, running: false, exePath: '' };
  if (!force && (Date.now() - geminiProcCache.ts) < 6000) {
    return { installed: true, running: geminiProcCache.running, exePath };
  }
  let running = false;
  try {
    const { stdout } = await execFileAsync('tasklist.exe', ['/FI', 'IMAGENAME eq Gemini.exe', '/NH'], { windowsHide: true, timeout: 2500 });
    running = /Gemini\.exe/i.test(String(stdout || ''));
  } catch {}
  geminiProcCache = { ts: Date.now(), running };
  return { installed: true, running, exePath };
}

export async function launchOrRestartGemini(restartIfRunning = true) {
  const exePath = findGeminiDesktopExe();
  if (!exePath) {
    throw new Error('未检测到 Gemini Windows 桌面端（%LOCALAPPDATA%\\Google\\Gemini\\Gemini.exe）');
  }

  // Delegate to standalone 19091 console when called from Antigravity Sidecar so Gemini.exe lives outside Antigravity's Job Object
  if (process.env.__SP_IS_WEB_CONSOLE !== '1') {
    try {
      const payload = JSON.stringify({ restart: Boolean(restartIfRunning) });
      const delegated = await new Promise((resolve, reject) => {
        const req = httpRequest({
          hostname: '127.0.0.1',
          port: WEB_CONSOLE_PORT,
          path: '/api/launch-gemini',
          method: 'POST',
          timeout: 20000,
          headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) },
        }, (res) => {
          const chunks = [];
          res.on('data', (c) => chunks.push(c));
          res.on('end', () => {
            const raw = Buffer.concat(chunks).toString('utf-8');
            if (res.statusCode >= 200 && res.statusCode < 300) {
              try { resolve(JSON.parse(raw)); } catch { resolve({ ok: true, delegated: true }); }
            } else {
              reject(new Error(raw || `HTTP ${res.statusCode}`));
            }
          });
        });
        req.on('timeout', () => req.destroy(new Error('timeout')));
        req.on('error', reject);
        req.write(payload);
        req.end();
      });
      if (delegated) {
        geminiProcCache = { ts: 0, running: true };
        return delegated;
      }
    } catch {}
  }

  // 1. Ensure 17897 Mihomo core is running
  const proxyUp = await testTcpPort('127.0.0.1', MIXED_PORT, 300);
  if (!proxyUp) {
    await execFileAsync('wscript.exe', [join(BASE_DIR, '1-启动独立代理后台.vbs')], { windowsHide: true, timeout: 10000 }).catch(() => {});
    await new Promise((r) => setTimeout(r, 1500));
  }

  // 2. Ensure & force-refresh local PAC + broadcast WinINet refresh
  const pacState = await applyGeminiPacMode(true, { forceRefresh: true });

  // 3. Optionally restart running Gemini so it reloads immediately with fresh PAC (NEVER inject CLI flags into Gemini.exe!)
  const before = await checkGeminiDesktopState(true);
  let restarted = false;
  if (before.running && restartIfRunning) {
    restarted = true;
    await execFileAsync('taskkill.exe', ['/F', '/IM', 'Gemini.exe'], { windowsHide: true, timeout: 5000 }).catch(() => {});
    await execFileAsync('taskkill.exe', ['/F', '/IM', 'GeminiAppLauncher.exe'], { windowsHide: true, timeout: 5000 }).catch(() => {});
    for (let i = 0; i < 12; i++) {
      await new Promise((r) => setTimeout(r, 250));
      const cur = await checkGeminiDesktopState(true);
      if (!cur.running) break;
    }
    await new Promise((r) => setTimeout(r, 350));
  }

  // 4. Launch official unmodified Gemini.exe
  if (!before.running || restarted) {
    spawn(exePath, [], {
      detached: true,
      stdio: 'ignore',
      windowsHide: false,
    }).unref();
  }

  geminiProcCache = { ts: 0, running: true };
  appendLog(restarted
    ? '[哈基米启动] 已刷新 PAC 分流并重启 Gemini 桌面端（原生无参启动）'
    : '[哈基米启动] 已刷新 PAC 分流并启动 Gemini 桌面端（原生无参启动）');
  return { ok: true, restarted, pacState };
}

function getStartupLnkPath() {
  return join(process.env.APPDATA || '', 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup', 'SmartProxy-AutoStart.lnk');
}

export async function applyLifecycleMode(targetMode) {
  const lifecycle = targetMode === 'always-on' ? 'always-on' : 'on-demand';
  const cur = getModeState();
  saveJson(MODE_JSON, { ...cur, lifecycle });

  const ps = `
$ErrorActionPreference = 'SilentlyContinue'
$baseDir = ${JSON.stringify(BASE_DIR)}
$lifecycle = ${JSON.stringify(lifecycle)}
$startupDir = [Environment]::GetFolderPath('Startup')
$startLnk = if ($startupDir) { Join-Path $startupDir 'SmartProxy-AutoStart.lnk' } else { '' }
$taskXmlPath = Join-Path $baseDir 'task-autoswitch.xml'
$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

$logonBlock = if ($lifecycle -eq 'always-on') {
  "    <LogonTrigger><Enabled>true</Enabled><UserId>$currentUser</UserId></LogonTrigger>\`r\`n"
} else {
  ""
}

$taskXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Smart Proxy v2.0 ($lifecycle) network auto-switch and shortcut self-heal</Description>
  </RegistrationInfo>
  <Triggers>
$logonBlock    <EventTrigger><Enabled>true</Enabled><Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational"&gt;&lt;Select Path="Microsoft-Windows-NetworkProfile/Operational"&gt;*[System[(EventID=10000 or EventID=10001)]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription></EventTrigger>
    <EventTrigger><Enabled>true</Enabled><Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="System"&gt;&lt;Select Path="System"&gt;*[System[Provider[@Name='Microsoft-Windows-Power-Troubleshooter'] and (EventID=1)]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription></EventTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author"><UserId>$currentUser</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <ExecutionTimeLimit>PT2M</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>wscript.exe</Command>
      <Arguments>"$baseDir\\auto-switch.vbs"</Arguments>
      <WorkingDirectory>$baseDir</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@

if ($lifecycle -eq 'on-demand') {
  if ($startLnk -and (Test-Path $startLnk)) { Remove-Item $startLnk -Force -ErrorAction SilentlyContinue }
  [System.IO.File]::WriteAllText($taskXmlPath, $taskXml, [System.Text.Encoding]::Unicode)
  & schtasks.exe /Create /TN "ClashGoogle-AutoSwitch" /XML $taskXmlPath /F 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    & schtasks.exe /Delete /TN "ClashGoogle-AutoSwitch" /F 2>$null | Out-Null
  }
} else {
  if ($startupDir -and (Test-Path $startupDir)) {
    $wsh = New-Object -ComObject WScript.Shell
    $sc = $wsh.CreateShortcut($startLnk)
    $sc.TargetPath = "C:\\Windows\\System32\\wscript.exe"
    $sc.Arguments = "\`"$(Join-Path $baseDir '1-启动独立代理后台.vbs')\`""
    $sc.WorkingDirectory = $baseDir
    $trayIcon = Join-Path $baseDir 'smart-proxy-tray.exe'
    if (Test-Path $trayIcon) { $sc.IconLocation = "$trayIcon,0" }
    $sc.Save()
  }
  [System.IO.File]::WriteAllText($taskXmlPath, $taskXml, [System.Text.Encoding]::Unicode)
  & schtasks.exe /Create /TN "ClashGoogle-AutoSwitch" /XML $taskXmlPath /F 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    $logonOnlyXml = $taskXml -replace '(?s)<EventTrigger>.*?</EventTrigger>', ''
    [System.IO.File]::WriteAllText($taskXmlPath, $logonOnlyXml, [System.Text.Encoding]::Unicode)
    & schtasks.exe /Create /TN "ClashGoogle-AutoSwitch" /XML $taskXmlPath /F 2>$null | Out-Null
  }
}
Write-Output "OK:$lifecycle"
`;
  await execFileAsync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', ps], { windowsHide: true, timeout: 15000 }).catch(() => {});
  appendLog(lifecycle === 'on-demand'
    ? '[运行模式] 已切换为「仅随 Antigravity 按需启停」（关闭开机自启；退出 Antigravity 25 秒后自动关闭独立代理与托盘）'
    : '[运行模式] 已切换为「开机常驻后台」（已开启开机自启与全天候守护）');
  return lifecycle;
}

let lifecycleTimer = null;
let lifecycleShuttingDown = false;
export function startLifecycleMonitor() {
  if (lifecycleTimer) return;
  let sawAgy = false;
  let agyGoneSince = 0;

  const tick = async () => {
    if (lifecycleShuttingDown) return;
    const { lifecycle } = getModeState();
    if (lifecycle !== 'on-demand') {
      agyGoneSince = 0;
      return;
    }
    let agyRunning = false;
    let updaterRunning = false;
    try {
      const { stdout } = await execFileAsync('tasklist.exe', ['/NH'], { windowsHide: true, timeout: 3000 });
      agyRunning = /^Antigravity\.exe\b/im.test(stdout);
      updaterRunning = /^(AntigravitySetup|AntigravityUserSetup|is-[A-Z0-9]+\.tmp|Update\.exe)/im.test(stdout);
    } catch {
      return;
    }

    if (agyRunning) {
      if (sawAgy && agyGoneSince > 0) {
        // Antigravity restarted (e.g. after official auto-update): auto-repair shortcuts immediately
        repairShortcuts().catch(() => {});
        agyProcCache = { ts: 0, running: true, hooked: false };
      }
      sawAgy = true;
      agyGoneSince = 0;
      return;
    }

    if (!sawAgy) return;
    if (updaterRunning) {
      // Official installer is currently unpacking an update: keep Smart Proxy alive!
      agyGoneSince = Date.now();
      return;
    }
    if (!agyGoneSince) {
      agyGoneSince = Date.now();
      return;
    }
    if (Date.now() - agyGoneSince < 60_000) return;

    lifecycleShuttingDown = true;
    stopGeminiPacGuard();
    clearInterval(lifecycleTimer);
    lifecycleTimer = null;
    if (watchdogTimer) { clearInterval(watchdogTimer); watchdogTimer = null; }

    appendLog('[按需随行] 检测到 Antigravity 已退出，自动关闭独立代理内核、控制台与任务栏图标');
    await cleanupGeminiPacIfOwned().catch(() => {});
    try { writeFileSync(TRAY_EXIT_SIGNAL, String(Date.now()), 'utf-8'); } catch {}
    await execFileAsync('taskkill.exe', ['/F', '/IM', 'mihomo-google.exe'], { windowsHide: true }).catch(() => {});
    await new Promise((r) => setTimeout(r, 2500));
    await execFileAsync('taskkill.exe', ['/F', '/IM', 'smart-proxy-tray.exe'], { windowsHide: true }).catch(() => {});
    try { if (existsSync(TRAY_EXIT_SIGNAL)) unlinkSync(TRAY_EXIT_SIGNAL); } catch {}
    process.exit(0);
  };

  setTimeout(() => tick().catch(() => {}), 3000);
  lifecycleTimer = setInterval(() => tick().catch(() => {}), 10_000);
}

export function loadNodes() {
  return loadJson(NODES_JSON, []).filter((n) => !n.fromSub);
}

export function mihomoApi(method, path, bodyObj = null, timeoutMs = 3500) {
  return new Promise((resolve, reject) => {
    const payload = bodyObj ? Buffer.from(JSON.stringify(bodyObj), 'utf-8') : null;
    const req = httpRequest({
      hostname: '127.0.0.1',
      port: API_PORT,
      path,
      method,
      timeout: timeoutMs,
      headers: payload ? {
        'Content-Type': 'application/json; charset=utf-8',
        'Content-Length': payload.length,
      } : {},
    }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const raw = Buffer.concat(chunks).toString('utf-8');
        if (res.statusCode >= 400) return reject(new Error(`HTTP ${res.statusCode}: ${raw}`));
        if (!raw.trim()) return resolve({});
        try { resolve(JSON.parse(raw)); } catch { resolve({ raw }); }
      });
    });
    req.on('timeout', () => { req.destroy(new Error('timeout')); });
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

function testTcpPort(host, port, timeoutMs = 400) {
  return new Promise((resolve) => {
    const sock = createConnection({ host, port });
    let done = false;
    const finish = (ok) => {
      if (done) return;
      done = true;
      try { sock.destroy(); } catch {}
      resolve(ok);
    };
    sock.setTimeout(timeoutMs);
    sock.once('connect', () => finish(true));
    sock.once('timeout', () => finish(false));
    sock.once('error', () => finish(false));
  });
}

async function verifyProxyReachesGoogle(port, timeoutSec = 3) {
  try {
    const { stdout } = await execFileAsync('curl.exe', [
      '-o', 'NUL', '-s',
      '--max-time', String(timeoutSec),
      '-x', `http://127.0.0.1:${port}`,
      '--ssl-no-revoke',
      '-w', '%{http_code}',
      'https://www.google.com/generate_204',
    ], { windowsHide: true, timeout: (timeoutSec + 2) * 1000 });
    return String(stdout || '').trim() === '204';
  } catch {
    return false;
  }
}

export async function detectHostProxy() {
  // 1. Check Windows system proxy first (excluding 17897 itself)
  try {
    const { stdout } = await execFileAsync('reg.exe', [
      'query',
      'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings',
      '/v', 'ProxyEnable',
    ], { windowsHide: true, timeout: 2000 });
    if (/0x1\b/i.test(stdout)) {
      const { stdout: srvOut } = await execFileAsync('reg.exe', [
        'query',
        'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings',
        '/v', 'ProxyServer',
      ], { windowsHide: true, timeout: 2000 });
      const m = srvOut.match(/ProxyServer\s+REG_SZ\s+([^\r\n]+)/i);
      if (m) {
        const raw = m[1].trim();
        const pm = raw.match(/(?:https?:\/\/)?(127\.0\.0\.1|localhost):(\d+)/i);
        if (pm) {
          const port = Number(pm[2]);
          if (port && port !== MIXED_PORT && await testTcpPort('127.0.0.1', port) && await verifyProxyReachesGoogle(port, 3)) {
            return { host: '127.0.0.1', port, source: `系统代理(${port})` };
          }
        }
      }
    }
  } catch {}

  // 2. Probe common local proxy ports and verify real Google 204 reachability
  const commonPorts = [
    { port: 7897, label: 'Clash Verge(7897)' },
    { port: 7890, label: 'Clash(7890)' },
    { port: 10809, label: 'v2rayN(10809)' },
    { port: 10808, label: 'v2rayN(10808)' },
    { port: 2081, label: 'Nekoray(2081)' },
    { port: 7891, label: 'Clash(7891)' },
  ];
  for (const item of commonPorts) {
    if (await testTcpPort('127.0.0.1', item.port, 300) && await verifyProxyReachesGoogle(item.port, 3)) {
      return { host: '127.0.0.1', port: item.port, source: item.label };
    }
  }
  return null;
}

export function buildYaml(nodes, subs = loadSubs(), hostRelay = null, options = {}) {
  mkdirSync(PROVIDERS_DIR, { recursive: true });
  const activeSub = subs.find((s) => s.enabled && s.url);

  const effectiveProxies = [...nodes];
  const useRelay = nodes.length === 0 && !activeSub && hostRelay && hostRelay.port;

  const proxyBlocks = effectiveProxies.map((n) => {
    const lines = [
      `  - name: ${JSON.stringify(n.name)}`,
      `    type: ${n.type}`,
      `    server: ${n.server}`,
      `    port: ${n.port}`,
    ];
    if (n.type === 'trojan') {
      lines.push(`    password: ${JSON.stringify(n.password)}`);
      lines.push(`    udp: ${n.udp !== false}`);
      if (n.sni) lines.push(`    sni: ${n.sni}`);
      if (Array.isArray(n.alpn) && n.alpn.length) {
        lines.push(`    alpn:`);
        n.alpn.forEach((a) => lines.push(`      - ${JSON.stringify(a)}`));
      }
      if (n.clientFingerprint) lines.push(`    client-fingerprint: ${n.clientFingerprint}`);
      lines.push(`    skip-cert-verify: ${Boolean(n.skipCertVerify)}`);
      if (n.network === 'ws') {
        lines.push(`    network: ws`);
        lines.push(`    ws-opts:`);
        lines.push(`      path: ${JSON.stringify(n.wsPath || '/')}`);
        if (n.wsHost) {
          lines.push(`      headers:`);
          lines.push(`        Host: ${JSON.stringify(n.wsHost)}`);
        }
      }
    } else if (n.type === 'vless') {
      lines.push(`    uuid: ${JSON.stringify(n.uuid)}`);
      lines.push(`    udp: true`);
      lines.push(`    tls: ${n.tls !== false}`);
      if (n.flow) lines.push(`    flow: ${n.flow}`);
      if (n.sni) lines.push(`    servername: ${n.sni}`);
      if (n.clientFingerprint) lines.push(`    client-fingerprint: ${n.clientFingerprint}`);
      if (n.realityPublicKey) {
        lines.push(`    reality-opts:`);
        lines.push(`      public-key: ${n.realityPublicKey}`);
        if (n.realityShortId) lines.push(`      short-id: ${JSON.stringify(n.realityShortId)}`);
      }
      if (n.network === 'ws') {
        lines.push(`    network: ws`);
        lines.push(`    ws-opts:`);
        lines.push(`      path: ${JSON.stringify(n.wsPath || '/')}`);
        if (n.wsHost) {
          lines.push(`      headers:`);
          lines.push(`        Host: ${JSON.stringify(n.wsHost)}`);
        }
      }
    } else if (n.type === 'ss') {
      lines.push(`    cipher: ${n.cipher}`);
      lines.push(`    password: ${JSON.stringify(n.password)}`);
      lines.push(`    udp: true`);
    }
    return lines.join('\n');
  });

  if (useRelay) {
    proxyBlocks.push([
      `  - name: ${JSON.stringify(RELAY_NODE_NAME)}`,
      `    type: http`,
      `    server: ${hostRelay.host || '127.0.0.1'}`,
      `    port: ${hostRelay.port}`,
    ].join('\n'));
  }

  const proxyLines = proxyBlocks.length ? `\n${proxyBlocks.join('\n\n')}` : ' []';

  let providerBlock = '';
  let fallbackGroupBlock = '';
  let useProviderInMain = '';
  const mainProxies = [...nodes.map((n) => `      - ${JSON.stringify(n.name)}`)];
  if (useRelay) mainProxies.push(`      - ${JSON.stringify(RELAY_NODE_NAME)}`);

  if (activeSub) {
    mainProxies.push(`      - ${JSON.stringify(FALLBACK_GROUP)}`);
    mainProxies.push(`      - "DIRECT"`);
    useProviderInMain = `    use:\n      - sub_active\n`;
    providerBlock = `
proxy-providers:
  sub_active:
    type: http
    url: ${JSON.stringify(activeSub.url)}
    path: ./providers/${activeSub.id}.yaml
    interval: 43200
    filter: '${SUB_FILTER_REGEX}'
    exclude-filter: '${SUB_EXCLUDE_REGEX}'
    override:
      additional-prefix: "[订阅] "
    health-check:
      enable: true
      url: https://www.google.com/generate_204
      interval: 600
`;
    fallbackGroupBlock = `
  - name: ${JSON.stringify(FALLBACK_GROUP)}
    type: url-test
    use:
      - sub_active
    url: https://www.google.com/generate_204
    interval: 600
    tolerance: 80
`;
  } else {
    mainProxies.push(`      - "DIRECT"`);
  }

  const tunMode = options.tunMode !== undefined ? Boolean(options.tunMode) : Boolean(getModeState().tunMode);

  if (tunMode) {
    return `# Generated by Smart Proxy Plugin v2.0 (Google TUN Mode)
mixed-port: ${MIXED_PORT}
bind-address: 127.0.0.1
allow-lan: false
mode: rule
log-level: warning
ipv6: false
unified-delay: true
tcp-concurrent: true
find-process-mode: strict
external-controller: 127.0.0.1:${API_PORT}

profile:
  store-selected: true

tun:
  enable: true
  device: ${TUN_DEVICE_NAME}
  stack: mixed
  auto-route: true
  auto-detect-interface: true
  strict-route: false
  dns-hijack:
    - any:53
    - tcp://any:53
  route-exclude-address:
    - 127.0.0.0/8
    - 192.168.0.0/16
    - 10.0.0.0/8
    - 172.16.0.0/12

sniffer:
  enable: true
  override-destination: false
  sniff:
    HTTP:
      ports: [80, 8080-8880]
    TLS:
      ports: [443, 8443]
  skip-domain:
    - "Mijia Cloud"
    - "dlg.io.mi.com"
    - "+.push.apple.com"

dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter:
    - "*.lan"
    - "*.local"
    - "+.localdomain"
    - "+.cn"
    - "geosite:cn"
    - "localhost.ptlogin2.qq.com"
    - "localhost.sec.qq.com"
    - "+.msftconnecttest.com"
    - "+.msftncsi.com"
    - "time.*.com"
    - "time.*.gov"
    - "+.ntp.org"
  default-nameserver:
    - https://223.5.5.5/dns-query
    - https://1.12.12.12/dns-query
  proxy-server-nameserver:
    - https://223.5.5.5/dns-query
    - https://1.12.12.12/dns-query
  nameserver:
    - https://223.5.5.5/dns-query
    - https://223.6.6.6/dns-query
    - https://1.12.12.12/dns-query
  nameserver-policy:
    "geosite:google":
      - https://1.1.1.1/dns-query#Google专线
      - https://8.8.8.8/dns-query#Google专线
    "geosite:youtube":
      - https://1.1.1.1/dns-query#Google专线
      - https://8.8.8.8/dns-query#Google专线
${providerBlock}
proxies:${proxyLines}

proxy-groups:
  - name: "Google专线"
    type: select
    proxies:
${mainProxies.join('\n')}
${useProviderInMain}${fallbackGroupBlock}
rules:
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IN-PORT,${MIXED_PORT},Google专线
  - PROCESS-NAME,Gemini.exe,Google专线
  - PROCESS-NAME,GeminiAppLauncher.exe,Google专线
  - PROCESS-NAME,GeminiConnector.exe,Google专线
  - PROCESS-NAME,Antigravity.exe,Google专线
  - GEOSITE,google,Google专线
  - GEOSITE,youtube,Google专线
  - DOMAIN-SUFFIX,gemini.google.com,Google专线
  - DOMAIN-SUFFIX,googleapis.com,Google专线
  - DOMAIN-SUFFIX,gstatic.com,Google专线
  - DOMAIN-SUFFIX,googleusercontent.com,Google专线
  - DOMAIN-SUFFIX,ggpht.com,Google专线
  - DOMAIN-SUFFIX,gvt1.com,Google专线
  - DOMAIN-SUFFIX,gvt2.com,Google专线
  - DOMAIN-SUFFIX,withgoogle.com,Google专线
  - MATCH,DIRECT
`;
  }

  return `# Generated by Smart Proxy Plugin v2.0
mixed-port: ${MIXED_PORT}
bind-address: 127.0.0.1
allow-lan: false
mode: rule
log-level: warning
ipv6: false
unified-delay: true
tcp-concurrent: true
external-controller: 127.0.0.1:${API_PORT}

profile:
  store-selected: true

tun:
  enable: false

dns:
  enable: true
  ipv6: false
  default-nameserver:
    - https://223.5.5.5/dns-query
    - https://1.12.12.12/dns-query
  proxy-server-nameserver:
    - https://223.5.5.5/dns-query
    - https://1.12.12.12/dns-query
  nameserver:
    - https://223.5.5.5/dns-query
    - https://223.6.6.6/dns-query
    - https://1.12.12.12/dns-query
${providerBlock}
proxies:${proxyLines}

proxy-groups:
  - name: "Google专线"
    type: select
    proxies:
${mainProxies.join('\n')}
${useProviderInMain}${fallbackGroupBlock}
rules:
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - MATCH,Google专线
`;
}

export async function applyAndReloadConfig(nodes, subs) {
  let relay = null;
  if (nodes.length === 0 && !subs.some((s) => s.enabled && s.url)) {
    relay = await detectHostProxy();
  }
  const newYaml = buildYaml(nodes, subs, relay);
  const tmpYaml = join(BASE_DIR, 'config.tmp.yaml');
  writeFileSync(tmpYaml, newYaml, 'utf-8');
  try {
    await execFileAsync(MIHOMO_EXE, ['-t', '-d', BASE_DIR, '-f', tmpYaml], { windowsHide: true });
  } catch (err) {
    throw new Error(`配置校验未通过: ${err.stderr || err.stdout || err.message}`);
  }
  writeFileSync(CONFIG_YAML, newYaml, 'utf-8');
  await mihomoApi('PUT', '/configs?force=true', { path: CONFIG_YAML }, 6000);
}

export function parseProxyUri(uriStr) {
  const raw = String(uriStr || '').trim();
  if (!raw) throw new Error('节点链接不能为空');
  let url;
  try { url = new URL(raw); } catch { throw new Error('节点链接格式无效'); }
  const proto = url.protocol.replace(':', '').toLowerCase();
  const hashName = decodeURIComponent(url.hash.replace(/^#/, '')).trim();
  const params = url.searchParams;

  if (proto === 'trojan') {
    const server = url.hostname;
    const port = Number(url.port || 443);
    const password = decodeURIComponent(url.username);
    if (!server || !password) throw new Error('Trojan 链接缺少服务器地址或密码');
    const netType = (params.get('type') || 'tcp').toLowerCase();
    const alpnStr = params.get('alpn') || '';
    return {
      name: hashName || `Trojan-${server}:${port}`,
      type: 'trojan', server, port, password, udp: true,
      sni: params.get('sni') || params.get('peer') || server,
      alpn: alpnStr ? alpnStr.split(',').map((s) => s.trim()).filter(Boolean) : ['h2', 'http/1.1'],
      clientFingerprint: params.get('fp') || 'chrome',
      skipCertVerify: params.get('allowInsecure') === '1' || params.get('allowInsecure') === 'true',
      network: netType === 'ws' ? 'ws' : 'tcp',
      wsPath: params.get('path') || '/',
      wsHost: params.get('host') || '',
    };
  }
  if (proto === 'vless') {
    const server = url.hostname;
    const port = Number(url.port || 443);
    const uuid = decodeURIComponent(url.username);
    const sec = (params.get('security') || 'tls').toLowerCase();
    const netType = (params.get('type') || 'tcp').toLowerCase();
    return {
      name: hashName || `VLESS-${server}:${port}`,
      type: 'vless', server, port, uuid,
      tls: sec === 'tls' || sec === 'reality',
      flow: params.get('flow') || '',
      sni: params.get('sni') || server,
      clientFingerprint: params.get('fp') || 'chrome',
      realityPublicKey: params.get('pbk') || '',
      realityShortId: params.get('sid') || '',
      network: netType === 'ws' ? 'ws' : 'tcp',
      wsPath: params.get('path') || '/',
      wsHost: params.get('host') || '',
    };
  }
  if (proto === 'ss') {
    let userInfo = url.username;
    if (!url.password) {
      try { userInfo = Buffer.from(userInfo, 'base64').toString('utf-8'); } catch {}
    } else {
      userInfo = `${decodeURIComponent(url.username)}:${decodeURIComponent(url.password)}`;
    }
    const idx = userInfo.indexOf(':');
    if (idx < 0) throw new Error('SS 链接缺少加密方式或密码');
    return {
      name: hashName || `SS-${url.hostname}:${url.port}`,
      type: 'ss', server: url.hostname, port: Number(url.port),
      cipher: userInfo.slice(0, idx), password: userInfo.slice(idx + 1),
    };
  }
  throw new Error(`暂不支持单节点协议 ${proto}（支持 trojan://、vless://、ss://）`);
}

function isCloudflareOrDomainRelay(host) {
  const h = String(host || '');
  if (/^(104\.(1[6-9]|2[0-9]|3[01])\.|172\.(6[4-9]|7[01])\.|162\.159\.|108\.162\.|198\.41\.|188\.114\.)/.test(h)) return true;
  if (/182682\.xyz|090227\.xyz|cloudflare/i.test(h)) return true;
  return false;
}

async function queryIpGeo(ipOrEmpty, viaProxy = false) {
  const args = ['-s', '--max-time', '5', '--ssl-no-revoke'];
  if (viaProxy) args.push('-x', `http://127.0.0.1:${MIXED_PORT}`);
  else args.push('--noproxy', '*');
  const target = ipOrEmpty
    ? `http://ip-api.com/json/${encodeURIComponent(ipOrEmpty)}?fields=status,country,countryCode,regionName,city,isp,query&lang=zh-CN`
    : `http://ip-api.com/json/?fields=status,country,countryCode,regionName,city,isp,query&lang=zh-CN`;
  try {
    const { stdout } = await execFileAsync('curl.exe', [...args, target], { windowsHide: true });
    const j = JSON.parse(stdout);
    if (j && j.status === 'success' && j.countryCode) {
      const code = j.countryCode.toUpperCase();
      return {
        ip: j.query || ipOrEmpty,
        countryCode: code,
        countryCn: COUNTRY_CN[code] || j.country || code,
        city: normalizeCity(j.city, j.regionName),
        isp: j.isp || '',
        updatedAt: Date.now(),
      };
    }
  } catch {}
  if (viaProxy || ipOrEmpty) {
    try {
      const url2 = ipOrEmpty ? `https://ipinfo.io/${encodeURIComponent(ipOrEmpty)}/json` : `https://ipinfo.io/json`;
      const { stdout } = await execFileAsync('curl.exe', [...args, url2], { windowsHide: true });
      const j = JSON.parse(stdout);
      if (j && j.country) {
        const code = j.country.toUpperCase();
        return {
          ip: j.ip || ipOrEmpty,
          countryCode: code,
          countryCn: COUNTRY_CN[code] || code,
          city: normalizeCity(j.city, j.region),
          isp: j.org || '',
          updatedAt: Date.now(),
        };
      }
    } catch {}
  }
  return null;
}

async function resolveNodeGeo(node, isActive = false) {
  if (!node || node.name === 'DIRECT') {
    return { ip: '本地宽带', countryCode: 'DIRECT', countryCn: '本地直连', city: '不经代理', isp: '' };
  }
  const cached = geoCache[node.name];
  if (cached && cached.verifiedExit && (Date.now() - (cached.updatedAt || 0) < 3600_000)) {
    return cached;
  }
  if (isActive) {
    const realExit = await queryIpGeo('', true);
    if (realExit) {
      realExit.verifiedExit = true;
      if (isCloudflareOrDomainRelay(node.server)) {
        realExit.isp = `CF优选(${node.server}) -> ${realExit.isp || '源站'}`;
      }
      geoCache[node.name] = realExit;
      saveJson(GEO_CACHE_JSON, geoCache);
      return realExit;
    }
  }
  if (cached && cached.countryCode && cached.countryCode !== 'UN' && (Date.now() - (cached.updatedAt || 0) < 3600_000)) {
    return cached;
  }
  if (isCloudflareOrDomainRelay(node.server)) {
    return cached || { ip: `CF优选(${node.server})`, countryCode: 'US', countryCn: '美国', city: 'CF中转', isp: 'Cloudflare CDN' };
  }
  let ip = node.server;
  if (ip && !/^\d+\.\d+\.\d+\.\d+$/.test(ip)) {
    try { const res = await lookup(ip, { family: 4 }); ip = res.address; } catch {}
  }
  const geo = ip ? await queryIpGeo(ip, false) : null;
  if (geo) {
    geoCache[node.name] = geo;
    saveJson(GEO_CACHE_JSON, geoCache);
    return geo;
  }
  return cached || { ip: node.server || '', countryCode: 'UN', countryCn: '未知地区', city: '', isp: '' };
}

export async function probeAll(forceGeo = false) {
  if (probingPromise) return probingPromise;
  probingPromise = (async () => {
    const nodes = loadNodes();
    if (forceGeo) geoCache = {};

    const allNames = [...nodes.map((n) => n.name), FALLBACK_GROUP, 'DIRECT'];
    const delayTasks = allNames.map(async (name) => {
      try {
        await mihomoApi(
          'GET',
          `/proxies/${encodeURIComponent(name)}/delay?timeout=4500&url=${encodeURIComponent('https://www.google.com/generate_204')}`,
          null,
          5500
        );
      } catch {}
    });

    const subCheckTask = mihomoApi('GET', '/providers/proxies/sub_active/healthcheck', null, 8000).catch(() => {});
    await Promise.all([...delayTasks, subCheckTask]);

    let activeName = '';
    try {
      const grp = await mihomoApi('GET', `/proxies/${GROUP_ENC}`);
      activeName = grp.now || '';
    } catch {}

    await Promise.all(nodes.map(async (n) => {
      await resolveNodeGeo(n, n.name === activeName);
    }));
    lastProbeAt = Date.now();
  })().finally(() => {
    probingPromise = null;
  });
  return probingPromise;
}

// ---------- P2: Clash Verge Auto-Detection & Safe Bypass Injection ----------
function getClashVergeDir() {
  return join(process.env.APPDATA || '', 'io.github.clash-verge-rev.clash-verge-rev');
}

function buildClashVergeBypassSpec(nodes = loadNodes()) {
  const rules = ['PROCESS-NAME,mihomo-google.exe,DIRECT'];
  const excludeAddrs = [
    '223.5.5.5/32',
    '223.6.6.6/32',
    '119.29.29.29/32',
    '1.12.12.12/32',
  ];
  const fakeIpBypass = ['dns.alidns.com', 'doh.pub'];

  const seenRules = new Set(rules);
  const seenExcl = new Set(excludeAddrs);
  const seenFake = new Set(fakeIpBypass);

  const addHost = (raw) => {
    const h = String(raw || '').trim();
    if (!h) return;
    if (/^\d{1,3}(\.\d{1,3}){3}$/.test(h)) {
      const cidr = `${h}/32`;
      const r = `IP-CIDR,${cidr},DIRECT,no-resolve`;
      if (!seenRules.has(r)) { seenRules.add(r); rules.push(r); }
      if (!seenExcl.has(cidr)) { seenExcl.add(cidr); excludeAddrs.push(cidr); }
    } else if (/^[a-z0-9.-]+\.[a-z]{2,}$/i.test(h)) {
      const r = `DOMAIN,${h},DIRECT`;
      if (!seenRules.has(r)) { seenRules.add(r); rules.push(r); }
      if (!seenFake.has(h)) { seenFake.add(h); fakeIpBypass.push(h); }
    }
  };

  for (const n of nodes) {
    addHost(n.server);
    if (n.sni && n.sni !== n.server) addHost(n.sni);
  }
  const cfCfg = loadJson(CF_CONFIG_JSON, null);
  if (cfCfg?.fixedIp) addHost(cfCfg.fixedIp);

  return { rules, excludeAddrs, fakeIpBypass };
}

export function getClashVergeStatus() {
  const cvDir = getClashVergeDir();
  const profilesDir = join(cvDir, 'profiles');
  const scriptPath = join(profilesDir, 'Script.js');
  const vergeYaml = join(cvDir, 'verge.yaml');
  const installed = existsSync(cvDir);
  if (!installed) {
    return { installed: false, tunEnabled: false, synced: true, missingCount: 0, scriptPath };
  }

  let tunEnabled = false;
  try {
    if (existsSync(vergeYaml)) {
      const txt = readFileSync(vergeYaml, 'utf-8');
      tunEnabled = /enable_tun_mode:\s*true/i.test(txt);
    }
  } catch {}

  const spec = buildClashVergeBypassSpec();
  let scriptText = '';
  try {
    if (existsSync(scriptPath)) scriptText = readFileSync(scriptPath, 'utf-8');
  } catch {}

  const missing = [];
  for (const r of spec.rules) {
    if (!scriptText.includes(r)) missing.push(r);
  }
  for (const a of spec.excludeAddrs) {
    if (!scriptText.includes(a)) missing.push(a);
  }
  return {
    installed: true,
    tunEnabled,
    synced: missing.length === 0,
    missingCount: missing.length,
    missingSample: missing.slice(0, 4),
    scriptPath,
  };
}

export function syncClashVerge() {
  const cvDir = getClashVergeDir();
  const profilesDir = join(cvDir, 'profiles');
  const scriptPath = join(profilesDir, 'Script.js');
  if (!existsSync(cvDir)) {
    throw new Error('未检测到 Clash Verge 安装目录');
  }
  mkdirSync(profilesDir, { recursive: true });
  const spec = buildClashVergeBypassSpec();

  const START_MARK = '// >>> SMART-PROXY-AUTO-BYPASS START';
  const END_MARK = '// <<< SMART-PROXY-AUTO-BYPASS END';

  const block = `${START_MARK}
function __smartProxyApplyBypass(config) {
  const bypassRules = ${JSON.stringify(spec.rules, null, 4)};
  if (!Array.isArray(config.rules)) config.rules = [];
  const existingRules = new Set(config.rules);
  config.rules = [...bypassRules.filter((r) => !existingRules.has(r)), ...config.rules];

  if (!config.tun || typeof config.tun !== "object") config.tun = {};
  const excludeAddrs = ${JSON.stringify(spec.excludeAddrs, null, 4)};
  const curExcl = Array.isArray(config.tun["route-exclude-address"]) ? config.tun["route-exclude-address"] : [];
  config.tun["route-exclude-address"] = Array.from(new Set([...curExcl, ...excludeAddrs]));

  if (!config.dns || typeof config.dns !== "object") config.dns = {};
  const fakeIpBypass = ${JSON.stringify(spec.fakeIpBypass, null, 4)};
  const curFilter = Array.isArray(config.dns["fake-ip-filter"]) ? config.dns["fake-ip-filter"] : [];
  config.dns["fake-ip-filter"] = Array.from(new Set([...curFilter, ...fakeIpBypass]));
  return config;
}
${END_MARK}`;

  let curText = '';
  if (existsSync(scriptPath)) {
    curText = readFileSync(scriptPath, 'utf-8');
    try { copyFileSync(scriptPath, `${scriptPath}.bak`); } catch {}
  }

  let nextText = '';
  if (curText.includes(START_MARK) && curText.includes(END_MARK)) {
    const re = new RegExp(`${START_MARK.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}[\\s\\S]*?${END_MARK.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}`);
    nextText = curText.replace(re, block);
  } else if (!curText.trim() || curText.includes('isolate dedicated mihomo-google.exe from TUN hijack') || /^\s*function\s+main\s*\([^)]*\)\s*\{\s*return\s+config;?\s*\}\s*$/m.test(curText)) {
    nextText = `// Clash Verge Global Extension Script (Managed by Smart Proxy v2.0)\n${block}\n\nfunction main(config, profileName) {\n  return __smartProxyApplyBypass(config);\n}\n`;
  } else {
    // Preserve custom user main() by wrapping it non-destructively
    nextText = `${block}\n\n${curText.replace(/function\s+main\s*\(/, 'function __userOriginalMain(')}\n\nfunction main(config, profileName) {\n  const out = typeof __userOriginalMain === "function" ? (__userOriginalMain(config, profileName) || config) : config;\n  return __smartProxyApplyBypass(out);\n}\n`;
  }

  writeFileSync(scriptPath, nextText, 'utf-8');
  appendLog(`[Clash Verge 防冲突] 已自动同步 ${spec.rules.length} 条放行规则与 ${spec.excludeAddrs.length} 个直连 IP 段到 Script.js`);
  return getClashVergeStatus();
}

// ---------- P1: Runtime Watchdog (60s heartbeat + 2-strike failover) ----------
async function checkGoogle204ViaProxy(timeoutSec = 4) {
  const t0 = Date.now();
  try {
    const { stdout } = await execFileAsync('curl.exe', [
      '-o', 'NUL', '-s',
      '--max-time', String(timeoutSec),
      '-x', `http://127.0.0.1:${MIXED_PORT}`,
      '--ssl-no-revoke',
      '-w', '%{http_code}',
      'https://www.google.com/generate_204',
    ], { windowsHide: true, timeout: (timeoutSec + 2) * 1000 });
    const code = String(stdout || '').trim();
    return { ok: code === '204', code, ms: Date.now() - t0 };
  } catch {
    return { ok: false, code: 'ERR', ms: Date.now() - t0 };
  }
}

function acquireWatchdogLock() {
  try {
    if (existsSync(WATCHDOG_LOCK)) {
      const lock = loadJson(WATCHDOG_LOCK, null);
      if (lock && lock.pid !== process.pid && (Date.now() - (lock.ts || 0)) < 90_000) {
        return false;
      }
    }
    saveJson(WATCHDOG_LOCK, { pid: process.pid, ts: Date.now() });
    return true;
  } catch {
    return false;
  }
}

async function runWatchdogTick() {
  if (watchdogBusy) return;
  if (!acquireWatchdogLock()) return;
  watchdogBusy = true;
  try {
    const modeState = getModeState();
    // Self-heal Gemini PAC AutoConfigURL if Clash Verge or Windows wiped it while geminiPac is enabled
    if (modeState.geminiPac && process.env.__SP_IS_WEB_CONSOLE === '1') {
      await syncGeminiPacOnStartup().catch(() => {});
    }
    const nodes = loadNodes();
    const subs = loadSubs();
    const hasActiveSub = subs.some((s) => s.enabled && s.url);
    const state = loadJson(WATCHDOG_STATE_JSON, {
      enabled: true,
      lastCheckAt: 0,
      googleOk: null,
      googleMs: 0,
      consecutiveFails: 0,
      lastFailover: null,
    });

    // Ensure mihomo is running
    let activeNow = '';
    try {
      const grp = await mihomoApi('GET', `/proxies/${GROUP_ENC}`, null, 2000);
      activeNow = grp.now || '';
    } catch {
      state.lastCheckAt = Date.now();
      state.googleOk = false;
      saveJson(WATCHDOG_STATE_JSON, state);
      return;
    }

    if (nodes.length === 0 && !hasActiveSub) {
      state.lastCheckAt = Date.now();
      saveJson(WATCHDOG_STATE_JSON, state);
      return;
    }

    const res1 = await checkGoogle204ViaProxy(4);
    if (res1.ok) {
      state.lastCheckAt = Date.now();
      state.googleOk = true;
      state.googleMs = res1.ms;
      state.consecutiveFails = 0;
      saveJson(WATCHDOG_STATE_JSON, state);
      return;
    }

    // Only auto-failover in auto mode (manual mode still reports health)
    if ((modeState.mode || 'auto') !== 'auto') {
      state.lastCheckAt = Date.now();
      state.googleOk = false;
      state.googleMs = res1.ms;
      state.consecutiveFails = (state.consecutiveFails || 0) + 1;
      saveJson(WATCHDOG_STATE_JSON, state);
      return;
    }

    // 2-strike confirmation (wait 5s and retry once before failing over)
    await new Promise((r) => setTimeout(r, 5000));
    const res2 = await checkGoogle204ViaProxy(4);
    if (res2.ok) {
      state.lastCheckAt = Date.now();
      state.googleOk = true;
      state.googleMs = res2.ms;
      state.consecutiveFails = 0;
      saveJson(WATCHDOG_STATE_JSON, state);
      return;
    }

    // Confirmed failure -> select best healthy backup respecting strict Tier-1 -> Tier-2 -> Fallback priority
    const tier1 = [];
    const tier2 = [];
    for (const n of nodes) {
      if (n.name === activeNow) continue;
      if (/ESA|西雅图|Seattle|US|美|CF|xrcf|xr$/i.test(n.name)) tier1.push(n.name);
      else tier2.push(n.name);
    }
    const tiers = [];
    if (tier1.length) tiers.push(tier1);
    if (tier2.length) tiers.push(tier2);
    if (hasActiveSub && activeNow !== FALLBACK_GROUP) tiers.push([FALLBACK_GROUP]);

    let bestName = '';
    let bestDelay = 99999;
    for (const bucket of tiers) {
      for (const c of bucket) {
        try {
          const d = await mihomoApi(
            'GET',
            `/proxies/${encodeURIComponent(c)}/delay?timeout=3800&url=${encodeURIComponent('https://www.google.com/generate_204')}`,
            null,
            4800
          );
          if (d && d.delay > 0 && d.delay < bestDelay) {
            bestDelay = d.delay;
            bestName = c;
          }
        } catch {}
      }
      if (bestName) break;
    }

    if (bestName) {
      await mihomoApi('PUT', `/proxies/${GROUP_ENC}`, { name: bestName }, 3000);
      const msg = `[Watchdog自愈] 检测到 [${activeNow}] 连续2次访问Google失败，已自动切换至 [${bestName}] (${bestDelay}ms)`;
      appendLog(msg);
      state.lastFailover = { at: Date.now(), from: activeNow, to: bestName, delay: bestDelay };
      state.googleOk = true;
      state.googleMs = bestDelay;
      state.consecutiveFails = 0;
    } else {
      state.googleOk = false;
      state.consecutiveFails = (state.consecutiveFails || 0) + 1;
      appendLog(`[Watchdog告警] 当前出口 [${activeNow}] 不可达，且备选节点暂未测通`);
      // Trigger CF optimize if a dynamic CF node exists (30-min cooldown)
      const hasDynCf = nodes.some((n) => /动态|dynamic/i.test(n.name) || isCloudflareOrDomainRelay(n.server));
      const cfScript = join(BASE_DIR, 'cf-optimize.ps1');
      if (hasDynCf && existsSync(cfScript) && (Date.now() - lastAutoCfTriggerAt > 1800_000)) {
        lastAutoCfTriggerAt = Date.now();
        appendLog('[Watchdog自愈] 自动触发后台 CF IP 优选抢救动态节点...');
        spawn('powershell.exe', [
          '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
          '-File', cfScript,
        ], { detached: true, stdio: 'ignore', windowsHide: true }).unref();
      }
    }
    state.lastCheckAt = Date.now();
    saveJson(WATCHDOG_STATE_JSON, state);
  } catch {
  } finally {
    watchdogBusy = false;
  }
}

export function startWatchdog() {
  if (watchdogTimer) return;
  // Delay initial heartbeat 12s after startup so it doesn't compete with initial probe
  setTimeout(() => { runWatchdogTick().catch(() => {}); }, 12_000);
  watchdogTimer = setInterval(() => { runWatchdogTick().catch(() => {}); }, 60_000);
}

// ---------- P2: Encrypted Personal Migration Backup (.spbak) ----------
export function exportEncryptedBackup(passphrase, includeCfConfig = false) {
  const pass = String(passphrase || '');
  if (pass.length < 4) throw new Error('加密口令至少需要 4 个字符');

  const payloadObj = {
    exportedAt: new Date().toISOString(),
    nodes: loadNodes(),
    subscriptions: loadSubs(),
    mode: getModeState(),
  };
  if (includeCfConfig && existsSync(CF_CONFIG_JSON)) {
    payloadObj.cfConfig = loadJson(CF_CONFIG_JSON, null);
  }

  const salt = randomBytes(16);
  const iv = randomBytes(12);
  const key = scryptSync(pass, salt, 32);
  const cipher = createCipheriv('aes-256-gcm', key, iv);
  const plaintext = Buffer.from(JSON.stringify(payloadObj), 'utf-8');
  const encrypted = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  const tag = cipher.getAuthTag();

  return {
    format: 'smart-proxy-backup',
    version: 2,
    kdf: 'scrypt',
    cipher: 'aes-256-gcm',
    salt: salt.toString('base64'),
    iv: iv.toString('base64'),
    tag: tag.toString('base64'),
    data: encrypted.toString('base64'),
    summary: {
      nodeCount: payloadObj.nodes.length,
      subCount: payloadObj.subscriptions.length,
      hasCfConfig: Boolean(payloadObj.cfConfig),
    },
  };
}

export async function importEncryptedBackup(backupInput, passphrase) {
  const pass = String(passphrase || '');
  if (!pass) throw new Error('请输入解密口令');

  let envelope = backupInput;
  if (typeof backupInput === 'string') {
    try { envelope = JSON.parse(backupInput.replace(/^\uFEFF/, '')); }
    catch { throw new Error('备份文件格式无效（非 JSON/.spbak）'); }
  }
  if (!envelope || envelope.format !== 'smart-proxy-backup' || !envelope.salt || !envelope.iv || !envelope.tag || !envelope.data) {
    throw new Error('不是有效的 Smart Proxy 加密迁移包 (.spbak)');
  }

  let payloadObj;
  try {
    const salt = Buffer.from(envelope.salt, 'base64');
    const iv = Buffer.from(envelope.iv, 'base64');
    const tag = Buffer.from(envelope.tag, 'base64');
    const data = Buffer.from(envelope.data, 'base64');
    const key = scryptSync(pass, salt, 32);
    const decipher = createDecipheriv('aes-256-gcm', key, iv);
    decipher.setAuthTag(tag);
    const decrypted = Buffer.concat([decipher.update(data), decipher.final()]).toString('utf-8');
    payloadObj = JSON.parse(decrypted);
  } catch {
    throw new Error('口令错误或备份文件已损坏');
  }

  const nodes = Array.isArray(payloadObj.nodes) ? payloadObj.nodes : [];
  const subs = Array.isArray(payloadObj.subscriptions) ? payloadObj.subscriptions : [];
  const mode = payloadObj.mode && typeof payloadObj.mode === 'object'
    ? payloadObj.mode
    : { mode: 'auto', lockedProxy: '' };

  await applyAndReloadConfig(nodes, subs);
  saveJson(NODES_JSON, nodes);
  saveJson(SUBS_JSON, subs);
  saveJson(MODE_JSON, mode);
  if (payloadObj.cfConfig && typeof payloadObj.cfConfig === 'object') {
    saveJson(CF_CONFIG_JSON, payloadObj.cfConfig);
  }

  if (subs.some((s) => s.enabled && s.url)) {
    await mihomoApi('PUT', '/providers/proxies/sub_active', null, 15000).catch(() => {});
  }
  if (nodes.length > 0) {
    const pick = (mode.mode === 'manual' && mode.lockedProxy) ? mode.lockedProxy : nodes[0].name;
    await mihomoApi('PUT', `/proxies/${GROUP_ENC}`, { name: pick }).catch(() => {});
  }
  // Auto-sync Clash Verge if installed
  try {
    if (getClashVergeStatus().installed) syncClashVerge();
  } catch {}

  appendLog(`[迁移还原] 已从加密包导入 ${nodes.length} 个自建节点 + ${subs.length} 个订阅`);
  await probeAll(true).catch(() => {});
  return { nodeCount: nodes.length, subCount: subs.length };
}

// ---------- P0/P1: System Diagnostics & Shortcut Repair ----------
async function checkShortcutStatus() {
  try {
    const ps = `
$wsh = New-Object -ComObject WScript.Shell
$targets = @(
  (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'),
  (Join-Path $env:APPDATA 'Microsoft\\Windows\\Start Menu\\Programs\\Antigravity.lnk')
)
$res = @()
foreach ($t in $targets) {
  if (Test-Path $t) {
    $s = $wsh.CreateShortcut($t)
    $hooked = ($s.TargetPath -match 'wscript\\.exe') -and ($s.Arguments -match '3-启动Antigravity')
    $res += @{ path = $t; exists = $true; hooked = $hooked; target = $s.TargetPath }
  } else {
    $res += @{ path = $t; exists = $false; hooked = $false; target = '' }
  }
}
$res | ConvertTo-Json -Compress
`;
    const { stdout } = await execFileAsync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', ps], { windowsHide: true, timeout: 5000 });
    const arr = JSON.parse(String(stdout || '[]').trim() || '[]');
    const list = Array.isArray(arr) ? arr : [arr];
    const hookedCount = list.filter((x) => x.hooked).length;
    const existingCount = list.filter((x) => x.exists).length;
    return { ok: existingCount > 0 && hookedCount === existingCount, hookedCount, existingCount, list };
  } catch {
    return { ok: false, hookedCount: 0, existingCount: 0, list: [] };
  }
}

export async function repairShortcuts() {
  const autoScript = join(BASE_DIR, 'auto-switch.ps1');
  if (!existsSync(autoScript)) throw new Error('未找到 auto-switch.ps1');
  const { stdout } = await execFileAsync('powershell.exe', [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
    '-File', autoScript, '-RepairShortcutsOnly',
  ], { windowsHide: true, timeout: 10000 });
  return { output: String(stdout || '').trim(), shortcuts: await checkShortcutStatus() };
}

async function checkTrayRunning() {
  try {
    const { stdout } = await execFileAsync('tasklist.exe', ['/FI', 'IMAGENAME eq smart-proxy-tray.exe', '/NH'], { windowsHide: true, timeout: 2500 });
    return /smart-proxy-tray\.exe/i.test(stdout);
  } catch {
    return false;
  }
}

let tunStatusCache = { ts: 0, data: null };

export async function getTunStatus(force = false) {
  const configured = Boolean(getModeState().tunMode);
  const geositePresent = existsSync(join(BASE_DIR, 'geosite.dat'));
  const ttl = configured ? 8000 : 60000;
  if (!force && tunStatusCache.data && Date.now() - tunStatusCache.ts < ttl) {
    return { ...tunStatusCache.data, configured, geositePresent };
  }
  if (!force && !configured) {
    const fast = { configured: false, adapterUp: false, externalTun: '', taskInstalled: Boolean(tunStatusCache.data?.taskInstalled), geositePresent, deviceName: TUN_DEVICE_NAME };
    tunStatusCache = { ts: Date.now(), data: fast };
    return fast;
  }
  let adapterUp = false;
  let externalTun = '';
  let taskInstalled = false;
  try {
    const { stdout } = await execFileAsync('powershell.exe', [
      '-NoProfile', '-Command',
      `$ads = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }); ` +
      `$own = $ads | Where-Object { $_.Name -eq '${TUN_DEVICE_NAME}' } | Select-Object -First 1; ` +
      `$ext = $ads | Where-Object { $_.Name -ne '${TUN_DEVICE_NAME}' -and ($_.Name -match 'Meta|Clash|Mihomo|sing-tun|Wintun' -or $_.InterfaceDescription -match 'Wintun|Meta Tunnel|Clash') } | Select-Object -First 1; ` +
      `[PSCustomObject]@{ own=[bool]$own; ext=if($ext){$ext.Name}else{''} } | ConvertTo-Json -Compress`,
    ], { windowsHide: true, timeout: 4500 });
    const parsed = JSON.parse(String(stdout || '{}').trim() || '{}');
    adapterUp = Boolean(parsed.own);
    externalTun = String(parsed.ext || '');
  } catch {}
  try {
    await execFileAsync('schtasks.exe', ['/Query', '/TN', TUN_TASK_NAME], { windowsHide: true, timeout: 2500 });
    taskInstalled = true;
  } catch {
    taskInstalled = false;
  }
  const data = { configured, adapterUp, externalTun, taskInstalled, geositePresent, deviceName: TUN_DEVICE_NAME };
  tunStatusCache = { ts: Date.now(), data };
  return data;
}

async function waitForTunReady(maxMs = 15000) {
  const start = Date.now();
  while (Date.now() - start < maxMs) {
    await new Promise((r) => setTimeout(r, 800));
    try {
      const v = await mihomoApi('GET', '/version', null, 1200);
      if (v && v.version) {
        const ts = await getTunStatus(true);
        if (ts.adapterUp) return ts;
      }
    } catch {}
  }
  return await getTunStatus(true);
}

async function startElevatedTunCore() {
  const setupScript = join(BASE_DIR, 'setup-tun-task.ps1');
  const startScript = join(BASE_DIR, 'start-tun-core.ps1');
  let ts = await getTunStatus(true);
  if (!ts.taskInstalled && existsSync(setupScript)) {
    try {
      await execFileAsync('powershell.exe', [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
        `Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File','${setupScript.replace(/'/g, "''")}','-BaseDir','${BASE_DIR.replace(/'/g, "''")}'`,
      ], { windowsHide: true, timeout: 60000 });
    } catch (e) {
      throw new Error(`创建提权任务失败或取消了 UAC 授权: ${e.message}`);
    }
    ts = await getTunStatus(true);
  }
  let launched = false;
  if (ts.taskInstalled) {
    try {
      await execFileAsync('schtasks.exe', ['/Run', '/TN', TUN_TASK_NAME], { windowsHide: true, timeout: 5000 });
      launched = true;
    } catch {}
  }
  if (!launched && existsSync(startScript)) {
    try {
      await execFileAsync('powershell.exe', [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
        `Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File','${startScript.replace(/'/g, "''")}','-BaseDir','${BASE_DIR.replace(/'/g, "''")}'`,
      ], { windowsHide: true, timeout: 60000 });
      launched = true;
    } catch (e) {
      throw new Error(`启动 TUN 内核失败或取消了 UAC 授权: ${e.message}`);
    }
  }
  if (!launched) {
    throw new Error('缺少 setup-tun-task.ps1 / start-tun-core.ps1，请先点击「一键安装/修复」');
  }
}

export async function setTunMode(enable) {
  const target = Boolean(enable);
  const prevState = getModeState();
  const prevYaml = existsSync(CONFIG_YAML) ? readFileSync(CONFIG_YAML, 'utf-8') : null;
  const nodes = loadNodes();
  const subs = loadSubs();
  let relay = null;
  if (nodes.length === 0 && !subs.some((s) => s.enabled && s.url)) {
    relay = await detectHostProxy();
  }

  if (target) {
    const ts = await getTunStatus(true);
    if (!ts.geositePresent) {
      throw new Error('缺少 geosite.dat，无法启用 Google/YouTube 精准分流虚拟网卡');
    }
    if (ts.externalTun) {
      throw new Error(`检测到外部虚拟网卡 [${ts.externalTun}] 正在运行，请先关闭 Clash Verge TUN 再启用以免冲突`);
    }
    const newYaml = buildYaml(nodes, subs, relay, { tunMode: true });
    const tmpYaml = join(BASE_DIR, 'config.tmp.yaml');
    writeFileSync(tmpYaml, newYaml, 'utf-8');
    try {
      await execFileAsync(MIHOMO_EXE, ['-t', '-d', BASE_DIR, '-f', tmpYaml], { windowsHide: true });
    } catch (err) {
      throw new Error(`TUN 配置校验未通过: ${err.stderr || err.stdout || err.message}`);
    }
    saveJson(MODE_JSON, { ...prevState, tunMode: true });
    writeFileSync(CONFIG_YAML, newYaml, 'utf-8');
    try {
      // Try hot-reload first in case core is already elevated
      let reloadedOk = false;
      try {
        await mihomoApi('PUT', '/configs?force=true', { path: CONFIG_YAML }, 5000);
        const check = await waitForTunReady(4000);
        if (check.adapterUp) reloadedOk = true;
      } catch {}
      if (!reloadedOk) {
        await startElevatedTunCore();
        const check = await waitForTunReady(14000);
        if (!check.adapterUp) {
          throw new Error('内核已启动，但未检测到 SmartProxy-Google 虚拟网卡上线（请确认已授予管理员权限）');
        }
      }
      appendLog('[虚拟网卡] 已启用 Google/YouTube 专属 TUN (SmartProxy-Google)，其余流量全部直连');
      tunStatusCache = { ts: 0, data: null };
      return await getTunStatus(true);
    } catch (err) {
      // Roll back cleanly so smart-proxy stays working
      saveJson(MODE_JSON, { ...prevState, tunMode: false });
      if (prevYaml !== null) writeFileSync(CONFIG_YAML, prevYaml, 'utf-8');
      try { await mihomoApi('PUT', '/configs?force=true', { path: CONFIG_YAML }, 4000); } catch {}
      tunStatusCache = { ts: 0, data: null };
      throw err;
    }
  } else {
    const newYaml = buildYaml(nodes, subs, relay, { tunMode: false });
    const tmpYaml = join(BASE_DIR, 'config.tmp.yaml');
    writeFileSync(tmpYaml, newYaml, 'utf-8');
    try {
      await execFileAsync(MIHOMO_EXE, ['-t', '-d', BASE_DIR, '-f', tmpYaml], { windowsHide: true });
    } catch (err) {
      throw new Error(`配置校验未通过: ${err.stderr || err.stdout || err.message}`);
    }
    saveJson(MODE_JSON, { ...prevState, tunMode: false });
    writeFileSync(CONFIG_YAML, newYaml, 'utf-8');
    try {
      await mihomoApi('PUT', '/configs?force=true', { path: CONFIG_YAML }, 6000);
    } catch {}
    await new Promise((r) => setTimeout(r, 800));
    appendLog('[虚拟网卡] 已关闭 Google 专属 TUN，恢复纯进程隔离模式 (127.0.0.1:17897)');
    tunStatusCache = { ts: 0, data: null };
    return await getTunStatus(true);
  }
}

export async function runDiagnostics() {
  const [sys, google, shortcuts, cv, tun, consoleUp, trayUp, coreVersion, geminiPac] = await Promise.all([
    checkSystemState(),
    checkGoogle204ViaProxy(4),
    checkShortcutStatus(),
    Promise.resolve(getClashVergeStatus()),
    getTunStatus(true),
    testTcpPort('127.0.0.1', WEB_CONSOLE_PORT, 400),
    checkTrayRunning(),
    getCoreVersion('', true),
    getGeminiPacStatus(true),
  ]);
  const wd = loadJson(WATCHDOG_STATE_JSON, null);
  return {
    checkedAt: Date.now(),
    baseDir: BASE_DIR,
    coreVersion,
    consoleUrl: `http://127.0.0.1:${WEB_CONSOLE_PORT}`,
    consoleUp,
    trayUp,
    mihomoInstalled: sys.installed,
    taskAutoSwitch: sys.taskRegistered,
    taskCfOptimize: sys.cfTaskRegistered,
    agyRunning: sys.agyRunning,
    agyHooked: sys.agyHooked,
    agyDetached: sys.agyDetached,
    google,
    shortcuts,
    clashVerge: cv,
    tun,
    geminiPac,
    watchdog: wd,
  };
}

let agyProcCache = { ts: 0, running: false, hooked: false };
async function checkAgyProcessState() {
  if ((process.env.HTTP_PROXY || '').includes(String(MIXED_PORT)) || (process.env.HTTPS_PROXY || '').includes(String(MIXED_PORT))) {
    return { running: true, hooked: true };
  }
  if (Date.now() - agyProcCache.ts < 12000) {
    return { running: agyProcCache.running, hooked: agyProcCache.hooked };
  }
  try {
    const { stdout: tl } = await execFileAsync('tasklist.exe', ['/FI', 'IMAGENAME eq Antigravity.exe', '/NH'], { windowsHide: true, timeout: 2500 });
    if (!/Antigravity\.exe/i.test(tl)) {
      agyProcCache = { ts: Date.now(), running: false, hooked: false };
      return { running: false, hooked: false };
    }
    const { stdout } = await execFileAsync('powershell.exe', [
      '-NoProfile', '-Command',
      `$all = @(Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe'" -ErrorAction SilentlyContinue); if ($all.Count -eq 0) { 'NONE' } elseif ($all | Where-Object { $_.CommandLine -like '*${MIXED_PORT}*' } | Select-Object -First 1) { 'HOOKED' } else { 'DETACHED' }`,
    ], { windowsHide: true, timeout: 3500 });
    const res = String(stdout || '').trim();
    const running = res === 'HOOKED' || res === 'DETACHED';
    const hooked = res === 'HOOKED';
    agyProcCache = { ts: Date.now(), running, hooked };
    return { running, hooked };
  } catch {
    return { running: agyProcCache.running, hooked: agyProcCache.hooked };
  }
}

export async function checkSystemState() {
  const installed = existsSync(MIHOMO_EXE) && existsSync(CONFIG_YAML);
  let taskRegistered = false;
  let cfTaskRegistered = false;
  const agy = await checkAgyProcessState();
  const agyRunning = agy.running;
  const agyHooked = agy.hooked;
  const agyDetached = agyRunning && !agyHooked;
  try {
    await execFileAsync('schtasks.exe', ['/Query', '/TN', 'ClashGoogle-AutoSwitch'], { windowsHide: true });
    taskRegistered = true;
  } catch {}
  try {
    await execFileAsync('schtasks.exe', ['/Query', '/TN', 'ClashGoogle-CFOptimize'], { windowsHide: true });
    cfTaskRegistered = true;
  } catch {}
  const autostartEnabled = existsSync(getStartupLnkPath());
  return { installed, taskRegistered, cfTaskRegistered, agyRunning, agyHooked, agyDetached, autostartEnabled };
}

export async function ensureStandaloneConsole() {
  const up = await testTcpPort('127.0.0.1', WEB_CONSOLE_PORT, 300);
  if (up) return true;
  const scriptPath = join(__dirname, 'web-console.mjs');
  if (!existsSync(scriptPath)) return false;
  try {
    spawn(process.execPath, [scriptPath], {
      detached: true,
      stdio: 'ignore',
      windowsHide: true,
      env: { ...process.env, SMART_PROXY_BASE_DIR: BASE_DIR },
    }).unref();
    return true;
  } catch {
    return false;
  }
}

export async function getFullStatus() {
  const sys = await checkSystemState();
  const modeState = getModeState();
  const nodes = loadNodes();
  const subs = loadSubs();
  const activeSub = subs.find((s) => s.enabled);
  const clashVerge = getClashVergeStatus();
  const tun = await getTunStatus(false);
  const watchdog = loadJson(WATCHDOG_STATE_JSON, { enabled: true, googleOk: null, lastCheckAt: 0 });

  let running = false;
  let activeNow = '';
  let proxiesMeta = {};
  let subNodes = [];
  let fallbackStatus = null;
  let traffic = { upTotalMB: 0, downTotalMB: 0, upSpeedKB: 0, downSpeedKB: 0, activeConns: 0 };

  try {
    const allProxies = await mihomoApi('GET', '/proxies', null, 1800);
    running = true;
    proxiesMeta = allProxies.proxies || {};
    activeNow = proxiesMeta[GROUP_NAME]?.now || '';

    if (activeSub) {
      try {
        const prov = await mihomoApi('GET', '/providers/proxies', null, 1800);
        const pList = prov?.providers?.sub_active?.proxies || [];
        subNodes = pList.map((p) => {
          const h = p.history || [];
          const d = h.length ? h[h.length - 1].delay : null;
          const displayName = String(p.name || '').replace(/^\[订阅\]\s*/, '');
          const inf = inferCountryFromName(displayName);
          return {
            name: p.name,
            displayName,
            type: (p.type || '').toUpperCase(),
            delay: d && d > 0 ? d : null,
            active: activeNow === p.name,
            geo: inf,
          };
        });
      } catch {}

      if (proxiesMeta[FALLBACK_GROUP]) {
        const fbMeta = proxiesMeta[FALLBACK_GROUP];
        const fbNow = String(fbMeta.now || '').replace(/^\[订阅\]\s*/, '');
        const fbHist = fbMeta.history || [];
        const fbDelay = fbHist.length ? fbHist[fbHist.length - 1].delay : null;
        const inf = inferCountryFromName(fbNow);
        fallbackStatus = {
          name: FALLBACK_GROUP,
          subName: activeSub.name,
          currentPick: fbNow,
          delay: fbDelay && fbDelay > 0 ? fbDelay : null,
          active: activeNow === FALLBACK_GROUP,
          geo: inf,
        };
      }
    }

    const conns = await mihomoApi('GET', '/connections', null, 1800);
    const nowTs = Date.now();
    const up = conns.uploadTotal || 0;
    const down = conns.downloadTotal || 0;
    let upSpeedKB = 0, downSpeedKB = 0;
    if (prevTraffic.ts > 0 && nowTs > prevTraffic.ts && up >= prevTraffic.up && down >= prevTraffic.down) {
      const dt = (nowTs - prevTraffic.ts) / 1000;
      upSpeedKB = Math.round(((up - prevTraffic.up) / 1024) / dt * 10) / 10;
      downSpeedKB = Math.round(((down - prevTraffic.down) / 1024) / dt * 10) / 10;
    }
    prevTraffic = { ts: nowTs, up, down };
    traffic = {
      upTotalMB: Math.round((up / 1048576) * 100) / 100,
      downTotalMB: Math.round((down / 1048576) * 100) / 100,
      upSpeedKB,
      downSpeedKB,
      activeConns: (conns.connections || []).length,
    };
  } catch {
    running = false;
  }

  const bootstrapMode = (nodes.length > 0 || Boolean(activeSub))
    ? 'normal'
    : (proxiesMeta[RELAY_NODE_NAME] ? 'relay' : 'empty');

  const customItems = [
    ...nodes.map((n) => {
      const hist = proxiesMeta[n.name]?.history || [];
      const lastDelay = hist.length ? hist[hist.length - 1].delay : null;
      const fallbackGeo = isCloudflareOrDomainRelay(n.server)
        ? { ip: `CF优选(${n.server})`, countryCode: 'US', countryCn: '美国', city: 'CF中转', isp: `CF优选(${n.server})` }
        : { ip: n.server, countryCode: 'UN', countryCn: '识别中...', city: '' };
      const geo = geoCache[n.name] || fallbackGeo;
      return {
        name: n.name,
        type: (n.type || 'PROXY').toUpperCase(),
        server: `${n.server}:${n.port}`,
        active: activeNow === n.name,
        delay: lastDelay && lastDelay > 0 ? lastDelay : null,
        geo,
      };
    }),
  ];

  if (proxiesMeta[RELAY_NODE_NAME]) {
    const h = proxiesMeta[RELAY_NODE_NAME]?.history || [];
    const d = h.length ? h[h.length - 1].delay : null;
    customItems.push({
      name: RELAY_NODE_NAME,
      type: 'RELAY',
      server: '自动接力本机已有代理（导入个人节点后自动退出）',
      active: activeNow === RELAY_NODE_NAME,
      isBuiltin: true,
      delay: d && d > 0 ? d : null,
      geo: { ip: '本机宿主代理', countryCode: 'DIRECT', countryCn: '宿主代理接力', city: '首次零死锁模式', isp: '' },
    });
  }

  customItems.push({
    name: 'DIRECT',
    type: 'DIRECT',
    server: '物理网卡直连 (仅手动应急，永不自动切入)',
    active: activeNow === 'DIRECT',
    isBuiltin: true,
    delay: (() => {
      const h = proxiesMeta['DIRECT']?.history || [];
      const d = h.length ? h[h.length - 1].delay : null;
      return d && d > 0 ? d : null;
    })(),
    geo: { ip: '本地网络', countryCode: 'DIRECT', countryCn: '本地直连', city: '不经代理', isp: '' },
  });

  let activeItem = customItems.find((x) => x.active);
  if (!activeItem && fallbackStatus && fallbackStatus.active) {
    activeItem = {
      name: `订阅灾备 (${fallbackStatus.currentPick || fallbackStatus.subName})`,
      type: 'SUB-FALLBACK',
      delay: fallbackStatus.delay,
      geo: { ip: `订阅「${fallbackStatus.subName}」`, countryCode: fallbackStatus.geo.countryCode, countryCn: fallbackStatus.geo.countryCn, city: '灾备自动优选' },
    };
  }
  if (!activeItem && activeNow) {
    const sMatch = subNodes.find((x) => x.name === activeNow);
    if (sMatch) {
      activeItem = {
        name: sMatch.displayName,
        type: sMatch.type,
        delay: sMatch.delay,
        geo: { ip: `来自订阅「${activeSub?.name || ''}」`, countryCode: sMatch.geo.countryCode, countryCn: sMatch.geo.countryCn, city: '订阅节点' },
      };
    }
  }
  if (!activeItem) activeItem = customItems[0];

  let logs = [];
  if (existsSync(AUTO_LOG)) {
    try {
      logs = readFileSync(AUTO_LOG, 'utf-8').replace(/^\uFEFF/, '').trim().split(/\r?\n/).filter(Boolean).slice(-10).reverse();
    } catch {}
  }

  const hasCfOptScript = existsSync(join(BASE_DIR, 'cf-optimize.ps1'));
  const hasUpdater = existsSync(join(BASE_DIR, 'update-self.ps1'));
  const hasCoreUpdater = existsSync(join(BASE_DIR, 'update-core.ps1'));
  const coreVersion = await getCoreVersion();
  const geminiPac = await getGeminiPacStatus(false);
  const geminiDesktop = await checkGeminiDesktopState(false);
  const cfLastResult = normalizeCfResult(loadJson(CF_LAST_RESULT_JSON, null), nodes);

  return {
    version: getCurrentVersion(),
    coreVersion,
    baseDir: BASE_DIR,
    consoleUrl: `http://127.0.0.1:${WEB_CONSOLE_PORT}`,
    bootstrapMode,
    sys, running,
    mode: modeState.mode || 'auto',
    lockedProxy: modeState.lockedProxy || '',
    lifecycle: modeState.lifecycle || 'on-demand',
    tunMode: Boolean(modeState.tunMode),
    tun,
    activeNow, activeItem,
    nodes: customItems,
    subs,
    subNodes,
    fallbackStatus,
    traffic, logs,
    clashVerge,
    geminiPac,
    geminiDesktop,
    watchdog,
    hasCfOptScript,
    hasUpdater,
    hasCoreUpdater,
    cfLastResult,
    probing: Boolean(probingPromise),
    lastProbeAt,
  };
}

function normalizeCfResult(raw, nodes = []) {
  if (!raw || typeof raw !== 'object') return null;
  const rawTop = Array.isArray(raw.topList) ? raw.topList : (raw.topList ? [raw.topList] : []);
  const topList = rawTop
    .map((item) => ({
      ip: String(item?.IP || item?.ip || '').trim(),
      pingMs: Number(item?.PingMs ?? item?.pingMs ?? 0),
      ttfbMs: Number(item?.TtfbMs ?? item?.ttfbMs ?? 0),
      edgeMs: Number(item?.EdgeMs ?? item?.edgeMs ?? 0),
      colo: String(item?.Colo || item?.colo || '').trim(),
      speedMB: Number(item?.SpeedMB ?? item?.speedMB ?? 0),
    }))
    .filter((x) => x.ip);
  const targetNode = String(raw.targetNode || '');
  const liveNode = nodes.find((n) => n.name === targetNode);
  const activeIp = liveNode?.server ? String(liveNode.server) : String(raw.activeIp || '');
  return {
    ok: raw.ok !== false,
    atHome: Boolean(raw.atHome),
    envMode: String(raw.envMode || (raw.atHome ? '路由器WAN直测' : '本机直测')),
    testedAt: String(raw.testedAt || ''),
    appliedAt: String(raw.appliedAt || ''),
    targetNode,
    fixedNode: String(raw.fixedNode || ''),
    fixedIp: String(raw.fixedIp || ''),
    switched: Boolean(raw.switched),
    previousIp: String(raw.previousIp || ''),
    activeIp,
    reason: String(raw.reason || ''),
    bestIp: String(raw.bestIp || topList[0]?.ip || ''),
    bestPingMs: Number(raw.bestPingMs ?? topList[0]?.pingMs ?? 0),
    bestSpeedMB: Number(raw.bestSpeedMB ?? topList[0]?.speedMB ?? 0),
    curPingMs: Number(raw.curPingMs ?? 0),
    curSpeedMB: Number(raw.curSpeedMB ?? 0),
    topList,
  };
}

async function runCfOptimizeScript(extraArgs = [], timeout = 120000) {
  const cfScript = join(BASE_DIR, 'cf-optimize.ps1');
  if (!existsSync(cfScript)) throw new Error('未找到 cf-optimize.ps1');
  const args = [
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
    '-File', cfScript,
    ...extraArgs,
  ];
  const { stdout } = await execFileAsync('powershell.exe', args, { windowsHide: true, timeout });
  const lines = String(stdout || '').trim().split(/\r?\n/).filter(Boolean);
  let rawResult = null;
  for (let i = lines.length - 1; i >= 0; i--) {
    try { rawResult = JSON.parse(lines[i]); break; } catch {}
  }
  const nodesAfter = loadNodes();
  const cfResult = normalizeCfResult(rawResult, nodesAfter);
  try {
    if (cfResult?.switched && getClashVergeStatus().installed) syncClashVerge();
  } catch {}
  await probeAll(false).catch(() => {});
  const status = await getFullStatus();
  if (cfResult && cfResult.targetNode) {
    const matched = (status.nodes || []).find((n) => n.name === cfResult.targetNode);
    if (matched?.delay) cfResult.googleDelayMs = matched.delay;
  }
  return { ...status, cfResult };
}

// Unified API Route Table (shared by SidecarApp and Standalone Web Console)
export function getApiRoutes() {
  return [
    { method: 'GET', path: '/api/status', handler: async () => await getFullStatus() },
    {
      method: 'POST', path: '/api/probe', handler: async (data) => {
        await probeAll(Boolean(data && data.forceGeo));
        return await getFullStatus();
      },
    },
    {
      method: 'POST', path: '/api/cf-optimize', handler: async (data) => {
        const extraArgs = [];
        if (data && data.force) extraArgs.push('-Force');
        return await runCfOptimizeScript(extraArgs, 120000);
      },
    },
    {
      method: 'POST', path: '/api/cf-apply-ip', handler: async (data) => {
        const ip = String(data?.ip || '').trim();
        if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(ip) || /^(10\.|127\.|192\.168\.|169\.254\.|198\.18\.|0\.|224\.|240\.)/.test(ip)) {
          throw new Error(`无效的公网 IPv4 地址: ${ip}`);
        }
        return await runCfOptimizeScript(['-ApplyIp', ip], 35000);
      },
    },
    {
      method: 'POST', path: '/api/select', handler: async (data) => {
        const { name, mode } = data || {};
        const curMode = getModeState();
        if (mode === 'auto') {
          saveJson(MODE_JSON, { ...curMode, mode: 'auto', lockedProxy: '' });
          try {
            await execFileAsync('powershell.exe', [
              '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
              '-File', join(BASE_DIR, 'auto-switch.ps1'), '-Immediate',
            ], { windowsHide: true, timeout: 20000 });
          } catch {}
        } else if (name) {
          saveJson(MODE_JSON, { ...curMode, mode: 'manual', lockedProxy: name });
          await mihomoApi('PUT', `/proxies/${GROUP_ENC}`, { name });
          if (name !== 'DIRECT' && name !== FALLBACK_GROUP && name !== RELAY_NODE_NAME && !name.startsWith('[订阅] ')) {
            queryIpGeo('', true).then((g) => {
              if (g) { g.verifiedExit = true; geoCache[name] = g; saveJson(GEO_CACHE_JSON, geoCache); }
            }).catch(() => {});
          }
        }
        return await getFullStatus();
      },
    },
    {
      method: 'POST', path: '/api/add-node', handler: async (data) => {
        const parsed = parseProxyUri(data?.uri);
        const nodes = loadNodes();
        const idx = nodes.findIndex((x) => x.name === parsed.name);
        if (idx >= 0) nodes[idx] = parsed; else nodes.push(parsed);
        await applyAndReloadConfig(nodes, loadSubs());
        saveJson(NODES_JSON, nodes);
        await mihomoApi('PUT', `/proxies/${GROUP_ENC}`, { name: parsed.name }).catch(() => {});
        try { if (getClashVergeStatus().installed) syncClashVerge(); } catch {}
        await probeAll(false);
        return await getFullStatus();
      },
    },
    {
      method: 'POST', path: '/api/delete-node', handler: async (data) => {
        let nodes = loadNodes();
        if (nodes.length <= 1 && !loadSubs().some((s) => s.enabled)) {
          throw new Error('至少需要保留 1 个自建节点（或先添加外部订阅）');
        }
        nodes = nodes.filter((n) => n.name !== data?.name);
        await applyAndReloadConfig(nodes, loadSubs());
        saveJson(NODES_JSON, nodes);
        delete geoCache[data?.name];
        saveJson(GEO_CACHE_JSON, geoCache);
        try { if (getClashVergeStatus().installed) syncClashVerge(); } catch {}
        return await getFullStatus();
      },
    },
    {
      method: 'POST', path: '/api/sub-add', handler: async (data) => {
        const name = String(data?.name || '').trim() || `订阅-${Date.now().toString().slice(-4)}`;
        const url = String(data?.url || '').trim();
        if (!/^https?:\/\//i.test(url)) throw new Error('请输入有效的 http/https 订阅链接');
        const subs = loadSubs().map((s) => ({ ...s, enabled: false }));
        const id = `sub_${Date.now()}`;
        subs.push({ id, name, url, enabled: true });
        await applyAndReloadConfig(loadNodes(), subs);
        saveJson(SUBS_JSON, subs);
        await mihomoApi('PUT', '/providers/proxies/sub_active', null, 15000).catch(() => {});
        await mihomoApi('GET', '/providers/proxies/sub_active/healthcheck', null, 10000).catch(() => {});
        return await getFullStatus();
      },
    },
    {
      method: 'POST', path: '/api/sub-switch', handler: async (data) => {
        const subs = loadSubs().map((s) => ({ ...s, enabled: s.id === data?.id }));
        await applyAndReloadConfig(loadNodes(), subs);
        saveJson(SUBS_JSON, subs);
        await mihomoApi('PUT', '/providers/proxies/sub_active', null, 15000).catch(() => {});
        await mihomoApi('GET', '/providers/proxies/sub_active/healthcheck', null, 10000).catch(() => {});
        return await getFullStatus();
      },
    },
    {
      method: 'POST', path: '/api/sub-refresh', handler: async () => {
        await mihomoApi('PUT', '/providers/proxies/sub_active', null, 15000);
        await mihomoApi('GET', '/providers/proxies/sub_active/healthcheck', null, 10000).catch(() => {});
        return await getFullStatus();
      },
    },
    {
      method: 'POST', path: '/api/sub-delete', handler: async (data) => {
        let subs = loadSubs().filter((s) => s.id !== data?.id);
        if (subs.length > 0 && !subs.some((s) => s.enabled)) subs[0].enabled = true;
        await applyAndReloadConfig(loadNodes(), subs);
        saveJson(SUBS_JSON, subs);
        return await getFullStatus();
      },
    },
    { method: 'GET', path: '/api/diagnostics', handler: async () => await runDiagnostics() },
    { method: 'GET', path: '/api/update-check', handler: async () => await checkForUpdates(false) },
    { method: 'POST', path: '/api/update-check', handler: async (data) => await checkForUpdates(Boolean(data?.force)) },
    { method: 'POST', path: '/api/update-apply', handler: async (data) => await applySelfUpdate(data || {}) },
    { method: 'GET', path: '/api/core-update-check', handler: async () => await checkCoreUpdate(false) },
    { method: 'POST', path: '/api/core-update-check', handler: async (data) => await checkCoreUpdate(Boolean(data?.force)) },
    { method: 'POST', path: '/api/core-update-apply', handler: async (data) => await applyCoreUpdate(data || {}) },
    {
      method: 'POST', path: '/api/lifecycle', handler: async (data) => {
        const lifecycle = await applyLifecycleMode(data?.lifecycle);
        const status = await getFullStatus();
        return { ...status, lifecycle };
      },
    },
    {
      method: 'POST', path: '/api/gemini-pac', handler: async (data) => {
        const geminiPac = await applyGeminiPacMode(Boolean(data?.enabled), { forceRefresh: Boolean(data?.forceRefresh) });
        const status = await getFullStatus();
        return { ...status, geminiPac };
      },
    },
    {
      method: 'POST', path: '/api/launch-gemini', handler: async (data) => {
        const launchResult = await launchOrRestartGemini(data?.restart !== false);
        const status = await getFullStatus();
        return { ...status, launchResult };
      },
    },
    {
      method: 'POST', path: '/api/repair-shortcuts', handler: async () => {
        const res = await repairShortcuts();
        const status = await getFullStatus();
        return { ...status, repairResult: res };
      },
    },
    {
      method: 'POST', path: '/api/relaunch-agy', handler: async () => {
        // When invoked from inside Antigravity Sidecar, delegate to standalone 19091 console
        // so the relauncher lives completely outside Antigravity's process tree & Job Object (zero WMI / zero AMSI).
        if (process.env.__SP_IS_WEB_CONSOLE !== '1') {
          try {
            const delegated = await new Promise((resolve, reject) => {
              const req = httpRequest({
                hostname: '127.0.0.1',
                port: WEB_CONSOLE_PORT,
                path: '/api/relaunch-agy',
                method: 'POST',
                timeout: 8000,
                headers: { 'Content-Type': 'application/json', 'Content-Length': 2 },
              }, (res) => {
                const chunks = [];
                res.on('data', (c) => chunks.push(c));
                res.on('end', () => {
                  if (res.statusCode >= 200 && res.statusCode < 300) resolve(true);
                  else reject(new Error(`HTTP ${res.statusCode}`));
                });
              });
              req.on('timeout', () => req.destroy(new Error('timeout')));
              req.on('error', reject);
              req.write('{}');
              req.end();
            });
            if (delegated) {
              agyProcCache = { ts: 0, running: false, hooked: false };
              return { ok: true, delegated: true };
            }
          } catch {}
        }
        await repairShortcuts().catch(() => {});
        const launcher = join(BASE_DIR, '3-启动Antigravity(独立通道).vbs');
        if (!existsSync(launcher)) throw new Error('未找到 3-启动Antigravity(独立通道).vbs');
        spawn('wscript.exe', [launcher, '/relaunch'], { detached: true, stdio: 'ignore', windowsHide: true }).unref();
        appendLog('[反重力重挂] 已触发一键重启 Antigravity 重新接入 17897 独立通道');
        agyProcCache = { ts: 0, running: false, hooked: false };
        return { ok: true };
      },
    },
    {
      method: 'POST', path: '/api/clash-verge-sync', handler: async () => {
        const cv = syncClashVerge();
        const status = await getFullStatus();
        return { ...status, clashVerge: cv };
      },
    },
    {
      method: 'POST', path: '/api/backup-export', handler: async (data) => {
        return exportEncryptedBackup(data?.passphrase, Boolean(data?.includeCfConfig));
      },
    },
    {
      method: 'POST', path: '/api/backup-import', handler: async (data) => {
        const res = await importEncryptedBackup(data?.backup, data?.passphrase);
        const status = await getFullStatus();
        return { ...status, importResult: res };
      },
    },
    {
      method: 'POST', path: '/api/tun', handler: async (data) => {
        const tun = await setTunMode(Boolean(data?.enabled));
        const status = await getFullStatus();
        return { ...status, tun };
      },
    },
    {
      method: 'POST', path: '/api/service', handler: async (data) => {
        const action = data?.action;
        if (action === 'start') {
          await execFileAsync('wscript.exe', [join(BASE_DIR, '1-启动独立代理后台.vbs')], { windowsHide: true });
          await new Promise((r) => setTimeout(r, 1200));
          await syncGeminiPacOnStartup().catch(() => {});
          await probeAll(false).catch(() => {});
        } else if (action === 'stop') {
          await cleanupGeminiPacIfOwned().catch(() => {});
          await execFileAsync('taskkill.exe', ['/F', '/IM', 'mihomo-google.exe'], { windowsHide: true }).catch(() => {});
        } else if (action === 'restart') {
          if (getModeState().tunMode) {
            await startElevatedTunCore();
            await waitForTunReady(12000).catch(() => {});
          } else {
            await execFileAsync('taskkill.exe', ['/F', '/IM', 'mihomo-google.exe'], { windowsHide: true }).catch(() => {});
            await new Promise((r) => setTimeout(r, 400));
            await execFileAsync('wscript.exe', [join(BASE_DIR, '1-启动独立代理后台.vbs')], { windowsHide: true });
            await new Promise((r) => setTimeout(r, 1200));
          }
          await syncGeminiPacOnStartup().catch(() => {});
          await probeAll(true).catch(() => {});
        } else if (action === 'install') {
          mkdirSync(BASE_DIR, { recursive: true });
          await applyLifecycleMode(getModeState().lifecycle || 'on-demand').catch(() => {});
          await repairShortcuts().catch(() => {});
          await execFileAsync('wscript.exe', [join(BASE_DIR, '1-启动独立代理后台.vbs')], { windowsHide: true }).catch(() => {});
          await new Promise((r) => setTimeout(r, 1000));
          await syncGeminiPacOnStartup().catch(() => {});
          await probeAll(true).catch(() => {});
        } else if (action === 'uninstall') {
          await applyGeminiPacMode(false).catch(() => {});
          await execFileAsync('schtasks.exe', ['/Delete', '/TN', 'ClashGoogle-AutoSwitch', '/F'], { windowsHide: true }).catch(() => {});
          await execFileAsync('schtasks.exe', ['/Delete', '/TN', TUN_TASK_NAME, '/F'], { windowsHide: true }).catch(() => {});
          try { const lnk = getStartupLnkPath(); if (existsSync(lnk)) unlinkSync(lnk); } catch {}
          await execFileAsync('taskkill.exe', ['/F', '/IM', 'mihomo-google.exe'], { windowsHide: true }).catch(() => {});
        }
        return await getFullStatus();
      },
    },
  ];
}
