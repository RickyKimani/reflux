// The application, driven for a lesson's steps and pictures: reflux's own window
// in Edge (Chrome on Linux) over a real `reflux serve`, as the browser tests run
// it, from ui/ as it is now.
//
//   REFLUX_EXE     the reflux to serve with
//   REFLUX_WINDOW  a folder with the window already built, to use in place of
//                  building it

import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const repo = resolve(here, '..', '..');
const ui = join(repo, 'ui');
const need = createRequire(join(ui, 'package.json'));
const load = (name) => import(pathToFileURL(need.resolve(name)).href);

const git = (...args) => execFileSync('git', ['-C', repo, ...args], { encoding: 'utf8' }).trim();
let built = '';
let starting = Promise.resolve();

/** The window built, once for each committed state of ui/, or once for this run if ui/ has changes. */
async function theWindow(vite, config) {
  if (process.env.REFLUX_WINDOW) return resolve(process.env.REFLUX_WINDOW);
  if (built) return built;
  const changed = git('status', '--porcelain', '--', 'ui') !== '';
  const outDir = join(tmpdir(), `reflux-window-${changed ? 'changed' : git('rev-parse', '--short', 'HEAD:ui')}`);
  if (changed || !existsSync(join(outDir, 'index.html'))) {
    console.log('building the window…');
    await vite.build({ ...config, build: { outDir, emptyOutDir: true } });
  }
  return (built = outDir);
}

/**
 * The window open on an empty application, with what a lesson does to it. It
 * may read and write in `root` alone, and `place(name)` says where a picture
 * goes, if anywhere.
 */
export function start(options) {
  // One at a time: a bridge reads its folder from the environment as it starts.
  starting = starting.catch(() => {}).then(() => open(options));
  return starting;
}

async function open({ root, place, width = 1200, height = 760 }) {
  process.env.REFLUX_SERVE_EXE = resolve(process.env.REFLUX_EXE);
  process.env.REFLUX_UI_ROOT = root;
  const vite = await load('vite');
  const pw = await load('playwright-core');
  const chromium = pw.chromium ?? pw.default.chromium;
  const cwd = process.cwd();
  process.chdir(ui);
  const config = { configFile: join(ui, 'vite.config.ts'), root: ui, logLevel: 'error' };
  const outDir = await theWindow(vite, config);
  const server = await vite.preview({ ...config, build: { outDir }, preview: { port: 0, strictPort: false } });
  process.chdir(cwd);
  const browser = await chromium.launch({
    channel: process.platform === 'win32' ? 'msedge' : 'chrome',
    headless: true,
  });
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2, colorScheme: 'light' });
  const page = await context.newPage();
  page.setDefaultTimeout(30_000);
  const errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  await page.goto(`http://127.0.0.1:${server.httpServer.address().port}/`);
  await page.waitForFunction(() => window.__reflux?.serviceState === 'ready');
  // Auto-solve leaves alone a file whose last solve took over a second, as any does on
  // a busy machine, and the steps would wait for ever: here every solve was quick.
  await page.evaluate(() => {
    setInterval(() => {
      for (const last of Object.values(window.__reflux.lastSolve)) last.ms = 1;
    }, 10);
  });

  const middle = async (l) => {
    const b = await l.boundingBox();
    if (!b) throw new Error(`not on the screen: ${l}`);
    return { x: b.x + b.width / 2, y: b.y + b.height / 2 };
  };
  const app = {
    root,
    page,
    errors,
    middle,
    press: (key) => page.keyboard.press(key),
    /** Until the window is still: nothing solving, no edit on its way. */
    async still() {
      await page.evaluate(() => document.fonts.ready);
      for (let n = 0; n < 4;) {
        n = (await page.evaluate(() => window.__reflux.busy)) ? 0 : n + 1;
        await page.waitForTimeout(80);
      }
    },
    /** From one place to another with the button down, as a hand does it. */
    async drag(from, to) {
      await page.mouse.move(from.x, from.y);
      await page.mouse.down();
      await page.mouse.move((from.x + to.x) / 2, (from.y + to.y) / 2, { steps: 6 });
      await page.mouse.move(to.x, to.y, { steps: 8 });
      await page.mouse.up();
    },
    /** A click on something in the drawing, by its id: unit:drum1, product:gas. */
    async pick(id) {
      const at = await middle(page.locator(`.canvas [data-id="${id}"] .hit`));
      await page.mouse.click(at.x, at.y);
      await app.still();
    },
    /** Until the text as it is now has been solved, by F5 or by Auto-solve. */
    async solved() {
      await page.waitForFunction(() => {
        const a = window.__reflux;
        const d = a.docs[0];
        return a.solved?.uri === d.uri && a.solved.version === d.version && a.solved.status === 'solved' && !a.busy;
      });
      await app.still();
    },
    /** The last solve's streams, as Export CSV… would write them. */
    csv: () => page.evaluate(() => window.__reflux.solved?.csv ?? ''),
    /** A box from one thing to another and a little round them, for a picture. */
    async between(a, b, { left = 0, top = 0, right = 0, bottom = 0 } = {}) {
      const [p, q] = [await a.first().boundingBox(), await b.first().boundingBox()];
      const x = Math.min(p.x, q.x) - left;
      const y = Math.min(p.y, q.y) - top;
      return {
        x,
        y,
        width: Math.max(p.x + p.width, q.x + q.width) + right - x,
        height: Math.max(p.y + p.height, q.y + q.height) + bottom - y,
      };
    },
    text: () => page.evaluate(() => window.__reflux.docs[0]?.text ?? ''),
    /** A picture of the window, or of the part of it around some things. */
    async picture(name, { around, pad = 12, clip } = {}) {
      await app.still();
      const path = place(name);
      if (!path) return;
      let box = clip;
      if (around) {
        const all = [];
        const sheet = page.viewportSize(); // a lesson may have made the window wider
        for (const l of [around].flat()) for (const one of await l.all()) all.push(await one.boundingBox());
        const x = Math.max(0, Math.min(...all.map((b) => b.x)) - pad);
        const y = Math.max(0, Math.min(...all.map((b) => b.y)) - pad);
        box = {
          x,
          y,
          width: Math.min(sheet.width, Math.max(...all.map((b) => b.x + b.width)) + pad) - x,
          height: Math.min(sheet.height, Math.max(...all.map((b) => b.y + b.height)) + pad) - y,
        };
      }
      await page.screenshot({ path, clip: box });
    },
    async close() {
      // The server can wait for ever on the window's socket: a moment is enough.
      const soon = new Promise((r) => setTimeout(r, 2000));
      await Promise.race([browser.close(), soon]);
      await Promise.race([server.close(), soon]);
    },
  };
  return app;
}
