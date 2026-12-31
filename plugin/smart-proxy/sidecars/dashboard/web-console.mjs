import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { getApiRoutes, getDynamicGeminiPacScript, probeAll, startGeminiPacGuard, startLifecycleMonitor, startWatchdog, syncGeminiPacOnStartup, WEB_CONSOLE_PORT } from './core.mjs';

process.env.__SP_IS_WEB_CONSOLE = '1';

const __dirname = dirname(fileURLToPath(import.meta.url));
const routes = getApiRoutes();
const routeMap = new Map(routes.map((r) => [`${r.method} ${r.path}`, r.handler]));

function isLocalOrigin(req) {
  const host = String(req.headers.host || '').toLowerCase();
  if (!/^(127\.0\.0\.1|localhost)(:\d+)?$/.test(host)) return false;
  const origin = req.headers.origin;
  if (origin && !/^https?:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/i.test(origin)) return false;
  return true;
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (c) => {
      size += c.length;
      if (size > 2 * 1024 * 1024) {
        reject(new Error('请求体过大'));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf-8').trim();
      if (!raw) return resolve({});
      try { resolve(JSON.parse(raw)); } catch { reject(new Error('JSON 格式无效')); }
    });
    req.on('error', reject);
  });
}

const server = createServer(async (req, res) => {
  if (!isLocalOrigin(req)) {
    res.writeHead(403, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify({ error: '仅允许本机 localhost 访问' }));
    return;
  }

  const url = new URL(req.url || '/', `http://127.0.0.1:${WEB_CONSOLE_PORT}`);
  const pathname = url.pathname;
  const method = (req.method || 'GET').toUpperCase();

  if (method === 'GET' && pathname === '/') {
    const html = readFileSync(join(__dirname, 'index.html'), 'utf-8');
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(html);
    return;
  }

  if (method === 'GET' && pathname === '/preload.js') {
    res.writeHead(200, { 'Content-Type': 'application/javascript; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end('window.__SP_STANDALONE__ = true;');
    return;
  }

  if ((method === 'GET' || method === 'HEAD') && pathname === '/gemini.pac') {
    const pac = await getDynamicGeminiPacScript();
    res.writeHead(200, {
      'Content-Type': 'application/x-ns-proxy-autoconfig; charset=utf-8',
      'Cache-Control': 'no-store',
      'Content-Length': Buffer.byteLength(pac, 'utf-8'),
    });
    res.end(method === 'HEAD' ? undefined : pac);
    return;
  }

  const handler = routeMap.get(`${method} ${pathname}`);
  if (!handler) {
    res.writeHead(404, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify({ error: `Not Found: ${method} ${pathname}` }));
    return;
  }

  try {
    const body = method === 'POST' ? await readJsonBody(req) : {};
    const result = await handler(body);
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify(result));
  } catch (err) {
    res.writeHead(400, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify({ error: err?.message || String(err) }));
  }
});

server.on('error', (err) => {
  if (err && err.code === 'EADDRINUSE') {
    process.exit(0);
  }
  console.error(err);
  process.exit(1);
});

server.listen(WEB_CONSOLE_PORT, '127.0.0.1', () => {
  syncGeminiPacOnStartup('startup').catch(() => {});
  startGeminiPacGuard();
  probeAll(false).catch(() => {});
  startWatchdog();
  startLifecycleMonitor();
});
