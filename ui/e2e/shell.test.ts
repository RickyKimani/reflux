// The real application: the built Tauri shell (`pnpm tauri build --debug
// --no-bundle`) with its sidecar, driven by Playwright over WebView2's
// debugging port (step 0's way; Windows only until WebdriverIO's Tauri service
// is set up for Linux). It checks what the browser tests can't: that shell.ts's
// Tauri half starts the service, reads files, names the window, and survives a
// killed service. Skipped when the application isn't built. A debug build loads
// its page from tauri.conf.json's devUrl, Vite on port 1420: started here if
// nothing listens there already (`pnpm dev`).

import assert from 'node:assert/strict';
import { spawn, type ChildProcess } from 'node:child_process';
import { existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { after, before, it } from 'node:test';
import { fileURLToPath } from 'node:url';
import { chromium, type Browser, type Page } from 'playwright-core';
import { createServer, type ViteDevServer } from 'vite';

const ui = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const exe = process.env.REFLUX_APP_EXE ?? join(ui, 'src-tauri', 'target', 'debug', 'reflux-app.exe');
const reference = join(ui, '..', 'testdata', 'flowsheets', 'reference.toml');
const port = 9333;
const skip = process.platform !== 'win32' ? 'WebView2 is Windows only' : !existsSync(exe) ? `not built: ${exe}` : false;

let app: ChildProcess | undefined;
let vite: ViteDevServer | undefined;
let browser: Browser | undefined;
let page: Page;

interface Probe {
  shell: { kind: string };
  serviceState: string;
  docs: { text: string }[];
  solved: { status: string; message: string } | null;
  run: { passes: number } | null;
  notes: { message: string }[];
  openPath(p: string): Promise<void>;
  edited(uri: string, text: string): void;
  solve(): Promise<void>;
  service: { kill(): Promise<void> };
}
const probe = <T>(fn: (a: Probe) => T | Promise<T>) =>
  page.evaluate(`(${fn.toString()})(window.__reflux)`) as Promise<T>;
const until = async (what: string, ok: () => Promise<boolean>, ms = 30_000) => {
  const end = Date.now() + ms;
  while (!(await ok())) {
    if (Date.now() > end) assert.fail(`timed out waiting for ${what}`);
    await new Promise((r) => setTimeout(r, 50));
  }
};

before(async () => {
  if (skip) return;
  const up = await fetch('http://127.0.0.1:1420/').then(
    () => true,
    () => false,
  );
  if (!up) {
    vite = await createServer({ configFile: join(ui, 'vite.config.ts'), root: ui, logLevel: 'error' });
    await vite.listen();
  }
  app = spawn(exe, [], {
    env: { ...process.env, WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: `--remote-debugging-port=${port}` },
    stdio: 'ignore',
  });
  for (let i = 0; i < 200 && !browser; i++) {
    try {
      browser = await chromium.connectOverCDP(`http://127.0.0.1:${port}`);
    } catch {
      await new Promise((r) => setTimeout(r, 100));
    }
  }
  assert.ok(browser, 'the application opened its debugging port');
  await until('the window', async () => (browser?.contexts()[0]?.pages().length ?? 0) > 0);
  page = browser.contexts()[0]?.pages()[0] as Page;
  await until('the application', async () => (await page.evaluate('!!window.__reflux').catch(() => false)) === true);
});

after(async () => {
  await browser?.close().catch(() => {});
  app?.kill();
  await vite?.close();
});

it('starts its sidecar, opens and solves a file, and survives a killed service', { skip }, async () => {
  await until('the service', async () => (await probe((a) => a.serviceState)) === 'ready');
  assert.equal(await probe((a) => a.shell.kind), 'tauri');
  await page.evaluate(`window.__reflux.openPath(${JSON.stringify(reference)})`);
  await until('the file', async () => (await probe((a) => a.docs.length)) === 1);
  assert.match(await probe((a) => a.docs[0]?.text ?? ''), /^# M4's reference flowsheet/);
  await page.keyboard.press('F5');
  await until('the solve', async () => (await probe((a) => a.solved?.status)) === 'solved');
  await page.screenshot({ path: join(ui, 'e2e', 'out', 'shell.png') });

  // Criterion 9 in the real shell: the sidecar killed mid-solve.
  await page.evaluate(
    `window.__reflux.edited(window.__reflux.docs[0].uri, window.__reflux.docs[0].text.replace('outlet_T = "230 K"', 'outlet_T = "250 K"'))`,
  );
  await page.keyboard.press('F5');
  await until('a pass', async () => ((await probe((a) => a.run?.passes ?? 0)) ?? 0) >= 1);
  await probe((a) => a.service.kill());
  await until(
    'the failure',
    async () => (await probe((a) => a.run === null && a.solved?.status !== 'solved')) === true,
  );
  assert.match(await probe((a) => a.solved?.message ?? ''), /^The service stopped/);
  await until('a new service', async () => (await probe((a) => a.serviceState)) === 'ready');
  await page.keyboard.press('F5');
  await until('the solve again', async () => (await probe((a) => a.solved?.status)) === 'solved');
  assert.match(await probe((a) => a.docs[0]?.text ?? ''), /outlet_T = "250 K"/);
});
