import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SidecarApp } from 'sidecar_sdk';
import { ensureStandaloneConsole, getApiRoutes, probeAll, startWatchdog } from './core.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const app = new SidecarApp();

app.page('/', () => readFileSync(join(__dirname, 'index.html'), 'utf-8'));

for (const route of getApiRoutes()) {
  app.api(route.path, route.handler, route.method);
}

app.run().then(() => {
  probeAll(false).catch(() => {});
  startWatchdog();
  ensureStandaloneConsole().catch(() => {});
});
