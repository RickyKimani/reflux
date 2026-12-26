// The built application driven from Node (D15): shell.test.ts and
// speed.test.ts start it and ask of its window through one of two drivers:
//   - Windows: Playwright over WebView2's debugging port (step 0's way);
//   - Linux: WebDriver through tauri-driver, which drives WebKitGTK by
//     WebKitWebDriver (`cargo install tauri-driver`, and Ubuntu's
//     webkitgtk-webdriver), spoken here over HTTP, so no client library.
// REFLUX_APP_EXE names the application, by default the debug build
// (`pnpm tauri build --debug --no-bundle`). A debug build loads its page from
// tauri.conf.json's devUrl, Vite on port 1420: started here if nothing
// listens there already. A release build, or an installed one, has its page
// inside.

import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

export const ui = resolve(dirname(fileURLToPath(import.meta.url)), '..');
export const windows = process.platform === 'win32';
export const exe =
  process.env.REFLUX_APP_EXE ?? join(ui, 'src-tauri', 'target', 'debug', windows ? 'reflux-app.exe' : 'reflux-app');
const debugBuild = /[\\/]target[\\/]debug[\\/]/.test(exe);
/** Why the application can't be driven here, or false. */
export const skip = !['win32', 'linux'].includes(process.platform)
  ? 'WebView2 and WebKitGTK only'
  : !existsSync(exe)
    ? `not built: ${exe}`
    : false;

/** What a test asks of the window, whichever driver. */
export interface Driver {
  /** A JavaScript expression's value in the page, a promise awaited. */
  evaluate<T>(expression: string): Promise<T>;
  /** A key pressed in the page. */
  press(key: keyof typeof keys): Promise<void>;
  screenshot(path: string): Promise<void>;
  /** The page's own Playwright page, on Windows: for the pointer. */
  page?: import('playwright-core').Page;
  /** When it was started, Date.now()'s ms, just before its process. */
  started: number;
  close(): Promise<void>;
}

export const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

/**
 * The window's profile (its settings, recent files and storage), a folder of
 * this run's own, so a test neither reads the owner's nor leaves its own in
 * them: on Windows WebView2's (WEBVIEW2_USER_DATA_FOLDER overrides Tauri's),
 * on Linux the XDG folders WebKitGTK and Tauri keep theirs in. Kept across
 * the run's launches, so a start after the first isn't a first start.
 */
const profile = mkdtempSync(join(tmpdir(), 'reflux-e2e-'));

let vite: { close(): Promise<void> } | undefined;

/** The debug build's page served, if it's the debug build and nothing serves it. */
async function serve(): Promise<void> {
  if (!debugBuild || vite) return;
  const up = await fetch('http://127.0.0.1:1420/').then(
    () => true,
    () => false,
  );
  if (up) return;
  const { createServer } = await import('vite');
  const v = await createServer({ configFile: join(ui, 'vite.config.ts'), root: ui, logLevel: 'error' });
  await v.listen();
  vite = v;
}

/** The application started and its window's page ready to be asked of. */
export async function launch(): Promise<Driver> {
  await serve();
  const d = windows ? await webview2() : await webkit();
  for (let i = 0; i < 600 && !(await d.evaluate<boolean>('!!window.__reflux').catch(() => false)); i++) await wait(50);
  return d;
}

/** Vite stopped, if it was started for the debug build. */
export async function stopServing(): Promise<void> {
  await vite?.close();
  vite = undefined;
  // WebView2's processes can hold the profile a moment after the window.
  for (let i = 0; i < 20 && existsSync(profile); i++) {
    try {
      rmSync(profile, { recursive: true, force: true });
    } catch {
      await wait(250);
    }
  }
}

const keys = {
  F5: { code: '\uE035' },
  'Control+E': { mod: '\uE009', code: 'e' },
  'Control+S': { mod: '\uE009', code: 's' },
};

/**
 * Windows: Playwright over WebView2's debugging port. An elevated WebView2
 * takes no flags from the environment, only from a policy: ci.yml's runner.
 */
async function webview2(): Promise<Driver> {
  const port = 9333;
  const { chromium } = await import('playwright-core');
  const started = Date.now();
  const app = spawn(exe, [], {
    env: {
      ...process.env,
      // The window painted wherever it is: a window under others is
      // otherwise hidden to Chromium, which then records no first paint
      // and slows its frames (e2e/speed.test.ts's start and frame rates).
      WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: `--remote-debugging-port=${port} --disable-features=CalculateNativeWinOcclusion`,
      WEBVIEW2_USER_DATA_FOLDER: profile,
    },
    stdio: 'ignore',
  });
  let browser: Awaited<ReturnType<typeof chromium.connectOverCDP>> | undefined;
  for (let i = 0; i < 200 && !browser; i++) {
    try {
      browser = await chromium.connectOverCDP(`http://127.0.0.1:${port}`);
    } catch {
      await wait(100);
    }
  }
  if (!browser) {
    // Left running, it would keep this test's process from ever ending.
    const ended = app.exitCode;
    app.kill();
    assert.fail(
      `the application ${ended === null ? 'ran, but' : `ended (${ended}) and`} never opened its debugging port`,
    );
  }
  const b = browser;
  for (let i = 0; i < 300 && (b.contexts()[0]?.pages().length ?? 0) === 0; i++) await wait(100);
  const page = b.contexts()[0]?.pages()[0];
  if (!page) {
    app.kill();
    assert.fail('the application opened no window');
  }
  // The system's own look: Playwright tells a page it's light.
  await page.emulateMedia({ colorScheme: null });
  return {
    evaluate: <T>(expression: string) => page.evaluate(expression) as Promise<T>,
    press: (key) => page.keyboard.press(key),
    screenshot: async (path) => void (await page.screenshot({ path })),
    page,
    started,
    close: async () => {
      await b.close().catch(() => {});
      app.kill();
      await new Promise((r) => (app.exitCode === null ? app.once('exit', r) : r(null)));
    },
  };
}

/** Linux: WebDriver through tauri-driver (port 4444), over HTTP. */
async function webkit(): Promise<Driver> {
  const base = 'http://127.0.0.1:4444';
  const driver = spawn('tauri-driver', [], {
    env: {
      ...process.env,
      XDG_DATA_HOME: join(profile, 'data'),
      XDG_CONFIG_HOME: join(profile, 'config'),
      XDG_CACHE_HOME: join(profile, 'cache'),
    },
    stdio: 'ignore',
  });
  const call = async <T>(method: string, path: string, body?: unknown): Promise<T> => {
    const r = await fetch(base + path, {
      method,
      headers: { 'content-type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const j = (await r.json()) as { value: T & { error?: string; message?: string } };
    if (!r.ok) throw new Error(`${method} ${path}: ${j.value?.error}: ${j.value?.message}`);
    return j.value;
  };
  let session: { sessionId: string } | undefined;
  let started = Date.now();
  for (let i = 0; i < 100 && !session; i++) {
    started = Date.now();
    try {
      session = await call('POST', '/session', {
        capabilities: { alwaysMatch: { 'tauri:options': { application: exe } } },
      });
    } catch (e) {
      // Not listening yet: tauri-driver starts in a moment.
      if (!String(e).includes('fetch failed')) {
        driver.kill();
        throw e;
      }
      await wait(100);
    }
  }
  if (!session) {
    driver.kill();
    assert.fail('tauri-driver made no session');
  }
  const at = `/session/${session.sessionId}`;
  return {
    // W3C's Execute Script awaits a promise the script returns.
    evaluate: <T>(expression: string) =>
      call<T>('POST', `${at}/execute/sync`, { script: `return (${expression})`, args: [] }),
    press: async (key) => {
      const k: { mod?: string; code: string } = keys[key];
      const down = [...(k.mod ? [k.mod] : []), k.code].map((value) => ({ type: 'keyDown', value }));
      const up = down.map((a) => ({ type: 'keyUp', value: a.value })).reverse();
      await call('POST', `${at}/actions`, { actions: [{ type: 'key', id: 'keys', actions: [...down, ...up] }] });
    },
    screenshot: async (path) =>
      writeFileSync(path, Buffer.from(await call<string>('GET', `${at}/screenshot`), 'base64')),
    started,
    close: async () => {
      await call('DELETE', at).catch(() => {});
      driver.kill();
    },
  };
}
