// The application in a browser against a real `reflux serve` (criterion 10,
// D15): Edge (Chrome on Linux) driven by Playwright, the page served by Vite
// with the bridge standing in for Tauri. Run from ui/: `pnpm e2e`. It writes
// its screenshots to e2e/out/, and on Windows holds them to e2e/screens/
// (REFLUX_UI_UPDATE=1 writes those again, to be looked at before they're kept).

import assert from 'node:assert/strict';
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { after, before, describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';
import { chromium, type Browser, type Page } from 'playwright-core';
import { PNG } from 'pngjs';
import { createServer, type ViteDevServer } from 'vite';
import { execFileSync } from 'node:child_process';
import { serviceExe } from '../tools/bridge.ts';
import { uriOf } from '../src/lib/uri.ts';

const ui = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const repo = resolve(ui, '..');
// REFLUX_UI_PART: a folder of its own under out/ and a cache of its own, so two
// parts of these tests (--test-name-pattern) can run side by side.
const out = join(ui, 'e2e', 'out', process.env.REFLUX_UI_PART ?? '');
const work = join(out, 'work');
const screens = join(ui, 'e2e', 'screens');
const reference = join(repo, 'testdata', 'flowsheets', 'reference.toml');

let server: ViteDevServer;
/** What the application sent the service, every page's: the bridge's tap (D19). */
const sentLog: unknown[] = [];
(globalThis as { __refluxSent?: unknown[] }).__refluxSent = sentLog;
let browser: Browser;
let url = '';

interface Probe {
  serviceState: string;
  docs: { name: string; text: string; saved: string; outside: string | null; path: string | null }[];
  solved: { status: string; message: string } | null;
  run: unknown;
  settings: {
    theme: string;
    units: string;
    grid: boolean;
    recent: string[];
    unitSets: { name: string; units: Record<string, string> }[];
    panes: { tree: number; inspector: number; results: number; resultsVisible: boolean; paletteNames: boolean };
  };
  area: { groups: { tabs: { kind: string; uri: string | null; view?: 'text' | 'diagram' }[]; active: number }[] };
  selected: { id: string } | null;
  notes: { message: string }[];
}
const state = (page: Page) =>
  page.evaluate(() => {
    const a = (window as unknown as { __reflux: Probe }).__reflux;
    return JSON.parse(
      JSON.stringify({
        serviceState: a.serviceState,
        docs: a.docs,
        solved: a.solved,
        run: a.run,
        settings: a.settings,
        area: a.area,
        selected: a.selected,
        notes: a.notes,
      }),
    ) as Probe;
  });
const until = async (page: Page, what: string, ok: (s: Probe) => boolean, ms = 20_000) => {
  const end = Date.now() + ms;
  for (;;) {
    const s = await state(page);
    if (ok(s)) return s;
    if (Date.now() > end)
      assert.fail(`timed out waiting for ${what}: ${JSON.stringify({ ...s, docs: s.docs.map((d) => d.name) })}`);
    await page.waitForTimeout(50);
  }
};
/**
 * The application with a file open, or with a query. A flowsheet with a unit
 * opens in its diagram (the owner's note of 2026-12-22): held so, then
 * switched to its text unless the diagram is asked for. `first` has the page
 * before it loads.
 */
async function open(
  path?: string,
  query = '',
  view: 'text' | 'diagram' = 'text',
  first?: (page: Page) => Promise<unknown>,
): Promise<Page> {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
  const page = await ctx.newPage();
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => {
    if (m.type() === 'error') errors.push(m.text());
  });
  (page as unknown as { errors: string[] }).errors = errors;
  await first?.(page);
  await page.goto(`${url}?${path ? `open=${encodeURIComponent(path)}` : query}`);
  await until(page, 'the service', (s) => s.serviceState === 'ready');
  if (path) await opened(page, path, view);
  return page;
}
/** One method's answers alone a while late, as a slow solve's: for `open`'s `first`. */
const slow = (method: string, ms: number) => (page: Page) =>
  page.routeWebSocket(/\/shell$/, (ws) => {
    const server = ws.connectToServer();
    const idOf = (m: string | Buffer, asked: boolean) => {
      const said = JSON.parse(String(m)) as { text?: string };
      if (!said.text?.startsWith('{')) return null;
      const r = JSON.parse(said.text) as { id?: number; method?: string };
      return !asked || r.method === method ? (r.id ?? null) : null;
    };
    const waiting = new Set<number>();
    ws.onMessage((m) => {
      const id = idOf(m, true);
      if (id !== null) waiting.add(id);
      server.send(m);
    });
    server.onMessage((m) => {
      const id = idOf(m, false);
      setTimeout(() => ws.send(m), id !== null && waiting.delete(id) ? ms : 0);
    });
  });
/** Every change on its way to the file made, or refused. */
const changesMade = (page: Page) =>
  page.waitForFunction(() => {
    const { making } = (window as unknown as { __reflux: { making: Record<string, unknown[]> } }).__reflux;
    return Object.values(making).every((m) => !m.length);
  });
/** Every answer of the service's a while late, as on a slower machine: for `open`'s `first`. */
const late = (ms: number) => (page: Page) =>
  page.routeWebSocket(/\/shell$/, (ws) => {
    const server = ws.connectToServer();
    ws.onMessage((m) => server.send(m));
    server.onMessage((m) => setTimeout(() => ws.send(m), ms));
  });
/** The service's answers kept from the page while they're held: for `open`'s `first`. */
function holding() {
  let held = false;
  const kept: (() => void)[] = [];
  return {
    first: (page: Page) =>
      page.routeWebSocket(/\/shell$/, (ws) => {
        const server = ws.connectToServer();
        ws.onMessage((m) => server.send(m));
        server.onMessage((m) => {
          if (held) kept.push(() => ws.send(m));
          else ws.send(m);
        });
      }),
    hold: () => (held = true),
    release: () => {
      held = false;
      for (const send of kept.splice(0)) send();
    },
  };
}
/**
 * A file just opened: a flowsheet with a unit in its diagram (the owner's
 * note of 2026-12-22), held so, then switched to its text unless the
 * diagram is asked for; the text coloured by the service's tokens.
 */
async function opened(page: Page, path: string, view: 'text' | 'diagram' = 'text') {
  const units = /^[ \t]*\[[ \t]*unit[ \t]*\./m.test(readFileSync(path, 'utf8'));
  // The outline in the tree: the units' rows where it has any.
  await page
    .locator(units ? '[data-id^="unit."]' : '[role=treeitem][data-id]')
    .first()
    .waitFor();
  const s = await until(page, 'the file in a tab', (x) =>
    x.area.groups.some((g) => g.tabs.some((t) => t.kind === 'text')),
  );
  const tab = s.area.groups.flatMap((g) => g.tabs).find((t) => t.kind === 'text');
  assert.equal(tab?.view ?? 'text', units ? 'diagram' : 'text', 'a flowsheet with a unit opens in its diagram');
  if (units) {
    await diagram(page).waitFor();
    await page.locator('.canvas [role=option]').first().waitFor();
    if (view === 'text') await press(page, 'Control+E');
  }
  if (view === 'text') await coloured(page);
}
/** A document's diagram, the first when split. */
const diagram = (page: Page) => page.getByRole('listbox', { name: /: the diagram$/ }).first();
const noErrors = (page: Page) => assert.deepEqual((page as unknown as { errors: string[] }).errors, []);
const press = (page: Page, key: string) => page.keyboard.press(key);
/** Every flowsheet on the start page or among the examples drawn: they come just after the page itself. */
const allDrawn = (page: Page) =>
  page.waitForFunction(() => {
    const papers = [...document.querySelectorAll('.drawings .paper:not(.why)')];
    return papers.length > 0 && papers.every((p) => p.querySelector('svg.drawing'));
  });
/** The right pane: the last solve's results of what's chosen, or a basis editor's details. */
const pane = (page: Page) => page.locator('aside.inspector');
const row = (page: Page, id: string) => page.locator(`[role=treeitem][data-id="${id}"]`);
// A section of the pinned Simulation tab: its tab, then the section's button.
const section = async (page: Page, name: 'components' | 'models' | 'reactions' | 'units') => {
  await page.getByRole('tab', { name: /^Simulation/ }).click();
  await page.locator(`[data-section="${name}"]`).click();
};
/**
 * A theme chosen where it's set, Settings (Ctrl+,), then the tab that was in
 * front shown again (the owner's notes of 2026-12-23: not the status bar's).
 */
async function chooseTheme(page: Page, theme: string) {
  const front = page.locator('.strip [role=tab][aria-selected=true]').first();
  const name = (await front.innerText()).trim();
  await press(page, 'Control+,');
  await page.getByLabel('Theme', { exact: true }).selectOption(theme);
  await until(page, `the ${theme} theme`, (x) => x.settings.theme === theme);
  await page.locator('.strip [role=tab]', { hasText: name }).first().click();
}
const unitRows = (page: Page) => page.locator('[role=treeitem][data-id^="unit."]');
/**
 * Until the service's tokens colour the text: a quantity's unit inside its
 * string is theirs alone (the grammar leaves a string one colour), so a
 * screen isn't taken half coloured.
 */
const unitColoured = () => {
  const p = document.createElement('span');
  p.style.color = 'var(--code-unit)';
  document.body.append(p);
  const unit = getComputedStyle(p).color;
  p.remove();
  return [...document.querySelectorAll('.monaco-editor .view-line span span')].some(
    (s) => getComputedStyle(s).color === unit,
  );
};
async function coloured(page: Page) {
  await page.waitForFunction(unitColoured, undefined, { timeout: 20_000 });
}
/** Until the editor's caret is on a line, counted from 1. */
async function untilCaret(page: Page, line: number) {
  for (let i = 0; i < 200 && (await caretLine(page).catch(() => 0)) !== line; i++) await page.waitForTimeout(25);
  assert.equal(await caretLine(page), line);
}
/** The text's editor (Monaco), the first when split. */
const editor = (page: Page) => page.getByRole('textbox', { name: /the text/ }).first();
/**
 * The editor's caret line, counted from 1, as its gutter shows it: the main
 * gutter's, not sticky scroll's header line, whose number can be marked too.
 */
const caretLine = async (page: Page) =>
  Number(
    await page.locator('.monaco-editor .margin-view-overlays .line-numbers.active-line-number').first().innerText(),
  );
/** Into the editor, by a click on its text (its input is a 1-pixel element). */
const clickText = (page: Page) => page.locator('.monaco-editor .view-lines').first().click();
/** The whole text replaced from the keyboard: one insertion, as a paste is. */
async function replaceText(page: Page, text: string) {
  await clickText(page);
  await press(page, 'Control+A');
  await page.keyboard.insertText(text);
}

/**
 * A screen in both themes (criterion 11), each held to its golden on Windows,
 * where the fonts are the bundled ones: as it is, then in the other theme as
 * NAME_dark (or NAME), and back, so the test goes on as it was.
 */
async function shot(page: Page, name: string) {
  type Themed = { settings: { theme: string }; setTheme(t: string): void };
  const theme = () => page.evaluate(() => (window as unknown as { __reflux: Themed }).__reflux.settings.theme);
  const set = async (t: string, code: boolean) => {
    await page.evaluate((x) => (window as unknown as { __reflux: Themed }).__reflux.setTheme(x), t);
    await until(page, `the ${t} theme`, (x) => x.settings.theme === t);
    // Monaco styles the service's tokens again in the new theme, after it.
    if (code) await coloured(page);
  };
  const first = await theme();
  const code = await page.evaluate(unitColoured);
  await hold(page, first === 'dark' ? `${name}_dark` : name);
  await set(first === 'dark' ? 'light' : 'dark', code);
  await hold(page, first === 'dark' ? name : `${name}_dark`);
  await set(first, code);
}
async function hold(page: Page, name: string) {
  await page.evaluate(() => document.fonts.ready);
  // Never mid-run: Auto-solve starts a little after an edit's diagnostics, so
  // the window is still for a while before it's taken.
  const busy = () => page.evaluate(() => (window as unknown as { __reflux: { busy: boolean } }).__reflux.busy);
  for (let still = 0; still < 3;) {
    still = (await busy()) ? 0 : still + 1;
    await page.waitForTimeout(100);
  }
  // The numbers that differ between runs: a solve's and a run's times, and
  // the balance, whose rounding is the service's build's (0 from one,
  // 6.3×10⁻¹⁶ W from another: step 17), set to one value so the screen can
  // be held to its golden.
  await page.evaluate(() => {
    const a = (
      window as unknown as {
        __reflux: { solved: { ms: number; balance: number | null } | null; outcomes: Record<string, { ms: number }> };
      }
    ).__reflux;
    if (a.solved) a.solved.ms = 250;
    if (a.solved && a.solved.balance !== null) a.solved.balance = 1e-12;
    for (const o of Object.values(a.outcomes)) o.ms = 250;
  });
  await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
  await page.mouse.move(0, 899);
  const file = join(out, `${name}.png`);
  await page.screenshot({ path: file });
  const golden = join(screens, `${name}.png`);
  if (process.env.REFLUX_UI_UPDATE === '1') {
    copyFileSync(file, golden);
    return;
  }
  // Held on Windows, where they were taken (bundled fonts, one renderer);
  // on CI's runners, whose text renders a shade apart, kept with the job only.
  if (process.platform !== 'win32' || process.env.CI === 'true' || !existsSync(golden)) return;
  const a = PNG.sync.read(readFileSync(file));
  const b = PNG.sync.read(readFileSync(golden));
  assert.equal(`${a.width}x${a.height}`, `${b.width}x${b.height}`, `${name}: its size`);
  let differ = 0;
  for (let i = 0; i < a.data.length; i += 4) {
    if ([0, 1, 2].some((k) => Math.abs((a.data[i + k] ?? 0) - (b.data[i + k] ?? 0)) > 8)) differ++;
  }
  // Text antialiasing moves a few pixels between runs; a changed screen moves thousands.
  assert.ok(
    differ <= a.width * a.height * 0.001,
    `${name}: ${differ} pixels differ from e2e/screens/${name}.png (out/${name}.png has it)`,
  );
}

before(async () => {
  rmSync(out, { recursive: true, force: true });
  mkdirSync(work, { recursive: true });
  mkdirSync(screens, { recursive: true });
  server = await createServer({
    configFile: join(ui, 'vite.config.ts'),
    root: ui,
    logLevel: 'error',
    // Its own: a server that shares the dev server's, or another part's,
    // builds the dependencies again under it, and its pages load again.
    cacheDir: join(ui, 'node_modules', `.vite-e2e${process.env.REFLUX_UI_PART ?? ''}`),
    server: { port: 0, strictPort: false },
  });
  await server.listen();
  const address = server.httpServer?.address();
  assert.ok(address && typeof address === 'object');
  url = `http://127.0.0.1:${address.port}/`;
  browser = await chromium.launch({ channel: process.platform === 'win32' ? 'msedge' : 'chrome', headless: true });
});

after(async () => {
  writeFileSync(join(out, 'sent.json'), JSON.stringify(sentLog, null, 1));
  await browser?.close();
  await server?.close();
});

describe('the window', () => {
  it('hides, restores, and persists the bottom results pane', async () => {
    const page = await open(reference);
    await press(page, 'Control+J');
    await page.locator('.bottom').waitFor({ state: 'detached' });
    await until(page, 'the bottom pane hidden', (s) => s.settings.panes.resultsVisible === false);

    await page.getByRole('button', { name: 'Results', exact: true }).click();
    await page.locator('.bottom').waitFor({ state: 'visible' });
    await until(page, 'the bottom pane visible', (s) => s.settings.panes.resultsVisible === true);

    await page.getByRole('button', { name: 'Hide bottom pane' }).click();
    await page.reload();
    await until(page, 'the service after reload', (s) => s.serviceState === 'ready');
    await page.locator('.bottom').waitFor({ state: 'detached' });
    await until(page, 'the hidden state persisted', (s) => s.settings.panes.resultsVisible === false);

    noErrors(page);
    await page.context().close();
  });

  it("shows the reference flowsheet's model, solves it, and shows its numbers", async () => {
    const page = await open(reference);
    assert.equal(
      await unitRows(page)
        .filter({ has: page.getByLabel('Not solved') })
        .count(),
      7,
      'seven units, none solved',
    );
    for (const [name, type] of [
      ['mixer', 'mixer'],
      ['cooler', 'heater'],
      ['drum', 'flash_drum'],
      ['second', 'flash_drum'],
    ]) {
      assert.match(await row(page, `unit.${name}`).innerText(), new RegExp(`${name}\\s+${type?.replace('_', ' ')}`));
    }
    // Nothing solved, so nothing to say: the right pane takes no room.
    assert.equal(await pane(page).count(), 0, 'no results before a solve');
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved');
    assert.match(await page.locator('footer').innerText(), /Solved in [\d.]+ m?s[\s\S]*wegstein, 4 passes/);
    assert.equal(
      await unitRows(page)
        .filter({ has: page.getByLabel('Solved', { exact: true }) })
        .count(),
      7,
    );
    const table = page.locator('.results table');
    assert.equal(await table.locator('thead th.num').count(), 11, 'eleven streams across');
    const firstRow = (await table.locator('tbody tr').first().innerText()).split('\t');
    assert.deepEqual(firstRow.slice(0, 4), ['T', 'K', '300.00', '278.11']);
    // The unit chosen: its heat in words, its streams side by side as the
    // stream table has them, then every heat and work of the flowsheet.
    await row(page, 'unit.cooler').click();
    const results = (await pane(page).innerText()).replace(/\s+/g, ' ');
    assert.match(results, /cooler Heater or cooler Heat removed 696330 W mixed cold/);
    assert.match(results, /Temperature, K 278\.11 230\.00/);
    assert.match(results, /Energy of the flowsheet cooler heat, W −696330 pump work, W 320\.89/i);
    assert.doesNotMatch(results, /drum heat/, 'an adiabatic drum has none');
    // A unit chosen there is chosen everywhere.
    await pane(page).getByRole('button', { name: 'pump', exact: true }).click();
    await row(page, 'unit.pump').and(page.locator('[aria-selected=true]')).waitFor();
    assert.match((await pane(page).innerText()).replace(/\s+/g, ' '), /pump Pump Power used 320\.89 W/);
    await row(page, 'unit.cooler').click();
    await shot(page, 'main_window');
    // The status bar reports, with no control of its own: the theme is
    // Settings', the unit set the simulation's, Auto-solve the toolbar's.
    assert.equal(await page.locator('footer.status button').count(), 0, "the status bar's controls");
    assert.equal(await page.getByRole('toolbar', { name: 'Toolbar' }).getByRole('combobox').count(), 0, 'no unit set');
    // Settings' theme switches it, and the editor follows.
    await chooseTheme(page, 'dark');
    await coloured(page);
    assert.equal(await page.evaluate(() => document.documentElement.dataset.theme), 'dark');
    noErrors(page);
    await page.context().close();
  });

  it('opens every row of the tree, each to its place', async () => {
    const page = await open(reference);
    // The basis is the Simulation tab's, not the tree's.
    assert.equal(await page.locator('[role=treeitem][data-id^="basis"]').count(), 0);
    for (const id of ['flowsheet.units', 'flowsheet.feeds']) {
      const r = row(page, id);
      if ((await r.getAttribute('aria-expanded')) === 'false') await r.locator('.chev').click();
    }
    const rows = page.getByRole('treeitem');
    const n = await rows.count();
    assert.ok(n >= 12, `${n} rows`);
    for (let i = 0; i < n; i++) {
      const r = rows.nth(i);
      await r.click();
      const id = await r.getAttribute('data-id');
      const s = await state(page);
      assert.equal(s.selected?.id, id, `row ${i} selected`);
    }
    noErrors(page);
    await page.context().close();
  });
});

describe('navigation', () => {
  it('F8 and Shift+F8 walk the problems, the text and the tree following', async () => {
    const page = await open(reference);
    const text = (await state(page)).docs[0]?.text ?? '';
    const planted = text.replace('outlet_T = "230 K"', 'outlet_T = "230 Q"');
    await page.evaluate((t) => {
      const a = (window as unknown as { __reflux: { edited(u: string, t: string): void; docs: { uri: string }[] } })
        .__reflux;
      a.edited(a.docs[0]?.uri ?? '', t);
    }, planted);
    await row(page, 'unit.cooler').getByLabel('Error').waitFor();
    await row(page, 'unit.mixer').click();
    await press(page, 'F8');
    let s = await state(page);
    assert.equal(s.selected?.id, 'unit.cooler');
    await untilCaret(page, planted.split('\n').indexOf('outlet_T = "230 Q"') + 1);
    // The problem's marker, under the unit's two characters.
    assert.equal(
      (await page.locator('.monaco-editor .squiggly-error').count()) >= 1,
      true,
      'the error marked in the text',
    );
    assert.equal(await page.locator('.peekview-title .filename').innerText(), 'reference.toml', 'headed by its file');
    await page.getByRole('tab', { name: /Messages/ }).click();
    assert.match(
      await page.locator('.results').innerText(),
      /Error\s+no unit Q \(did you mean K, R\?\)\s+cooler\s+reference\.toml:29/,
    );
    await shot(page, 'messages');
    await press(page, 'Shift+F8');
    s = await state(page);
    assert.equal(s.selected?.id, 'unit.cooler', 'one problem: Shift+F8 comes back to it');
    noErrors(page);
    await page.context().close();
  });

  it('Go to anything finds a unit, a table and a command', async () => {
    const page = await open(reference);
    await press(page, 'Control+P');
    const box = page.getByRole('dialog').getByRole('combobox');
    await box.fill('second');
    await shot(page, 'go_to_anything');
    await press(page, 'Enter');
    const s = await state(page);
    assert.equal(s.selected?.id, 'unit.second');
    await press(page, 'Control+Shift+P');
    await box.fill('grid');
    const options = await page.getByRole('dialog').getByRole('option').allInnerTexts();
    assert.ok(
      options.every((o) => /command$/.test(o.trim())),
      `only commands: ${options}`,
    );
    await press(page, 'Enter');
    await until(page, 'the grid hidden', (x) => x.settings.grid === false);
    await press(page, 'Control+P');
    await box.fill('>save as');
    assert.match(
      (await page.getByRole('dialog').getByRole('option').first().innerText()).replace(/\s+/g, ' '),
      /^Save as… File · Ctrl\+Shift\+S command$/,
    );
    await press(page, 'Escape');
    assert.equal(await page.getByRole('dialog').count(), 0);
    noErrors(page);
    await page.context().close();
  });

  it('every menu holds its commands, each with its shortcut, opened by click or F10', async () => {
    const page = await open(reference);
    await page.getByRole('button', { name: 'File' }).click();
    const file = await page.getByRole('menu', { name: 'File' }).innerText();
    assert.match(
      file.replace(/\s+/g, ' '),
      /New flowsheet Ctrl\+N Open… Ctrl\+O Start page Save Ctrl\+S Save as… Ctrl\+Shift\+S Close tab Ctrl\+W New window Ctrl\+Shift\+N Settings Ctrl\+,/,
    );
    await press(page, 'ArrowRight');
    assert.equal(await page.getByRole('menu').getAttribute('aria-label'), 'Edit');
    await press(page, 'Escape');
    assert.equal(await page.getByRole('menu').count(), 0);
    await press(page, 'F10');
    assert.equal(await page.getByRole('menu').getAttribute('aria-label'), 'File');
    await press(page, 'ArrowLeft');
    // Up from the first item to the last: About, at Help's foot.
    await press(page, 'ArrowUp');
    await press(page, 'Enter');
    assert.equal(await page.getByRole('menu').count(), 0, 'Help › About ran and the menu closed');
    // The service's version, v.mod's.
    const version = /^\s*version:\s*'([^']+)'/m.exec(readFileSync(join(repo, 'v.mod'), 'utf8'))?.[1];
    assert.ok((await state(page)).notes.at(-1)?.message.startsWith(`reflux ${version}:`));
    noErrors(page);
    await page.context().close();
  });
});

describe('the service', () => {
  it('a service killed mid-solve is said, restarted, and given the unsaved text (criterion 9)', async () => {
    const page = await open(reference);
    // One solve, by F5: Auto-solve's own, ending as it's caught, would make the kill late.
    await page.getByRole('button', { name: 'Auto-solve' }).first().click();
    await until(page, 'Auto-solve off', (x) => !(x.settings as unknown as { autoSolve: boolean }).autoSolve);
    const text = (await state(page)).docs[0]?.text ?? '';
    await replaceText(page, text.replace('outlet_T = "230 K"', 'outlet_T = "240 K"'));
    await until(page, 'the text', (s) => /outlet_T = "240 K"/.test(s.docs[0]?.text ?? ''));
    // The kill in the same task as the solve's request, so it's mid-solve
    // for certain: the reference solves in about 50 ms, its passes 10 ms
    // apart, too quick to catch one from outside the page and then kill
    // (step 17's probe of the sidecar; polling for a pass passed by luck).
    await page.evaluate(() => {
      const a = (window as unknown as { __reflux: { solve(): Promise<void>; service: { kill(): Promise<void> } } })
        .__reflux;
      void a.solve();
      return a.service.kill();
    });
    let s = await until(page, 'the solve to fail', (x) => x.run === null && x.solved !== null);
    if (s.solved?.status === 'solved') assert.fail('the solve finished before the kill: not mid-solve');
    assert.match(s.solved?.message ?? '', /^The service stopped/);
    assert.match(
      s.notes.at(-1)?.message ?? '',
      /^The service stopped.*\. A new one was started, and your text is kept\.$/,
    );
    s = await until(page, 'a new service', (x) => x.serviceState === 'ready');
    assert.match(s.docs[0]?.text ?? '', /outlet_T = "240 K"/, 'the unsaved text kept');
    await press(page, 'F5');
    await until(page, 'the solve on the new service', (x) => x.solved?.status === 'solved');
    assert.equal(
      await page.getByRole('tab', { name: /Messages/ }).getAttribute('aria-selected'),
      'true',
      'the failure showed its message, and it stays',
    );
    await page.getByRole('tab', { name: 'Streams' }).click();
    const cold = (await page.locator('.results table tbody tr').first().innerText()).split('\t')[4];
    assert.equal(cold, '240.00', "the new service solved the window's text, not the file's");
    noErrors(page);
    await page.context().close();
  });

  it('another unit set starts the service again and shows its units', async () => {
    const page = await open(reference);
    // Chosen in its one place, the Simulation tab's Units of measure (the
    // owner's notes of 2026-12-23).
    await section(page, 'units');
    const engineering = page.getByRole('button', { name: 'SI, °C, bar', exact: true });
    await engineering.click();
    // One restart at a time: the sets' buttons are disabled, and a set asked meanwhile is refused.
    assert.equal(await engineering.isDisabled(), true);
    await page.evaluate(() =>
      (window as unknown as { __reflux: { setUnits(u: string): Promise<void> } }).__reflux.setUnits('field'),
    );
    await until(page, 'the service', (s) => s.settings.units === 'engineering' && s.serviceState === 'ready');
    assert.equal(await engineering.isDisabled(), false);
    assert.equal(await engineering.getAttribute('aria-pressed'), 'true');
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved');
    const t = (await page.locator('.results table tbody tr').first().innerText()).split('\t');
    assert.deepEqual(t.slice(0, 3), ['T', '°C', '26.850']);
    noErrors(page);
    await page.context().close();
  });

  it("takes a set of one's own, kept between sessions, and removes it", async () => {
    const page = await open(reference);
    await section(page, 'units');
    await page.getByRole('button', { name: 'New unit set from the one shown' }).click();
    await until(page, 'the new set', (s) => s.settings.units === 'My units' && s.serviceState === 'ready');
    await page.getByRole('combobox', { name: 'My units: Temperature' }).selectOption('R');
    await page.getByRole('combobox', { name: 'My units: Pressure' }).selectOption('psia');
    await until(
      page,
      'the service',
      (s) => s.serviceState === 'ready' && s.settings.unitSets[0]?.units.pressure === 'psia',
    );
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved');
    const rows = await page.locator('.results table tbody tr').allInnerTexts();
    assert.deepEqual(rows[0]?.split('\t').slice(0, 3), ['T', 'R', '540.00'], '300 K is 540 R');
    assert.deepEqual(rows[1]?.split('\t').slice(0, 2), ['P', 'psia']);
    await shot(page, 'units_of_measure');
    assert.equal(await page.getByRole('button', { name: 'Show My units' }).getAttribute('aria-pressed'), 'true');
    // A name of reflux's is refused, with why, and the set keeps its own.
    const name = page.getByRole('textbox', { name: 'The name of My units' });
    await name.fill('field');
    await name.press('Tab');
    assert.match(
      await page.locator('p.why[role=alert]').innerText(),
      /“field” is the name of one of reflux's own sets/,
    );
    assert.equal(await name.inputValue(), 'My units');
    // Kept between sessions: stored, and chosen.
    const stored = await page.evaluate(() => localStorage.getItem('reflux.settings'));
    assert.match(stored ?? '', /"units":"My units"/);
    await page.getByRole('button', { name: 'Remove My units' }).click();
    await until(
      page,
      'SI again',
      (s) => s.settings.units === 'SI' && s.settings.unitSets.length === 0 && s.serviceState === 'ready',
    );
    assert.equal(await page.locator('p.why[role=alert]').count(), 0, 'the reason goes with the next action');
    noErrors(page);
    await page.context().close();
  });
});

describe('files', () => {
  it('opens, saves, remembers, and notices a file changed outside', async () => {
    const file = join(work, 'flowsheet.toml');
    copyFileSync(reference, file);
    const page = await open(undefined, '');
    await allDrawn(page);
    await shot(page, 'start_page');
    await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), file);
    await press(page, 'Control+O');
    await until(page, 'the file', (s) => s.docs.length === 1);
    await opened(page, file);
    const area = editor(page);
    await clickText(page);
    await area.press('Control+End');
    await area.pressSequentially('\n# added here\n');
    assert.match((await state(page)).docs[0]?.text ?? '', /\n\n# added here\n$/, 'typed key by key, the focus kept');
    let s = await state(page);
    assert.notEqual(s.docs[0]?.text, s.docs[0]?.saved);
    assert.equal(await page.title(), 'flowsheet.toml ● — reflux');
    await press(page, 'Control+S');
    s = await until(page, 'the save', (x) => x.docs[0]?.text === x.docs[0]?.saved);
    assert.equal(readFileSync(file, 'utf8'), s.docs[0]?.text);
    // The title follows the state a moment after.
    await page.waitForFunction(() => document.title === 'flowsheet.toml — reflux');
    assert.equal(s.settings.recent[0]?.toLowerCase(), file.toLowerCase());

    // The start page: the flowsheet's panes aside, the file drawn and summarised.
    await page.getByRole('button', { name: 'File' }).click();
    await page.getByRole('menuitem', { name: /^Start page/ }).click();
    const recent = page.locator('.drawings .cell').first();
    await recent.getByText('Peng–Robinson').waitFor();
    assert.match(
      (await recent.innerText()).replace(/\s+/g, ' ').trim(),
      /^flowsheet\.toml today, \d\d:\d\d Peng–Robinson, 5 components, 7 units ….+$/,
    );
    assert.equal(await page.getByRole('tree').count(), 0, 'no tree');
    assert.equal(await page.getByRole('button', { name: /^Solve\b/ }).count(), 0, 'no Solve');
    assert.equal(await page.locator('.results').count(), 0, 'no results');
    assert.deepEqual(
      await page
        .getByRole('toolbar', { name: 'Toolbar' })
        .getByRole('button')
        .evaluateAll((b) => b.map((x) => x.getAttribute('title'))),
      ['Open (Ctrl+O)', 'Save (Ctrl+S)'],
      'only open and save',
    );
    await page.getByRole('tab', { name: /^flowsheet\.toml/ }).click();
    await page.getByRole('tree').waitFor();

    // Changed outside, nothing unsaved: taken.
    await page.waitForTimeout(20);
    writeFileSync(file, `${readFileSync(file, 'utf8')}# from outside\n`);
    await page.evaluate(() =>
      (window as unknown as { __reflux: { checkOutside(): Promise<void> } }).__reflux.checkOutside(),
    );
    s = await until(page, 'the reload', (x) => /# from outside/.test(x.docs[0]?.text ?? ''));
    assert.equal(s.docs[0]?.outside, null);

    // Changed outside with unsaved changes: asked; kept mine; saved over it.
    await area.press('Control+End');
    await area.pressSequentially('# mine\n');
    await page.waitForTimeout(20);
    writeFileSync(file, 'theirs\n');
    await page.evaluate(() =>
      (window as unknown as { __reflux: { checkOutside(): Promise<void> } }).__reflux.checkOutside(),
    );
    await page.getByRole('alert').filter({ hasText: 'changed on disk' }).waitFor();
    await page.getByRole('button', { name: 'Keep mine' }).click();
    await press(page, 'Control+S');
    await until(page, 'the save', (x) => x.docs[0]?.text === x.docs[0]?.saved);
    assert.match(readFileSync(file, 'utf8'), /# mine\n$/);
    noErrors(page);
    await page.context().close();
  });

  it('saves in the order asked, and knows a slow save for its own', async () => {
    // A save waits for the disk, which can take its time: here before the
    // file is written, and then after, where it's only being flushed.
    const file = join(work, 'slow.toml');
    copyFileSync(reference, file);
    const page = await open(undefined, '');
    await page.evaluate(
      (f) => (window as unknown as { __reflux: { openPath(p: string): Promise<void> } }).__reflux.openPath(f),
      file,
    );
    await until(page, 'the file', (s) => s.docs.length === 1);
    await opened(page, file);
    const seen = await page.evaluate(async () => {
      type Doc = { uri: string; text: string; saved: string; outside: string | null };
      const app = (window as unknown as { __reflux: unknown }).__reflux as {
        docs: Doc[];
        shell: { writeText(p: string, t: string): Promise<void> };
        edited(uri: string, text: string): void;
        saveDoc(): Promise<boolean>;
        checkOutside(): Promise<void>;
      };
      const d = app.docs[0] as Doc;
      const wait = (ms: number) => new Promise((done) => setTimeout(done, ms));
      const write = app.shell.writeText.bind(app.shell);
      const add = (line: string) => app.edited(d.uri, `${d.text}# ${line}\n`);
      const slow = [400, 0];
      app.shell.writeText = async (p, t) => {
        await wait(slow.shift() ?? 0);
        await write(p, t);
      };
      add('first');
      const first = app.saveDoc();
      add('second');
      await Promise.all([first, app.saveDoc()]);
      const second = { text: d.text, saved: d.saved };
      app.shell.writeText = async (p, t) => {
        await write(p, t);
        await wait(400);
      };
      add('third');
      const third = app.saveDoc();
      await wait(200);
      const look = app.checkOutside();
      await wait(100);
      const outside = d.outside;
      await Promise.all([third, look]);
      return { second, outside, after: d.outside, third: d.saved === d.text };
    });
    assert.match(readFileSync(file, 'utf8'), /# first\n# second\n# third\n$/);
    assert.equal(seen.second.saved, seen.second.text, 'the last one asked for is the one saved');
    assert.deepEqual([seen.outside, seen.after, seen.third], [null, null, true], 'its own save, not a change outside');
    noErrors(page);
    await page.context().close();
  });

  it('a new flowsheet starts with its basis, and Save as names it', async () => {
    const page = await open(undefined, '');
    await press(page, 'Control+N');
    let s = await until(page, 'the new flowsheet', (x) => x.docs.length === 1);
    // New flowsheet opens the Simulation tab's Components (D17 as amended),
    // pinned first, with no close button.
    await until(page, 'Components', (x) => x.area.groups[0]?.tabs[0]?.kind === 'simulation');
    await page.getByRole('textbox', { name: 'Find a compound' }).waitFor();
    assert.equal(await page.locator('[data-section="components"][aria-current="page"]').count(), 1);
    assert.equal(await page.getByRole('button', { name: /^Close Simulation/ }).count(), 0);
    assert.match(s.docs[0]?.text ?? '', /^# .*\nformat = 10\n\n\[components\]\nnames = \[\]\n/);
    assert.equal(s.docs[0]?.path, null);
    const file = join(work, 'new.toml');
    rmSync(file, { force: true });
    await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), file);
    await press(page, 'Control+S');
    s = await until(page, 'the save', (x) => x.docs[0]?.path !== null);
    assert.equal(s.docs[0]?.name, 'new.toml');
    assert.equal(readFileSync(file, 'utf8'), s.docs[0]?.text);
    assert.equal(await page.getByRole('tab', { name: /^new\.toml/ }).count(), 1);
    assert.equal(await page.getByRole('tab', { name: /^Simulation/ }).count(), 1, 'the Simulation tab kept');
    // Ctrl+W leaves it: it closes with its document.
    await page.getByRole('tab', { name: /^Simulation/ }).click();
    await press(page, 'Control+W');
    assert.equal(await page.getByRole('tab', { name: /^Simulation/ }).count(), 1, 'pinned');
    noErrors(page);
    await page.context().close();
  });

  it('hears, solves and saves what is typed after a first save and after a Save as', async () => {
    const page = await open(undefined, '');
    await press(page, 'Control+N');
    await until(page, 'the new flowsheet', (x) => x.docs.length === 1);
    await page.getByRole('tab', { name: /^flowsheet-1\.toml/ }).click();
    // Its caret is put at the components' line as it's first shown: not after the keys below.
    await untilCaret(page, 5);
    const original = readFileSync(reference, 'utf8').replaceAll('\r\n', '\n');
    await page.evaluate((text) => {
      type A = { docs: { uri: string }[]; change(uri: string, text: string): void };
      const a = (window as unknown as { __reflux: A }).__reflux;
      a.change(a.docs[0]?.uri ?? '', text);
    }, original);
    await clickText(page);
    await press(page, 'Control+End');
    // Asked for: Auto-solve leaves a flowsheet alone that takes a slow machine over a second.
    const solve = async () => {
      await press(page, 'F5');
      await page.waitForFunction(() => {
        type A = {
          busy: boolean;
          docs: { uri: string; version: number }[];
          solved: { uri: string; version: number; status: string } | null;
        };
        const { busy, docs, solved } = (window as unknown as { __reflux: A }).__reflux;
        const d = docs[0];
        return !busy && solved?.status === 'solved' && solved.uri === d?.uri && solved.version === d.version;
      });
    };
    await solve();
    const results = async () => [
      await page.locator('footer [role=status], footer .item').allInnerTexts(),
      await page.locator('.results table').innerText({ timeout: 5000 }),
    ];

    let text = original;
    let before = '';
    for (const [key, name] of [
      ['Control+S', 'first.toml'],
      ['Control+Shift+S', 'second.toml'],
    ] as const) {
      const file = join(work, name);
      rmSync(file, { force: true });
      const shown = await results();
      assert.match(String(shown[0]), /Solved in/);
      await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), file);
      await press(page, key);
      await until(page, `${name} saved`, (s) => s.docs[0]?.name === name && s.docs[0].text === s.docs[0].saved);
      assert.equal(readFileSync(file, 'utf8'), text);
      // The same text under another name: its results stay, and it isn't solved again.
      assert.deepEqual(await results(), shown, 'the results kept');
      await page.waitForTimeout(400);
      assert.deepEqual(await results(), shown, 'and still');

      // Typed on where the caret was, with no click: heard, unsaved, solved, saved.
      await page.keyboard.type(`# after ${name}\n`);
      text += `# after ${name}\n`;
      await until(page, 'what was typed', (s) => s.docs[0]?.text === text);
      await page.waitForFunction((t) => document.title === t, `${name} ● — reflux`);
      await solve();
      await press(page, 'Control+S');
      await until(page, 'its save', (s) => s.docs[0]?.saved === text);
      assert.equal(readFileSync(file, 'utf8'), text);
      if (before) assert.doesNotMatch(readFileSync(before, 'utf8'), /# after second/, 'the first file left alone');
      before = file;

      // The editor goes by the new name, and the tree still follows its caret.
      await page.getByRole('textbox', { name: `${name}: the text`, exact: true }).waitFor({ state: 'attached' });
      const unit = name === 'first.toml' ? 'mixer' : 'cooler';
      await press(page, 'Control+Home');
      const line = text.split('\n').indexOf(`[unit.${unit}]`);
      for (let i = 0; i < line; i++) await press(page, 'ArrowDown');
      await page.locator(`[role=treeitem][data-id="unit.${unit}"][aria-selected=true]`).waitFor();
      await press(page, 'Control+End');
    }
    noErrors(page);
    await page.context().close();
  });

  it('a Save as takes along the results, the runs under way and the edits on their way', async () => {
    const file = join(work, 'runs.toml');
    copyFileSync(join(repo, 'testdata', 'flowsheets', 'methanol_study.toml'), file);
    const page = await open(file);
    interface W {
      __reflux: {
        docs: { uri: string; name: string; text: string; version: number }[];
        busy: boolean;
        run: { uri: string; kind: string } | null;
        queued: string | null;
        solved: { uri: string; version: number; status: string } | null;
        outcomes: Record<string, { uri: string; status: string }>;
        shownStreams: Record<string, string[]>;
        lastSolve: Record<string, { version: number; ms: number }>;
        autoTimers: object;
        shell: { writeText(p: string, t: string): Promise<void> };
        service: { request: (m: string, ...rest: unknown[]) => { result: Promise<unknown>; cancel(): void } };
        change(uri: string, text: string): void;
        openPath(p: string): Promise<void>;
        solve(): Promise<void>;
        runNamed(kind: string, uri: string, name: string): Promise<void>;
        editText(uri: string, ops: object[]): Promise<{ ok: boolean }>;
        saveDoc(d: unknown, as: boolean): Promise<boolean>;
      };
      __refluxDialogs: string[];
      /** The method whose answers wait, for as long as it's named. */
      __held: string;
    }
    await page.evaluate(() => {
      const w = window as unknown as W;
      w.__held = '';
      const { service } = w.__reflux;
      const ask = service.request.bind(service);
      service.request = (m, ...rest) => {
        const r = ask(m, ...rest);
        const wait = async () => {
          while (w.__held === m) await new Promise((go) => setTimeout(go, 5));
        };
        return { result: r.result.finally(wait), cancel: () => r.cancel() };
      };
    });
    const now = () =>
      page.evaluate(() => {
        const a = (window as unknown as W).__reflux;
        const d = a.docs[0];
        // Each by its document's address: 'here' is the one it has now.
        const of = (uri: string | undefined | null) => (uri === d?.uri ? 'here' : (uri ?? ''));
        return {
          name: d?.name ?? '',
          text: d?.text ?? '',
          busy: a.busy,
          run: a.run && [a.run.kind, of(a.run.uri)],
          queued: of(a.queued),
          solved: a.solved && [of(a.solved.uri), a.solved.status, a.solved.version === d?.version],
          outcomes: Object.entries(a.outcomes).map(([k, o]) => [
            k === `study:${d?.uri}#temperature`,
            of(o.uri),
            o.status,
          ]),
          streams: Object.entries(a.shownStreams).map(([k, s]) => [of(k), ...s]),
          last: Object.keys(a.lastSolve).map(of),
        };
      });
    type Now = Awaited<ReturnType<typeof now>>;
    const when = async (what: string, ok: (s: Now) => boolean) => {
      const end = Date.now() + 30_000;
      for (;;) {
        const s = await now();
        if (ok(s)) return s;
        if (Date.now() > end) assert.fail(`timed out waiting for ${what}: ${JSON.stringify({ ...s, text: '' })}`);
        await page.waitForTimeout(20);
      }
    };
    const hold = (method: string) => page.evaluate((m) => void ((window as unknown as W).__held = m), method);
    /** Saved as `name`, by the dialog. */
    const saveAs = async (name: string) => {
      await page.evaluate(
        (to) => {
          const w = window as unknown as W;
          w.__refluxDialogs = [to];
          return w.__reflux.saveDoc(w.__reflux.docs[0], true);
        },
        join(work, name),
      );
      assert.equal((await now()).name, name);
    };
    /** A line added, which Auto-solve solves: the last solve taken to have been quick. */
    const edit = (doc = 0) =>
      page.evaluate((i) => {
        const a = (window as unknown as W).__reflux;
        for (const x of Object.values(a.lastSolve)) x.ms = 1;
        const d = a.docs[i];
        if (d) a.change(d.uri, `${d.text}# edited\n`);
      }, doc);

    // A solve's results, a study's and the streams chosen, all shown as they were.
    await press(page, 'F5');
    await when('the solve', (s) => s.solved?.[1] === 'solved' && !s.busy);
    await page.evaluate(() => {
      const a = (window as unknown as W).__reflux;
      const uri = a.docs[0]?.uri ?? '';
      a.shownStreams = { [uri]: ['product'] };
      return a.runNamed('study', uri, 'temperature');
    });
    await page.locator('[role=treeitem][data-id="analysis.studies"][aria-expanded]').waitFor();
    const group = page.locator('[role=treeitem][data-id="analysis.studies"]');
    if ((await group.getAttribute('aria-expanded')) === 'false')
      await group.getByRole('button', { name: 'Open', exact: true }).click();
    await row(page, 'study.temperature').click();
    const said = page.locator('.run .status[role=status]'); // its result, not its form's line
    await said.filter({ hasText: /points: \d+ solved/ }).waitFor();
    const words = await said.innerText();
    await saveAs('runs1.toml');
    let s = await now();
    assert.deepEqual(
      [s.solved, s.outcomes, s.streams, s.last],
      [['here', 'solved', true], [[true, 'here', 'done']], [['here', 'product']], ['here']],
    );
    assert.equal(await said.innerText(), words, "the study's");
    assert.match(await page.locator('footer').innerText(), /Solved in [^·]*\n/, "the solve's, not stale");

    // Saved while its study runs: it's still this one's, and so is its answer.
    await hold('reflux/study');
    await page.evaluate(() => {
      const a = (window as unknown as W).__reflux;
      void a.runNamed('study', a.docs[0]?.uri ?? '', 'temperature');
    });
    await when('the study', (x) => x.run?.[0] === 'study');
    await saveAs('runs2.toml');
    assert.deepEqual((await now()).run, ['study', 'here']);
    await page.locator('.run').getByRole('button', { name: 'Stop', exact: true }).waitFor();
    await hold('');
    s = await when('its answer', (x) => !x.busy);
    assert.deepEqual(s.outcomes, [[true, 'here', 'done']]);

    // Edited, and saved before Auto-solve's moment has passed: solved, and nothing's left waiting.
    await page.evaluate(
      (to) => {
        const w = window as unknown as W;
        const a = w.__reflux;
        for (const x of Object.values(a.lastSolve)) x.ms = 1;
        const d = a.docs[0];
        if (!d) throw new Error('no document');
        w.__refluxDialogs = [to];
        a.change(d.uri, `${d.text}# edited\n`);
        return new Promise<boolean>((done) => {
          const t = setInterval(() => {
            if (!Object.keys(a.autoTimers).length) return;
            clearInterval(t);
            done(a.saveDoc(d, true));
          }, 1);
        });
      },
      join(work, 'runs3.toml'),
    );
    s = await when('its solve', (x) => x.solved?.[2] === true && !x.busy);
    assert.deepEqual([s.solved, s.last], [['here', 'solved', true], ['here']]);

    // Saved while a solve of older text is being stopped for the one to come: that one is solved.
    await hold('reflux/solve');
    await edit();
    await when("Auto-solve's solve", (x) => x.run?.[0] === 'solve');
    await edit();
    await when('the next one queued', (x) => x.queued === 'here');
    await saveAs('runs4.toml');
    assert.equal((await now()).queued, 'here');
    await hold('');
    s = await when('its solve', (x) => x.solved?.[2] === true && !x.busy);
    assert.deepEqual(s.solved, ['here', 'solved', true]);

    // A form's edit asked for while the file is being written, answered once it has its new name.
    await hold('reflux/edit');
    const { ok, text } = await page.evaluate(
      async (to) => {
        const w = window as unknown as W;
        const a = w.__reflux;
        const d = a.docs[0];
        if (!d) throw new Error('no document');
        const write = a.shell.writeText.bind(a.shell);
        let done: Promise<{ ok: boolean }> | undefined;
        a.shell.writeText = async (p, t) => {
          done = a.editText(d.uri, [{ op: 'set', key: ['unit', 'reactor', 'pressure_drop'], value: '2 bar' }]);
          await write(p, t);
        };
        w.__refluxDialogs = [to];
        await a.saveDoc(d, true);
        a.shell.writeText = write;
        w.__held = '';
        return { ...(await done), text: d.text };
      },
      join(work, 'runs5.toml'),
    );
    assert.equal(ok, true);
    assert.match(text, /pressure_drop = "2 bar"/, 'an edit said to be made is made');
    // And one asked for after it: the service has the same version of it.
    const after = await page.evaluate(() => {
      const a = (window as unknown as W).__reflux;
      return a.editText(a.docs[0]?.uri ?? '', [
        { op: 'set', key: ['unit', 'reactor', 'pressure_drop'], value: '3 bar' },
      ]);
    });
    assert.deepEqual(after, { ok: true, notes: [] });
    await when('its solve', (x) => x.solved?.[2] === true && !x.busy);

    // Another flowsheet's results and runs aren't taken along with this one's.
    const other = join(work, 'other.toml');
    copyFileSync(file, other);
    await page.evaluate(async (p) => {
      const a = (window as unknown as W).__reflux;
      await a.openPath(p);
      await a.runNamed('study', a.docs[1]?.uri ?? '', 'temperature');
      await a.solve();
    }, other);
    await hold('reflux/solve');
    await edit(1);
    await when("Auto-solve's solve", (x) => x.run?.[0] === 'solve');
    await edit(1);
    await when('the next one queued', (x) => x.queued !== '');
    await saveAs('runs6.toml');
    s = await now();
    const its = uriOf(other);
    assert.deepEqual(
      [s.run, s.queued, s.solved?.[0], s.outcomes.map((o) => o[1]), s.last.sort()],
      [['solve', its], its, its, ['here', its], [its, 'here']],
    );
    await hold('');
    await when('its solve', (x) => !x.busy);
    noErrors(page);
    await page.context().close();
  });

  /** Files with no unit, each opened by the dialog into a tab of its text. */
  async function openTexts(names: string[]) {
    const page = await open(undefined, '');
    const files = names.map((n) => join(work, n));
    const dialog = async (key: string, file: string) => {
      await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), file);
      await press(page, key);
    };
    const openFile = async (file: string) => {
      const n = (await state(page)).docs.length;
      await dialog('Control+O', file);
      await until(page, `${file} open`, (s) => s.docs.length === n + 1);
    };
    for (const [i, f] of files.entries()) {
      writeFileSync(f, `# ${names[i]}\nformat = 9\n\n[components]\nnames = ["methane"]\n`);
      await openFile(f);
    }
    /** Each document's text and file: its outline comes later. */
    const texts = (s: Probe) => s.docs.map(({ name, path, text, saved }) => ({ name, path, text, saved }));
    /** Typed at the end of a tab's text: heard by its document alone. */
    const type = async (name: string, line: string) => {
      const others = texts(await state(page)).filter((d) => d.name !== name);
      await page.getByRole('tab', { name: new RegExp(`^${name.replace('.', '\\.')}`) }).click();
      await page.getByRole('textbox', { name: `${name}: the text`, exact: true }).waitFor({ state: 'attached' });
      await clickText(page);
      await press(page, 'Control+End');
      await page.keyboard.type(`${line}\n`);
      const s = await until(page, `${line} in ${name}`, (x) =>
        x.docs.some((d) => d.name === name && d.text.endsWith(`"]\n${line}\n`)),
      );
      assert.deepEqual(
        texts(s).filter((d) => d.name !== name),
        others,
        `${line} in ${name} alone`,
      );
    };
    return { page, files, dialog, openFile, type, texts };
  }

  it('opens a file again after it was saved under another name', async () => {
    const { page, files, dialog, openFile, type } = await openTexts(['one.toml', 'two.toml']);
    const three = join(work, 'three.toml');
    rmSync(three, { force: true });
    await dialog('Control+Shift+S', three);
    await until(page, 'the save', (s) => s.docs[1]?.name === 'three.toml');
    await page.getByRole('tab', { name: /^one\.toml/ }).click();
    await press(page, 'Control+W');
    await until(page, 'the close', (s) => s.docs.length === 1);
    await openFile(files[1] ?? '');
    // Two documents, each with its own text and editor.
    await type('two.toml', '# in two');
    await type('three.toml', '# in three');
    noErrors(page);
    await page.context().close();
  });

  it('saves over no file that is open in another tab, and says so', async () => {
    const { page, files, dialog, type, texts } = await openTexts(['mine.toml', 'yours.toml']);
    const [mine = '', yours = ''] = files;
    await type('yours.toml', '# not saved');
    await type('mine.toml', '# written');
    const before = texts(await state(page));
    // Said even where the bottom pane was hidden.
    await press(page, 'Control+J');
    await page.locator('.bottom').waitFor({ state: 'detached' });
    // On Windows by a name in other letters: the same file there.
    await dialog('Control+Shift+S', process.platform === 'win32' ? yours.toUpperCase() : yours);
    await page.getByText(/yours\.toml is open in another tab/).waitFor();
    assert.deepEqual(texts(await state(page)), before, 'neither document changed');
    // Saved as itself, and as the other once its tab is closed.
    await dialog('Control+Shift+S', mine);
    await until(page, 'its own save', (s) => s.docs[0]?.text === s.docs[0]?.saved);
    assert.match(readFileSync(mine, 'utf8'), /# written\n$/);
    assert.doesNotMatch(readFileSync(yours, 'utf8'), /# written/, 'nor the file, saves being in order');
    await page.getByRole('tab', { name: /^yours\.toml/ }).click();
    await page.evaluate(() => ((window as unknown as { __refluxAnswers: string[] }).__refluxAnswers = ['no']));
    await press(page, 'Control+W');
    await until(page, 'the close', (s) => s.docs.length === 1);
    await dialog('Control+Shift+S', yours);
    await until(page, 'the save', (s) => s.docs[0]?.name === 'yours.toml');
    assert.match(readFileSync(yours, 'utf8'), /^# mine\.toml\n[^]*# written\n$/);
    noErrors(page);
    await page.context().close();
  });

  it('closing an unsaved document asks, and Cancel keeps it', async () => {
    const page = await open(reference);
    const area = editor(page);
    await clickText(page);
    await area.press('Control+End');
    await area.pressSequentially('# unsaved\n');
    await page.evaluate(
      () => ((window as unknown as { __refluxAnswers: string[] }).__refluxAnswers = ['cancel', 'no']),
    );
    await press(page, 'Control+W');
    await page.waitForTimeout(100);
    assert.equal((await state(page)).docs.length, 1, 'Cancel kept it');
    await press(page, 'Control+W');
    await until(page, 'the close', (x) => x.docs.length === 0);
    assert.doesNotMatch(readFileSync(reference, 'utf8'), /# unsaved/, "Don't save left the file alone");
    noErrors(page);
    await page.context().close();
  });
});

describe('the editor', () => {
  it("colours the text by the grammar and the service's tokens, hovers, completes, and goes to a definition", async () => {
    const page = await open(reference);
    const text = (await state(page)).docs[0]?.text ?? '';
    const lines = text.split('\n');
    // The feed's T: a key, a number and a unit, each in its token's colour.
    const colours = () =>
      page.evaluate(() => {
        const of = (v: string) => {
          const p = document.createElement('span');
          p.style.color = `var(${v})`;
          document.body.append(p);
          const c = getComputedStyle(p).color;
          p.remove();
          return c;
        };
        const line = [...document.querySelectorAll('.monaco-editor .view-line')].find(
          (l) => l.textContent?.replace(/\u00a0/g, ' ') === 'T = "300 K"',
        );
        const spans = [...(line?.querySelectorAll('span span') ?? [])].map((s) => [
          s.textContent?.replace(/\u00a0/g, ' ').trim(),
          getComputedStyle(s).color,
        ]);
        return { spans, key: of('--code-key'), number: of('--code-number'), unit: of('--code-unit') };
      });
    let c = await colours();
    for (let i = 0; i < 100 && !c.spans.some(([s, col]) => s === 'K' && col === c.unit); i++) {
      await page.waitForTimeout(50);
      c = await colours();
    }
    const colour = (s: string) => c.spans.find(([x]) => x === s || x?.endsWith(s))?.[1];
    assert.equal(colour('T'), c.key, JSON.stringify(c));
    assert.equal(colour('300'), c.number, JSON.stringify(c));
    assert.equal(colour('K'), c.unit, JSON.stringify(c));
    // The grammar gives those colours; the service's tokens come after, a
    // table's name bold, and the screen waits for them.
    await page.waitForFunction(() =>
      [
        ...([...document.querySelectorAll('.monaco-editor .view-line')]
          .find((l) => l.textContent === '[components]')
          ?.querySelectorAll('span span') ?? []),
      ].some((x) => Number(getComputedStyle(x).fontWeight) >= 600),
    );
    await shot(page, 'editor');

    // Completion: a new line in the cooler's table offers the keys it can
    // still take (not duty: outlet_T is set, and a heater takes one).
    const cooler = lines.indexOf('[unit.cooler]') + 1;
    await row(page, 'unit.cooler').click();
    await untilCaret(page, cooler);
    await editor(page).press('End');
    await press(page, 'Enter');
    await press(page, 'Control+Space');
    const suggest = page.locator('.suggest-widget .monaco-list-row');
    await suggest.first().waitFor();
    const offered = await suggest.allInnerTexts();
    assert.ok(
      offered.some((o) => /^pressure_drop/.test(o)),
      `the heater's keys: ${offered.join(', ')}`,
    );
    assert.ok(
      !offered.some((o) => /^(duty|outlet_T|type)\b/.test(o)),
      `none it has or can't take: ${offered.join(', ')}`,
    );
    await press(page, 'Escape');
    await press(page, 'Control+Z');
    await until(page, 'the undo', (s) => s.docs[0]?.text === text);
    // Away from the cooler, so the wait below is for the row's reveal.
    await press(page, 'Control+Home');
    await untilCaret(page, 1);

    // A definition: F12 on the stream the cooler takes in goes to where it's made.
    const inLine = lines.indexOf('in = "mixed"');
    await row(page, 'unit.cooler').click();
    await untilCaret(page, cooler);
    await press(page, 'ArrowDown');
    await press(page, 'ArrowDown');
    // The gutter is drawn at the next frame.
    await untilCaret(page, inLine + 1);
    await press(page, 'End');
    await press(page, 'ArrowLeft');
    await press(page, 'ArrowLeft');
    await press(page, 'F12');
    await untilCaret(page, lines.indexOf('out = "mixed"') + 1);

    // A hover on the stream: its two ends, from the last load.
    const stream = page
      .locator('.monaco-editor .view-line', { hasText: /^out\s=\s"mixed"$/ })
      .locator('span span', { hasText: /mixed/ })
      .last();
    await stream.hover();
    const hover = page.locator('.monaco-hover-content').first();
    await hover.waitFor();
    assert.match((await hover.innerText()).replace(/\s+/g, ' '), /stream mixed from mixer \(out\) to cooler \(in\)/);
    noErrors(page);
    await page.context().close();
  });
});

describe('the basis', () => {
  it('each editor edits the text, as one step undone byte for byte', async () => {
    const file = join(work, 'basis.toml');
    copyFileSync(reference, file);
    const original = readFileSync(file, 'utf8');
    const page = await open(file);
    const text = async () => (await state(page)).docs[0]?.text ?? '';
    // Solved once, by F5, then no more: a solve over a second isn't made again
    // at an edit, so whether a screen had one was the service's speed.
    await press(page, 'F5');
    await until(page, 'the first solve', (s) => s.solved?.status === 'solved');
    await page.getByRole('button', { name: 'Auto-solve' }).first().click();
    await until(page, 'Auto-solve off', (x) => !(x.settings as unknown as { autoSolve: boolean }).autoSolve);

    // Components: found by name and added with Enter, in the file's own case.
    await section(page, 'components');
    const find = page.getByRole('textbox', { name: 'Find a compound' });
    await find.fill('water');
    await page.getByRole('checkbox', { name: 'Add Water' }).waitFor();
    await find.press('Enter');
    await until(page, 'water added', (s) =>
      /names = \["methane", "ethane", "propane", "n-butane", "n-pentane", "water"\]/.test(s.docs[0]?.text ?? ''),
    );
    await page.getByRole('checkbox', { name: 'Remove water' }).waitFor();
    await shot(page, 'components');
    // The search keeps the focus, so its Ctrl+Z is its own: the toolbar's undoes the edit.
    await page.getByRole('button', { name: 'Undo', exact: true }).click();
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);

    // A move made from the list before it caught up with the last would be
    // built on the list before it (its second row ethane, though the file's
    // is methane by then): the form waits for its list after each change.
    await page.locator('.table[aria-busy="false"]').waitFor();
    const waited = await page.evaluate(async () => {
      const d = (window as unknown as { __reflux: { docs: { version: number }[] } }).__reflux.docs[0];
      const v = d?.version;
      const downs = () => [...document.querySelectorAll<HTMLButtonElement>('.table button[title="Move down"]')];
      downs()[0]?.click();
      while (d?.version === v) await new Promise((r) => requestAnimationFrame(r));
      const second = downs()[1];
      const disabled = !!second?.disabled;
      second?.click();
      return disabled;
    });
    assert.equal(waited, true, "the second row's move waits for the list");
    await until(page, 'the move', (s) =>
      /names = \["ethane", "methane", "propane", "n-butane", "n-pentane"\]/.test(s.docs[0]?.text ?? ''),
    );
    await page.locator('.table[aria-busy="false"]').waitFor();
    assert.match(await text(), /names = \["ethane", "methane", "propane"/, 'moved once, not twice');
    await page.getByRole('button', { name: 'Undo', exact: true }).click();
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);

    // A compound the file uses: refused with why, then removed with its uses
    // when that's asked for, never unasked.
    await page.locator('.table[aria-busy="false"]').waitFor();
    await page.getByRole('checkbox', { name: 'Remove n-pentane' }).click();
    await page
      .getByRole('alert')
      .getByText(/^n-pentane is used in the file/)
      .waitFor();
    assert.equal(await text(), original, 'nothing removed unasked');
    await page.getByRole('button', { name: 'Remove it with its uses' }).click();
    await until(page, 'the removal', (s) => !/n-pentane/.test(s.docs[0]?.text ?? ''));
    await page.getByRole('button', { name: 'Undo', exact: true }).click();
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);

    // Models: a kᵢⱼ by hand, from the matrix.
    await section(page, 'models');
    await page
      .getByRole('button', { name: /^methane with ethane:/ })
      .first()
      .click();
    await page.getByRole('textbox', { name: 'methane with ethane: k' }).fill('0.01');
    await page.getByRole('button', { name: 'Set by hand' }).click();
    await until(page, 'the pair', (s) =>
      /kij_overrides = \[\{ a = "methane", b = "ethane", k = 0\.01 \}\]/.test(s.docs[0]?.text ?? ''),
    );
    await page
      .getByRole('button', { name: /^methane with ethane: 0\.01$/ })
      .first()
      .waitFor();
    await shot(page, 'models');
    await press(page, 'Control+Z');
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);
    assert.equal(await text(), original);

    // Its equation: SRK for PR, one edit.
    await page.locator('.form[aria-busy="false"]').waitFor();
    await page.getByLabel('Equation', { exact: true }).selectOption('SRK');
    await until(page, 'the equation', (s) => /\[model\]\nequation = "SRK"/.test(s.docs[0]?.text ?? ''));
    await page.getByRole('button', { name: 'Undo', exact: true }).click();
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);
    noErrors(page);
    await page.context().close();

    // An activity model's pair by hand: MHV2's NRTL, its bank's values set as the file's own.
    const mhv2 = join(work, 'mhv2_nrtl.toml');
    copyFileSync(join(repo, 'testdata', 'flowsheets', 'mhv2_nrtl.toml'), mhv2);
    const first = readFileSync(mhv2, 'utf8');
    const nrtl = await open(mhv2);
    await section(nrtl, 'models');
    await nrtl
      .getByRole('button', { name: /^acetone with methanol:/ })
      .first()
      .click();
    await nrtl.getByRole('button', { name: 'Set by hand' }).click();
    await until(nrtl, 'the pair', (s) =>
      /\[\[model\.pairs\]\]\na = "acetone"\nb = "methanol"/.test(s.docs[0]?.text ?? ''),
    );
    await nrtl.getByRole('button', { name: 'Undo', exact: true }).click();
    await until(nrtl, 'the undo', (s) => s.docs[0]?.text === first);
    noErrors(nrtl);
    await nrtl.context().close();
  });

  it("reactions: the rate typeset, a reactor's set ticked, another law written out whole", async () => {
    const file = join(work, 'reformer.toml');
    copyFileSync(join(repo, 'testdata', 'flowsheets', 'reformer.toml'), file);
    const original = readFileSync(file, 'utf8');
    const page = await open(file);
    await section(page, 'reactions');
    await page.locator('.typeset math').first().waitFor();
    // The equation typeset, both ways: its rate has K.
    await page.getByRole('img', { name: 'CH₄ + H₂O ⇌ CO + 3 H₂' }).waitFor();
    // The verdict, a mark and its word, then its numbers by name, value and unit.
    await page.locator('.verdict', { hasText: /Balanced$/ }).waitFor();
    assert.equal(await page.locator('.verdict').first().innerText(), 'Balanced');
    assert.deepEqual((await page.locator('dl.quantities').first().innerText()).split(/\s*\n\s*/), [
      'ΔH°₂₉₈',
      '205.80',
      'kJ/mol',
      'ΔG°₂₉₈',
      '141.92',
      'kJ/mol',
      'K₂₉₈',
      '1.371×10⁻²⁵',
    ]);
    const overall = page.getByRole('checkbox', { name: / runs overall$/ });
    const counts = new Set<string>();
    const count = () =>
      page
        .locator('[data-section="reactions"]')
        .innerText()
        .then((x) => x.replace(/\s+/g, ' ').trim());
    counts.add(await count());
    await overall.click();
    // The tree reads its tables in the outline's own text: between the edit
    // and the next outline, no row reads a line moved by the edit.
    for (let i = 0; i < 40; i++) {
      counts.add(await count());
      await page.waitForTimeout(10);
    }
    assert.deepEqual([...counts], ['Reactions 3']);
    await until(page, 'the set', (s) => /reactions = \["reforming", "shift"\]/.test(s.docs[0]?.text ?? ''));
    // The click scrolled as Playwright chose, a pixel here or there: the
    // form from its top, its equation and type, for the screen.
    await page.locator('.form[aria-busy="false"]').waitFor();
    await page.locator('.form').evaluate((el) => (el.scrollTop = 0));
    await shot(page, 'reactions');
    await press(page, 'Control+Z');
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);

    // Explain at the state the form holds: the rate and the check there.
    await page.locator('.form[aria-busy="false"]').waitFor();
    await page.getByRole('button', { name: 'Explain', exact: true }).click();
    await page.getByLabel('The rate at this state').waitFor();
    assert.equal(await page.getByLabel('The rate at this state').locator('dt').innerText(), 'r');

    // The equation edited in its table: CO for CO₂, more water and hydrogen.
    await page.locator('.form').evaluate((el) => (el.scrollTop = 0));
    await page.locator('.form').getByRole('button', { name: 'Edit', exact: true }).click();
    const coefficient = (name: string) => page.getByRole('textbox', { name: `${name}'s coefficient` });
    assert.equal(await coefficient('methane').inputValue(), '-1');
    await coefficient('water').fill('-2');
    await coefficient('hydrogen').fill('4');
    await coefficient('carbon monoxide').fill('');
    await coefficient('carbon dioxide').fill('1');
    await page.locator('dl.quantities dd', { hasText: /^164\.64$/ }).waitFor();
    await page.getByRole('button', { name: 'Apply' }).click();
    await until(page, 'the equation', (s) => /equation = "CH4 \+ 2 H2O = 4 H2 \+ CO2"/.test(s.docs[0]?.text ?? ''));
    await page.getByRole('img', { name: 'CH₄ + 2 H₂O ⇌ 4 H₂ + CO₂' }).waitFor();
    await press(page, 'Control+Z');
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);

    // A new kinetic reaction: its table first, added once it balances, at mass action.
    await page.getByRole('button', { name: 'Kinetic', exact: true }).first().click();
    await page.getByRole('heading', { name: 'New kinetic reaction' }).waitFor();
    await coefficient('methane').fill('-1');
    await coefficient('water').fill('-1');
    await coefficient('carbon monoxide').fill('1');
    await coefficient('hydrogen').fill('3');
    await page.locator('.verdict', { hasText: /Balanced$/ }).waitFor();
    await page.getByRole('button', { name: 'Add', exact: true }).click();
    await until(page, 'the new reaction', (s) =>
      /\[reaction\.r4\]\nequation = "CH4 \+ H2O = 3 H2 \+ CO"\nlaw = "power_law"\nk = "1 mol\/\(kg\*s\*Pa\^2\)"\nK = "gibbs"\norders = \{ CH4 = 1, H2O = 1 \}\n/.test(
        s.docs[0]?.text ?? '',
      ),
    );
    await page.getByRole('heading', { name: 'r4' }).waitFor();
    assert.equal(await page.getByRole('radio', { name: 'Kinetic' }).getAttribute('aria-checked'), 'true');
    await press(page, 'Control+Z');
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);
    noErrors(page);
    await page.context().close();
  });

  it("conversions: each reactor's reaction, base component and conversion", async () => {
    const file = join(work, 'cat1.toml');
    copyFileSync(join(repo, 'testdata', 'flowsheets', 'cat1.toml'), file);
    const original = readFileSync(file, 'utf8');
    const page = await open(file);
    await section(page, 'reactions');
    // Run by conversion reactors: one way, its uses listed.
    await page.getByRole('img', { name: '2 H₂ + O₂ → 2 H₂O' }).waitFor();
    assert.equal(await page.getByRole('radio', { name: 'Conversion' }).getAttribute('aria-checked'), 'true');
    assert.match(
      (await page.locator('.form').innerText()).replace(/\s+/g, ' '),
      /Run by fuel cell \(conversion reactor, hydrogen by 0\.75\), afterburner \(conversion reactor, hydrogen by 1\)\./,
    );
    await page.getByRole('checkbox', { name: 'fuel cell runs methane' }).click();
    await until(page, 'the step', (s) =>
      /\{ reaction = "methane", key = "methane", conversion = 0 \}/.test(s.docs[0]?.text ?? ''),
    );
    await page.getByRole('textbox', { name: "fuel cell's conversion of methane" }).fill('0.5');
    await page.getByRole('textbox', { name: "fuel cell's conversion of methane" }).press('Tab');
    await until(page, 'the conversion', (s) =>
      /\{ reaction = "methane", key = "methane", conversion = 0\.5 \}/.test(s.docs[0]?.text ?? ''),
    );
    // Auto-solve's answer opens the results, and the form is narrower and longer for it.
    await until(page, 'the solve', (s) => s.solved?.status === 'solved');
    await pane(page).waitFor();
    await page.locator('.form[aria-busy="false"]').waitFor();
    await page.locator('.form').evaluate((el) => (el.scrollTop = el.scrollHeight));
    await shot(page, 'conversions');
    await page.getByRole('combobox', { name: "fuel cell's base component of methane" }).selectOption('oxygen');
    await until(page, 'the key', (s) =>
      /\{ reaction = "methane", key = "oxygen", conversion = 0\.5 \}/.test(s.docs[0]?.text ?? ''),
    );
    for (let i = 0; i < 3; i++) await page.getByRole('button', { name: 'Undo', exact: true }).click();
    await until(page, 'the undo', (s) => s.docs[0]?.text === original);
    noErrors(page);
    await page.context().close();
  });
});

describe("the web view's own keys and menu (the owner's notes of 2026-12-23)", () => {
  it('reloads nothing, shows no menu of its own, and offers nothing typed before', async () => {
    const page = await open(reference);
    await clickText(page);
    await press(page, 'Control+End');
    await page.keyboard.insertText('# kept\n');
    await page.evaluate(() => ((window as unknown as { kept: boolean }).kept = true));
    // Each prevented wherever the focus is: a reload would lose the edit.
    for (const at of ['text', 'tree']) {
      if (at === 'tree') await row(page, 'unit.cooler').click();
      for (const key of [
        'Control+R',
        'Control+Shift+R',
        'Control+F5',
        'Shift+F5',
        'Control+P',
        'F3',
        'F7',
        'Alt+ArrowLeft',
      ]) {
        await press(page, key);
        if (key === 'Control+P') await press(page, 'Escape');
      }
    }
    await page.waitForTimeout(300);
    assert.equal(await page.evaluate(() => (window as unknown as { kept?: boolean }).kept), true, 'the same page');
    assert.match((await state(page)).docs[0]?.text ?? '', /# kept/);
    const prevented = (selector: string) =>
      page
        .locator(selector)
        .first()
        .evaluate((e) => !e.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true })));
    for (const s of ['[data-id="unit.cooler"]', '.toolbar', '.status', '.monaco-editor .view-lines'])
      assert.equal(await prevented(s), true, `${s}: no menu of the web view's`);
    // A unit's form open on the diagram, its fields among the window's.
    await press(page, 'Control+E');
    await page.locator('.canvas [role=option]').first().waitFor();
    await page.locator('.canvas').first().focus();
    await press(page, 'Enter');
    await page.getByRole('dialog', { name: "cooler's settings" }).waitFor();
    assert.equal(await prevented('[role=dialog] input'), false, 'a field keeps cut, copy and paste');
    const fields = page.locator('input:not([type=checkbox]):not([type=radio])');
    assert.ok((await fields.count()) > 1);
    for (const f of await fields.all()) assert.equal(await f.getAttribute('autocomplete'), 'off');
    noErrors(page);
    await page.context().close();
  });

  it('zooms the whole interface by Ctrl+Plus, Ctrl+Minus and Ctrl+0, kept between sessions', async () => {
    const page = await open(reference, '', 'diagram');
    const zoom = () => page.evaluate(() => (window as unknown as { __refluxZoom?: number }).__refluxZoom);
    const to = (z: number) =>
      page.waitForFunction((x) => (window as unknown as { __refluxZoom?: number }).__refluxZoom === x, z);
    await to(1);
    await press(page, 'Control+Equal');
    await to(1.1);
    await press(page, 'Control+Shift+Equal');
    await to(1.25);
    await press(page, 'Control+NumpadAdd');
    await to(1.5);
    await press(page, 'Control+Minus');
    await to(1.25);
    await press(page, 'Control+NumpadSubtract');
    await to(1.1);
    // From inside a field and the text's editor too.
    await press(page, 'Control+E');
    await clickText(page);
    await press(page, 'Control+Equal');
    await to(1.25);
    await page.reload();
    await until(page, 'the service', (s) => s.serviceState === 'ready');
    await to(1.25);
    await press(page, 'Control+0');
    await to(1);
    // And from Settings, by name.
    await press(page, 'Control+,');
    await page.getByLabel('Zoom', { exact: true }).selectOption('2');
    await to(2);
    assert.equal(await zoom(), 2);
    noErrors(page);
    await page.context().close();
  });

  it('fits at twice its size: no pane over another, nothing wider than the window', async () => {
    const page = await open(reference, '', 'diagram');
    await press(page, 'F5');
    await until(page, 'the solve', (x) => x.solved?.status === 'solved');
    // Twice the size in a 1440 × 900 window is a page of 720 × 450.
    await page.setViewportSize({ width: 720, height: 450 });
    await page.waitForTimeout(200);
    const wide = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(wide <= 0, `${wide} px wider than the window`);
    const boxes = await Promise.all(
      ['aside.tree', '.canvas', '.inspector'].map((s) => page.locator(s).first().boundingBox()),
    );
    const [tree, canvas, inspector] = boxes;
    assert.ok(tree && canvas && inspector);
    assert.ok(tree.x + tree.width <= canvas.x + 1 && canvas.x + canvas.width <= inspector.x + 1, JSON.stringify(boxes));
    assert.ok(canvas.width >= 200, `the diagram keeps ${canvas.width} px`);
    noErrors(page);
    await page.context().close();
  });
});

describe('the diagram', () => {
  /** A unit's block on the diagram. */
  const block = (page: Page, name: string) => page.getByRole('option', { name: `unit ${name}`, exact: true });
  /** Its symbol's box, where a click or drag takes it: the block's group holds its name beside it too. */
  const body = (page: Page, name: string) => block(page, name).locator('.hit');
  /** The form of the unit or feed chosen, beside it. */
  const settings = (page: Page) => page.getByRole('dialog', { name: /'s settings$/ });
  const form = (page: Page, name: string) => page.getByRole('dialog', { name: `${name}'s settings`, exact: true });
  const palette = (page: Page) => page.getByRole('toolbar', { name: 'Units' });
  const unitOf = (page: Page, name: string) => palette(page).getByRole('button', { name, exact: true });
  /** The middle of an element, px in the page. */
  const middle = async (page: Page, l: ReturnType<Page['locator']>) => {
    const b = await l.boundingBox();
    assert.ok(b);
    return { x: b.x + b.width / 2, y: b.y + b.height / 2 };
  };
  /** A block clicked in its box's middle, as by hand (its symbol over the box takes the click). */
  const clickBlock = async (page: Page, name: string) => {
    // Another unit's form may be over it: closed, as by hand.
    if (await settings(page).count()) await settings(page).getByRole('button', { name: 'Close', exact: true }).click();
    const m = await middle(page, body(page, name));
    await page.mouse.click(m.x, m.y);
  };
  const text = async (page: Page) => (await state(page)).docs[0]?.text ?? '';
  /** Undone from the toolbar until the text is the file's again. */
  async function undoAll(page: Page, original: string) {
    for (let i = 0; i < 4 && (await text(page)) !== original; i++) {
      await page.getByRole('button', { name: 'Undo', exact: true }).click();
      await page.waitForTimeout(100);
    }
    await until(page, 'the undo', (x) => x.docs[0]?.text === original);
    // The next edit is built on the drawing: once it's of this text again.
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
  }

  it('reaches every control by keyboard (criterion 11)', async () => {
    const page = await open(reference, '', 'diagram');
    // Tab from the top reaches every region of the window, each control
    // showing the keyboard's 2 px accent outline. The results shown, and a
    // unit's form, whose fields are among them.
    await press(page, 'F5');
    await until(page, 'the solve', (x) => x.solved?.status === 'solved');
    await clickBlock(page, 'cooler');
    await form(page, 'cooler').waitFor();
    await page.evaluate(() => (document.activeElement as HTMLElement | null)?.blur());
    const regions = new Set<string>();
    for (let i = 0; i < 120; i++) {
      await press(page, 'Tab');
      const at = await page.evaluate(() => {
        const a = document.activeElement;
        if (!a || a === document.body) return null;
        const r = a.closest(
          'nav,[role=dialog],[role=toolbar],[role=tree],[role=tablist],[role=listbox],aside,footer,.monaco-editor',
        );
        const o = getComputedStyle(a);
        return {
          region: r
            ? `${r.getAttribute('role') ?? r.tagName.toLowerCase()} ${r.getAttribute('aria-label') ?? ''}`.trim()
            : '',
          outline: a.closest('.monaco-editor') ? 'monaco' : `${o.outlineStyle} ${o.outlineWidth}`,
        };
      });
      if (!at) continue;
      regions.add(at.region);
      assert.ok(at.outline === 'monaco' || at.outline === 'solid 2px', `${at.region}: outline ${at.outline}`);
    }
    for (const r of [
      'nav Menus',
      'toolbar Toolbar',
      'tree Model tree',
      'toolbar Diagram',
      'toolbar Units',
      'listbox',
      "dialog cooler's settings",
      'aside Results of the selection',
    ])
      assert.ok(
        [...regions].some((x) => x.startsWith(r)),
        `Tab reaches ${r}: ${[...regions].join(', ')}`,
      );
    // Each control a pointer can use is in the tab order, or a member of a
    // composite that is (a tree, tabs, a toolbar, a listbox: the arrows move
    // inside it), or one of four with a key of its own, named here with it.
    const audit = () =>
      page.evaluate(() => {
        const composite =
          '[role=tree],[role=tablist],[role=toolbar],[role=listbox],[role=radiogroup],[role=menu],[role=menubar],[role=grid]';
        const keyed = [
          '.away', // a menu's or a dialog's backdrop: Esc closes what it covers
          'button.x', // a tab's close: Ctrl+W
          'button.chev', // a tree row's open and close: the tree's arrows
          'circle.port', // a unit's port: its form's Connections join and name its streams
          'path.reach', // a stream's line: its row in the tree chooses it
        ];
        const seen = (e: Element) => {
          const r = e.getBoundingClientRect();
          return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden';
        };
        const tabbable = (e: Element) => (e as HTMLElement).tabIndex >= 0 && seen(e);
        const controls = [
          ...document.querySelectorAll(
            'button,input,select,textarea,a[href],[role=button],[role=tab],[role=treeitem],[role=option],[role=radio],[role=menuitem],[role=checkbox]',
          ),
        ].filter(
          (e) => seen(e) && !(e as HTMLButtonElement).disabled && !e.closest('.monaco-editor'), // Monaco keeps its own
        );
        const bad: string[] = [];
        for (const e of controls) {
          if (tabbable(e) || keyed.some((k) => e.matches(k))) continue;
          const c = e.parentElement?.closest(composite);
          // A menu opened holds the focus itself, its items by aria-activedescendant.
          if (c && (c === document.activeElement || tabbable(c) || [...c.querySelectorAll('*')].some(tabbable)))
            continue;
          bad.push(
            `${e.tagName.toLowerCase()} "${e.getAttribute('aria-label') ?? e.textContent?.trim().slice(0, 30)}"`,
          );
        }
        return { controls: controls.length, bad };
      });
    const screens: [string, () => Promise<unknown>][] = [
      ['the diagram', async () => {}],
      ["a unit's form", () => clickBlock(page, 'drum')],
      [
        "a unit's menu",
        async () => {
          await press(page, 'Escape');
          await page.locator('.canvas').first().focus();
          await press(page, 'Shift+F10');
          await page.getByRole('menu', { name: 'drum' }).waitFor();
        },
      ],
      [
        'New plot',
        async () => {
          await press(page, 'Escape');
          await page.getByRole('tab', { name: /^Plots/ }).click();
          await page.getByRole('button', { name: 'New plot…' }).click();
          await page.getByRole('dialog', { name: 'New plot' }).waitFor();
        },
      ],
      [
        'the text',
        async () => {
          await press(page, 'Escape');
          await press(page, 'Control+E');
        },
      ],
      ['Components', () => section(page, 'components')],
      ['Models', () => section(page, 'models')],
      ['Reactions', () => section(page, 'reactions')],
      ['Units of measure', () => section(page, 'units')],
      ['the File menu', () => page.getByRole('button', { name: 'File', exact: true }).click()],
    ];
    for (const [name, go] of screens) {
      await go();
      await page.waitForTimeout(150);
      const a = await audit();
      assert.ok(a.controls > 10, `${name}: ${a.controls} controls read`);
      assert.deepEqual(a.bad, [], `${name}: out of the keyboard's reach`);
    }
    await press(page, 'Escape');

    noErrors(page);
    await page.context().close();
  });

  it('opens a flowsheet in its diagram, solved and coloured by state, light and dark (criterion 6)', async () => {
    const answers = holding();
    const page = await open(reference, '', 'diagram', answers.first);
    assert.equal(await page.getByRole('textbox', { name: /the text/ }).count(), 0, 'the text not shown');
    assert.equal(await page.locator('.canvas [role=option]').count(), 7 + 1 + 3, 'seven units, a feed, three products');
    await press(page, 'F5');
    await until(page, 'the solve', (x) => x.solved?.status === 'solved');
    // A click opens the unit's form beside it, its results at the right.
    await clickBlock(page, 'drum');
    await until(page, 'the drum selected', (x) => x.selected?.id === 'unit.drum');
    assert.match(await pane(page).innerText(), /drum\s+Flash drum/);
    const drum = form(page, 'drum');
    await drum.waitFor();
    // The keyboard's outline is the keyboard's: none round the canvas for a click.
    const outline = () =>
      page.evaluate(() => getComputedStyle(document.querySelector('.canvas') as Element, '::after').outlineStyle);
    assert.equal(await outline(), 'none');
    const [of, over] = [await body(page, 'drum').boundingBox(), await drum.boundingBox()];
    assert.ok(of && over);
    assert.ok(
      over.x >= of.x + of.width ||
        over.x + over.width <= of.x ||
        over.y >= of.y + of.height ||
        over.y + over.height <= of.y,
      'beside the drum, never over it',
    );
    await shot(page, 'diagram');
    await press(page, 'Escape');
    await drum.waitFor({ state: 'detached' });
    assert.equal(await outline(), 'solid', 'round it once the keyboard works it');
    assert.equal((await state(page)).selected?.id, 'unit.drum', 'still chosen');
    // Laid out by its key (the owner's notes of 2026-12-23): the drum moved
    // a cell, then the whole laid out again, one edit, undone; laid out so
    // already, said so.
    const before = (await state(page)).docs[0]?.text ?? '';
    await press(page, 'ArrowRight');
    await until(page, 'the nudge', (x) => /^\[diagram\.unit\.drum\]/m.test(x.docs[0]?.text ?? ''));
    const nudged = (await state(page)).docs[0]?.text ?? '';
    await press(page, 'Control+Shift+L');
    await until(page, 'the layout', (x) => (x.docs[0]?.text ?? nudged) !== nudged);
    await press(page, 'Control+Z');
    await until(page, 'the layout undone', (x) => x.docs[0]?.text === nudged);
    // Asked for before the drawing has followed the undo, it waits for it.
    answers.hold();
    await press(page, 'Control+Z');
    await until(page, 'the nudge undone', (x) => x.docs[0]?.text === before);
    await press(page, 'Control+Shift+L');
    answers.release();
    await until(page, 'the note', (x) => x.notes.some((n) => /laid out so already/.test(n.message)));
    await chooseTheme(page, 'dark');
    // The other view and back, by its key: one document, two views.
    await press(page, 'Control+E');
    await editor(page).waitFor({ state: 'attached' });
    await press(page, 'Control+E');
    await diagram(page).waitFor();
    noErrors(page);
    await page.context().close();
  });

  it("undoes an edit made before the text's editor has loaded, before it has and after", async () => {
    // Monaco comes after the window is up, and holds the history: a unit put
    // down before it came could never be undone.
    const file = join(work, 'early.toml');
    copyFileSync(reference, file);
    const original = readFileSync(file, 'utf8');
    let letIn = () => {};
    const held = new Promise<void>((r) => (letIn = r));
    const page = await open(file, '', 'diagram', (p) =>
      p.route('**/src/editor/host.ts*', async (r) => {
        await held;
        await r.continue();
      }),
    );
    const loaded = () => page.evaluate(() => !!(window as unknown as { __reflux: { host: unknown } }).__reflux.host);
    const undo = page.getByRole('button', { name: 'Undo', exact: true });
    const redo = page.getByRole('button', { name: 'Redo', exact: true });
    const put = async (type: string, name: string) => {
      await page.locator('.canvas[aria-busy="false"]').first().waitFor();
      await unitOf(page, type).focus();
      await press(page, 'Enter');
      await form(page, name).waitFor();
      return text(page);
    };
    const one = await put('Pump', 'pump1');
    const two = await put('Valve', 'valve1');
    assert.ok(original !== one && one !== two);
    for (const want of [one, original]) {
      await undo.click();
      assert.equal(await text(page), want);
    }
    assert.equal(await put('Pump', 'pump1'), one);
    assert.equal(await put('Valve', 'valve1'), two);
    assert.equal(await loaded(), false, 'all of it before the editor');

    letIn();
    while (!(await loaded())) await page.waitForTimeout(25);
    assert.equal(await text(page), two, 'nothing changed by its coming');
    for (const want of [one, original]) {
      await undo.click();
      assert.equal(await text(page), want);
    }
    for (const want of [one, two]) {
      await redo.click();
      assert.equal(await text(page), want);
    }
    noErrors(page);
    await page.context().close();
  });

  it('edits the file from the diagram, each change one undo with the text (criteria 3 and 13)', async () => {
    const file = join(work, 'diagram.toml');
    copyFileSync(reference, file);
    const original = readFileSync(file, 'utf8');
    const page = await open(file, '', 'diagram');

    // A block dragged: every block's place written, the file's first layout.
    const from = await middle(page, body(page, 'split'));
    await page.mouse.move(from.x, from.y);
    await page.mouse.down();
    await page.mouse.move(from.x + 24, from.y + 40, { steps: 6 });
    await page.mouse.up();
    let t = (await until(page, 'the move', (x) => /\[diagram\.unit\.split\]/.test(x.docs[0]?.text ?? ''))).docs[0]
      ?.text;
    for (const u of ['mixer', 'cooler', 'drum', 'split', 'pump', 'valve', 'second'])
      assert.match(t ?? '', new RegExp(`\\[diagram\\.unit\\.${u}\\]\\nat = \\[\\d+, \\d+\\]`));
    await undoAll(page, original);

    // Flipped by its key, in the file as a word.
    await clickBlock(page, 'split');
    await press(page, 'Control+Shift+H');
    t = (await until(page, 'the flip', (x) => /flip = "horizontal"/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[diagram\.unit\.split\]\nat = \[\d+, \d+\]\nflip = "horizontal"/);
    await undoAll(page, original);

    // Deleted: its streams joined, so the file still loads.
    await clickBlock(page, 'cooler');
    await press(page, 'Delete');
    t = (await until(page, 'the delete', (x) => !/\[unit\.cooler\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.drum\]\ntype = "flash_drum"\nin = "mixed"\n/, 'its streams joined');
    await until(page, 'the check', (x) => !x.notes.some((n) => /wasn't|refused/i.test(n.message)));
    await undoAll(page, original);

    // Renamed by F2: the unit and every name of it.
    await clickBlock(page, 'second');
    await press(page, 'F2');
    const name = page.getByRole('textbox', { name: 'New name' });
    await name.waitFor();
    // Over the unit's name, not a palette's width (40 px) to its left: the
    // field starts where the drum's name does (step 17).
    const field = await name.boundingBox();
    const label = await page
      .getByRole('option', { name: 'unit second', exact: true })
      .locator('text.uname')
      .boundingBox();
    assert.ok(field && label);
    assert.ok(
      Math.abs(field.x - label.x) < 8 && Math.abs(field.y - label.y) < 20,
      `the field at ${JSON.stringify(field)}, the name at ${JSON.stringify(label)}`,
    );
    await name.fill('flash2');
    await name.press('Enter');
    t = (await until(page, 'the rename', (x) => /\[unit\.flash2\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.doesNotMatch(t ?? '', /\[unit\.second\]/);
    await undoAll(page, original);
    // A stream by its tag: the feed's table and every port that names it.
    const tag = await middle(page, page.getByRole('option', { name: 'feed feed', exact: true }).locator('.hit'));
    await page.mouse.click(tag.x, tag.y);
    await press(page, 'F2');
    await name.waitFor();
    await name.fill('inflow');
    await name.press('Enter');
    t = (await until(page, 'the stream renamed', (x) => /\[feed\.inflow\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /in = \["inflow", "recycle"\]/);
    await undoAll(page, original);

    // A heater from the palette onto the stream between cooler and drum, by
    // pointer events as in Tauri's window (whose file drops take HTML5's
    // drag and drop on Windows): dragged, then armed by a click and clicked.
    const cooler = await middle(page, body(page, 'cooler'));
    const drum = await middle(page, body(page, 'drum'));
    const cold = { x: (cooler.x + drum.x) / 2, y: cooler.y };
    const heater = await middle(page, unitOf(page, 'Heater or cooler'));
    await page.mouse.move(heater.x, heater.y);
    await page.mouse.down();
    await page.mouse.move(cold.x, cold.y, { steps: 8 });
    await page.locator('.canvas .ghost').waitFor();
    assert.equal(await page.locator('.canvas .target').count(), 1, 'the stream it would take, marked');
    await page.mouse.up();
    t = (await until(page, 'the insert', (x) => /\[unit\.heater1\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.heater1\]\ntype = "heater"\nin = "cold"/);
    assert.match(t ?? '', /\[diagram\.unit\.heater1\]/);
    await undoAll(page, original);
    await page.mouse.click(heater.x, heater.y);
    await page.mouse.move(cold.x, cold.y, { steps: 4 });
    await page.mouse.click(cold.x, cold.y);
    await until(page, 'the click', (x) => /\[unit\.heater1\]/.test(x.docs[0]?.text ?? ''));
    await undoAll(page, original);
    // And by keyboard (criterion 11): the cooler selected, the palette's
    // Heater by its arrows, Enter; it goes on the stream leaving the cooler.
    await clickBlock(page, 'cooler');
    await palette(page).locator('[tabindex="0"]').focus();
    for (
      let i = 0;
      i < 20 && (await page.evaluate(() => document.activeElement?.ariaLabel)) !== 'Heater or cooler';
      i++
    )
      await press(page, 'ArrowDown');
    await press(page, 'Enter');
    t = (await until(page, 'the key', (x) => /\[unit\.heater1\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.heater1\]\ntype = "heater"\nin = "cold"/);
    await undoAll(page, original);

    // Off every stream (the owner's notes of 2026-12-23): the heater put
    // with its ports open, each drawn so; its outlet dragged to nothing, a
    // product; its inlet still open, said at its "".
    const canvas = await page.locator('.canvas .view').boundingBox();
    assert.ok(canvas);
    let empty: { x: number; y: number } | null = null;
    await page.mouse.move(heater.x, heater.y);
    await page.mouse.down();
    for (const [fx, fy] of [
      [0.1, 0.9],
      [0.9, 0.9],
      [0.1, 0.15],
      [0.9, 0.15],
      [0.5, 0.9],
    ] as const) {
      const p = { x: canvas.x + fx * canvas.width, y: canvas.y + fy * canvas.height };
      await page.mouse.move(p.x, p.y, { steps: 4 });
      const bare = await page.evaluate(
        ({ x, y }) => !document.elementFromPoint(x, y)?.closest('.node, .reach, .stream, [role=dialog]'),
        p,
      );
      if (bare && (await page.locator('.canvas .target').count()) === 0) {
        empty = p;
        break;
      }
    }
    assert.ok(empty, 'a place on the canvas off every stream and block');
    await page.mouse.up();
    t = (await until(page, 'the open insert', (x) => /\[unit\.heater1\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.heater1\]\ntype = "heater"\nin = ""\nout = ""\n/);
    assert.match(t ?? '', /format = 9/);
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    const outlet = page.getByRole('button', { name: "heater1's out, open", exact: true });
    await outlet.waitFor();
    assert.equal(await page.locator('.port.open').count(), 2, 'both its ports open');
    const o = await middle(page, outlet);
    await page.mouse.move(o.x, o.y);
    await page.mouse.down();
    await page.mouse.move(o.x + 3 * 16, o.y, { steps: 6 });
    await page.mouse.up();
    t = (await until(page, 'the product', (x) => /out = "heater1_out1"/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.heater1\]\ntype = "heater"\nin = ""\nout = "heater1_out1"\n/);
    // What its inlet lacks, on its mark (an SVG title, never "visible"): not
    // finished, not wrong.
    await page
      .locator('.canvas title', { hasText: "Not finished: Join heater1's inlet to a stream." })
      .first()
      .waitFor({ state: 'attached' });
    // Once the diagram is drawn from the new text: its inlet still open.
    await page.waitForFunction(() => document.querySelectorAll('.port.open').length === 1);
    await undoAll(page, original);

    // A value from its form: one `set` edit, in the unit beside it.
    await clickBlock(page, 'cooler');
    const outletT = form(page, 'cooler').getByRole('textbox', { name: 'Outlet temperature' });
    assert.equal(await outletT.inputValue(), '230');
    await outletT.fill('250');
    await outletT.press('Enter');
    await until(page, 'the set', (x) => /outlet_T = "250 K"/.test(x.docs[0]?.text ?? ''));
    await undoAll(page, original);

    assert.equal(readFileSync(file, 'utf8'), original, 'nothing saved');
    noErrors(page);
    await page.context().close();
  });

  it('a new flowsheet says what it lacks, then takes a unit dropped off every stream', async () => {
    const page = await open(undefined, '');
    await press(page, 'Control+N');
    await until(page, 'the new flowsheet', (x) => x.docs.length === 1);
    await page.getByRole('tab', { name: /^flowsheet-1\.toml/ }).click();
    // A file with no unit opens in its text: its diagram by Ctrl+E.
    await press(page, 'Control+E');
    await until(
      page,
      'its diagram',
      (x) => x.area.groups[0]?.tabs.some((t) => t.kind === 'text' && t.view === 'diagram') ?? false,
    );
    // No component yet: the drawing says so, and a unit dropped says why
    // it isn't added (it had vanished without a word).
    await page.locator('.canvas text.empty', { hasText: /needs at least one component\.$/ }).waitFor();
    // Not finished, not wrong (the owner's notes of 2026-12-23): no error in
    // the tree or Messages, the status bar saying so, and F5 no failure but
    // the list of what's left to do.
    const lacks = async (what: RegExp) => {
      await page
        .locator('footer.status')
        .getByRole('button', { name: /things? to do before it solves$/ })
        .waitFor();
      assert.equal(await page.locator('[role=tree] .mk.error, [role=tree] .mk.failed').count(), 0, 'no error marked');
      await press(page, 'F5');
      await page.locator('.results').getByText(what).waitFor();
      assert.equal(await page.locator('.results').getByText('Error', { exact: true }).count(), 0);
      const s = await state(page);
      assert.equal(s.solved, null, 'nothing solved, so nothing failed');
      assert.doesNotMatch(await page.locator('footer.status').innerText(), /Failed/);
    };
    await lacks(/needs at least one component/);
    // The grid under the whole canvas before there's a unit, not 800 × 600 of it.
    const covers = await page.evaluate(() => {
      const c = document.querySelector('.canvas .view')?.getBoundingClientRect();
      const g = document.querySelector('.canvas rect[fill$="-major)"]')?.getBoundingClientRect();
      return !!c && !!g && g.left <= c.left && g.top <= c.top && g.right >= c.right && g.bottom >= c.bottom;
    });
    assert.equal(covers, true, 'the grid covers the canvas');
    const heater = await middle(page, unitOf(page, 'Heater or cooler'));
    const canvas = await page.locator('.canvas').first().boundingBox();
    assert.ok(canvas);
    const spot = { x: canvas.x + canvas.width / 2, y: canvas.y + canvas.height / 2 };
    const drop = async () => {
      await page.mouse.move(heater.x, heater.y);
      await page.mouse.down();
      await page.mouse.move(spot.x, spot.y, { steps: 8 });
      await page.mouse.up();
    };
    await drop();
    await until(page, 'the note', (x) => x.notes.some((n) => /A unit can be added once it loads\.$/.test(n.message)));
    assert.doesNotMatch((await state(page)).docs[0]?.text ?? '', /\[unit\./);
    // A component, and it loads with nothing in it (no feed, no unit): the
    // drawing says what to do, and the heater dropped is added, its ports
    // open, with no feed yet.
    await press(page, 'Control+E');
    const t0 = (await state(page)).docs[0]?.text ?? '';
    await replaceText(page, t0.replace('names = []', 'names = ["methane"]'));
    await press(page, 'Control+E');
    await page.locator('.canvas text.empty', { hasText: 'drag a unit or a feed from the list' }).waitFor();
    await drop();
    const t = (await until(page, 'the heater', (x) => /\[unit\.heater1\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.heater1\]\ntype = "heater"\nin = ""\nout = ""\n/);
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    await page.waitForFunction(() => document.querySelectorAll('.port.open').length === 2);
    await row(page, 'unit.heater1').getByLabel('Not finished').waitFor();
    await lacks(/Join heater1's inlet to a stream\./);
    noErrors(page);
    await page.context().close();
  });

  it("a feed from the palette: its state given where it's dropped, joined to an open inlet or not, then solved", async () => {
    // The owner's choice of 2026-12-23: a Feed in the palette, its T, P,
    // flow and composition typed in a form where it's let go, every number
    // the user's; on a unit's open inlet the two are joined.
    const page = await open(undefined, '');
    await press(page, 'Control+N');
    await until(page, 'the new flowsheet', (x) => x.docs.length === 1);
    await page.getByRole('tab', { name: /^flowsheet-1\.toml/ }).click();
    const t0 = (await state(page)).docs[0]?.text ?? '';
    await replaceText(page, t0.replace('names = []', 'names = ["methane"]'));
    await press(page, 'Control+E');
    await page.locator('.canvas text.empty', { hasText: 'drag a unit or a feed from the list' }).waitFor();
    const heater = await middle(page, unitOf(page, 'Heater or cooler'));
    const canvas = await page.locator('.canvas').first().boundingBox();
    assert.ok(canvas);
    await page.mouse.move(heater.x, heater.y);
    await page.mouse.down();
    await page.mouse.move(canvas.x + canvas.width / 2, canvas.y + canvas.height / 2, { steps: 8 });
    await page.mouse.up();
    await until(page, 'the heater', (x) => /\[unit\.heater1\]/.test(x.docs[0]?.text ?? ''));
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    const inlet = page.getByRole('button', { name: "heater1's in, open", exact: true });
    await inlet.waitFor();

    // The Feed let go on the heater's open inlet: the form says it joins it.
    const feed = await middle(page, unitOf(page, 'Feed'));
    const at = await middle(page, inlet);
    await page.mouse.move(feed.x, feed.y);
    await page.mouse.down();
    await page.mouse.move(at.x, at.y, { steps: 10 });
    await page.locator('.canvas circle.aim').waitFor();
    await page.mouse.up();
    const form = page.getByRole('dialog', { name: 'New feed' });
    await form.waitFor();
    // The heater's own form gave way to it.
    assert.equal(await settings(page).count(), 0);
    await form.getByText("to heater1's in").waitFor();
    assert.equal(await form.getByLabel('Name').inputValue(), 'feed1');
    // One compound is the whole feed; nothing else is filled in for the user.
    await form.getByLabel('methane').waitFor();
    assert.equal(await form.getByLabel('methane').inputValue(), '1');
    assert.equal(await form.getByLabel('Temperature', { exact: true }).inputValue(), '');
    // Sent empty: each number it lacks said at its field, nothing written.
    await form.getByRole('button', { name: 'Add feed' }).click();
    assert.equal(await form.getByText('Needed.').count(), 3);
    assert.doesNotMatch((await state(page)).docs[0]?.text ?? '', /\[feed\./);
    await form.getByLabel('Temperature', { exact: true }).fill('300');
    await form.getByLabel("Temperature's unit").selectOption('K');
    await form.getByLabel('Pressure', { exact: true }).fill('1');
    await form.getByLabel("Pressure's unit").selectOption('bar');
    await form.getByLabel('Flow', { exact: true }).fill('10');
    await form.getByLabel("Flow's unit").selectOption('mol/s');
    await shot(page, 'feed');
    // The service refuses a feed the file can't load, and the form says why.
    await form.getByLabel('Temperature', { exact: true }).fill('-5');
    await form.getByRole('button', { name: 'Add feed' }).click();
    await form.getByRole('alert').waitFor();
    assert.match((await form.getByRole('alert').textContent()) ?? '', /not above absolute zero/);
    assert.doesNotMatch((await state(page)).docs[0]?.text ?? '', /\[feed\./);
    await form.getByLabel('Temperature', { exact: true }).fill('300');
    await form.getByRole('button', { name: 'Add feed' }).click();
    await form.waitFor({ state: 'detached' });
    let t = (await until(page, 'the feed', (x) => /in = "feed1"/.test(x.docs[0]?.text ?? ''))).docs[0]?.text ?? '';
    assert.match(
      t,
      /\[feed\.feed1\]\nT = "300 K"\nP = "1 bar"\nflow = "10 mol\/s"\nmole_fractions = \{ methane = 1 \}\n/,
    );
    assert.match(t, /\[unit\.heater1\]\ntype = "heater"\nin = "feed1"\nout = ""\n/);
    assert.match(t, /\[diagram\.stream\.feed1\]\nat = \[/);
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    await page.waitForFunction(() => document.querySelectorAll('.port.open').length === 1);

    // By keyboard, with a feed selected: the form opens left of everything,
    // and Esc puts it back with nothing written.
    await unitOf(page, 'Feed').focus();
    await press(page, 'Enter');
    await form.waitFor();
    assert.equal(await form.getByLabel('Name').inputValue(), 'feed2');
    await form.getByText("to heater1's in").waitFor({ state: 'detached' });
    await press(page, 'Escape');
    await form.waitFor({ state: 'detached' });
    assert.doesNotMatch((await state(page)).docs[0]?.text ?? '', /feed2/);
    // Given its state, it's added though no unit takes it (format 9): its
    // end drawn open, what it lacks at its name; Delete takes it out.
    await unitOf(page, 'Feed').focus();
    await press(page, 'Enter');
    await form.getByLabel('Temperature', { exact: true }).fill('320');
    await form.getByLabel("Temperature's unit").selectOption('K');
    await form.getByLabel('Pressure', { exact: true }).fill('2');
    await form.getByLabel("Pressure's unit").selectOption('bar');
    await form.getByLabel('Flow', { exact: true }).fill('1');
    await form.getByLabel("Flow's unit").selectOption('mol/s');
    await press(page, 'Enter');
    await form.waitFor({ state: 'detached' });
    t =
      (await until(page, 'the second feed', (x) => /\[feed\.feed2\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text ?? '';
    assert.doesNotMatch(t, /in = "feed2"/);
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    await page.getByRole('button', { name: "feed2's feed2, open", exact: true }).waitFor();
    await page
      .locator('.canvas title', { hasText: 'Not finished: feed feed2 goes to no inlet: join it to a unit to solve' })
      .first()
      .waitFor({ state: 'attached' });
    // It's the one chosen, whatever line the text behind has its caret on:
    // Delete had taken the heater out (the text's caret, carried along by the
    // edit, chose the unit it landed in).
    assert.equal((await state(page)).selected?.id, 'feed.feed2');
    await page.locator('.canvas').first().focus();
    await press(page, 'Delete');
    t = (await until(page, 'the second feed gone', (x) => !/feed2/.test(x.docs[0]?.text ?? ''))).docs[0]?.text ?? '';
    assert.match(t, /\[unit\.heater1\]/, 'the feed alone');

    // The heater's heat, which nothing made up for it, given in its form;
    // its outlet a product, and it solves.
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    await clickBlock(page, 'heater1');
    const own = settings(page);
    await own.getByRole('combobox', { name: 'Given by' }).selectOption('Heat added');
    const duty = own.getByRole('textbox', { name: 'Heat added' });
    // On to its unit at once, before the file has the number: both kept.
    await duty.fill('5');
    await duty.press('Tab');
    await own.getByRole('combobox', { name: "Heat added's unit" }).selectOption('kW');
    await until(page, 'the heat', (x) => /\nduty = "5 kW"\n/.test(x.docs[0]?.text ?? ''));
    await press(page, 'Escape');
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    const outlet = page.getByRole('button', { name: "heater1's out, open", exact: true });
    const o = await middle(page, outlet);
    await page.mouse.move(o.x, o.y);
    await page.mouse.down();
    await page.mouse.move(o.x + 3 * 16, o.y, { steps: 6 });
    await page.mouse.up();
    await until(page, 'the product', (x) => /out = "heater1_out1"/.test(x.docs[0]?.text ?? ''));
    await page.waitForFunction(() => document.querySelectorAll('.port.open').length === 0);
    // The tree has the flowsheet's streams before any solve, and a product
    // chosen on the drawing is chosen in the tree, its closed group opened,
    // and in the inspector; the canvas clicked clears it (the owner's notes
    // of 2026-12-23).
    assert.equal(await row(page, 'stream.heater1_out1').count(), 0, 'Streams closed');
    assert.match(await row(page, 'flowsheet.streams').innerText(), /Streams\s+2/);
    // Whole now, it solves by itself, and its results open beside the drawing
    // and narrow it: waited for, or a click measured before lands on them.
    await until(page, 'its first solve', (x) => x.solved?.status === 'solved');
    await pane(page).waitFor();
    await clickBlock(page, 'heater1');
    assert.equal((await until(page, 'the heater chosen', (x) => !!x.selected)).selected?.id, 'unit.heater1');
    const product = page.getByRole('option', { name: 'product heater1_out1', exact: true });
    const p = await middle(page, product.locator('.hit'));
    await page.mouse.click(p.x, p.y);
    await until(page, 'the product chosen', (x) => x.selected?.id === 'stream.heater1_out1');
    await row(page, 'stream.heater1_out1').waitFor();
    const now = await page.locator('.canvas .view').boundingBox();
    assert.ok(now);
    await page.mouse.click(now.x + now.width - 12, now.y + now.height - 12);
    await until(page, 'nothing chosen', (x) => x.selected === null);
    await row(page, 'stream.heater1_out1').click();
    await page.locator('.canvas [role=option][aria-selected=true]', { hasText: 'heater1_out1' }).waitFor();
    await press(page, 'F5');
    await until(page, 'the solve', (x) => x.solved?.status === 'solved');
    // Solved, the product chosen has its results.
    assert.match((await pane(page).innerText()).replace(/\s+/g, ' '), /heater1_out1 Stream Temperature, /);
    noErrors(page);
    await page.context().close();
  });

  it('puts down any of the twenty units, each short of what it needs, and saves them so', async () => {
    // The owner's review of 2026-12-23: any type may be dropped, its form
    // opening for what it needs, no number made up for it; the file holds
    // them unfinished and only a solve is refused.
    const file = join(work, 'any.toml');
    const head =
      'format = 9\n[components]\nnames = ["methane", "ethane"]\n[model]\nequation = "PR"\n' +
      '[feed.gas]\nT = "300 K"\nP = "20 bar"\nflow = "1 mol/s"\nmole_fractions = { methane = 0.9, ethane = 0.1 }\n';
    writeFileSync(file, head);
    const page = await open(file, '');
    await press(page, 'Control+E');
    await page.locator('.canvas [role=option]').waitFor();
    const types = await palette(page)
      .locator('.item')
      .evaluateAll((l) => l.map((e) => e.getAttribute('aria-label') ?? ''));
    assert.equal(types.length, 22, 'a feed, twenty units and a controller');
    for (const type of types.filter((x) => x !== 'Feed' && x !== 'Controller')) {
      await unitOf(page, type).focus();
      await press(page, 'Enter');
      await settings(page).waitFor();
      const s = await state(page);
      const name = s.selected?.id.replace('unit.', '') ?? '';
      await form(page, name).waitFor();
      // In view, its form beside it, the first thing it needs taking the keys.
      const [b, v] = [await body(page, name).boundingBox(), await page.locator('.canvas .view').boundingBox()];
      assert.ok(b && v && b.y >= v.y && b.y + b.height <= v.y + v.height, `${name} in view`);
      assert.ok((await settings(page).getByLabel('Needed before it solves').count()) >= 2, `${name}: what it needs`);
      assert.match(await page.evaluate(() => document.activeElement?.tagName ?? ''), /^(SELECT|INPUT)$/);
      await press(page, 'Escape');
      await settings(page).waitFor({ state: 'detached' });
      await press(page, 'Escape');
      await until(page, 'nothing chosen', (x) => x.selected === null);
    }
    const t = (await state(page)).docs[0]?.text ?? '';
    assert.equal((t.match(/^\[unit\./gm) ?? []).length, 20);
    const tables = t.slice(t.indexOf('[unit.'), t.indexOf('[diagram.'));
    assert.doesNotMatch(tables, /=\s*"?[\d.-]/, 'no number of ours');
    assert.equal(await page.locator('[role=tree] .mk.error').count(), 0, 'unfinished, not wrong');
    await press(page, 'F5');
    const messages = page.locator('.results');
    await messages.getByText('Give expander1 its efficiency.').waitFor();
    assert.equal((await state(page)).solved, null);
    // Saved as they are, and open again so.
    await press(page, 'Control+S');
    // Saved, not merely changed: a save empties the file before it fills it.
    await until(page, 'the save', (x) => x.docs[0]?.text === x.docs[0]?.saved);
    assert.equal(readFileSync(file, 'utf8'), t);
    noErrors(page);
    await page.context().close();
    const again = await open(file, '', 'diagram');
    await again
      .locator('footer.status')
      .getByRole('button', { name: /things to do before it solves$/ })
      .waitFor();
    assert.equal(await again.locator('.canvas [role=option]').count(), 21);
    assert.equal(await again.locator('[role=tree] .mk.error').count(), 0);
    noErrors(again);
    await again.context().close();
  });

  it("sets a dropped unit up in its form alone, from what's left to do to a solve", async () => {
    // The owner's expander: it could not be dragged in for its efficiency.
    const file = join(work, 'expander.toml');
    copyFileSync(reference, file);
    const original = readFileSync(file, 'utf8');
    const page = await open(file, '', 'diagram');
    // Dropped on the stream to the drum by hand.
    const from = await middle(page, unitOf(page, 'Expander, turbine'));
    const [a, b] = [await middle(page, body(page, 'cooler')), await middle(page, body(page, 'drum'))];
    await page.mouse.move(from.x, from.y);
    await page.mouse.down();
    await page.mouse.move((a.x + b.x) / 2, a.y, { steps: 8 });
    await page.mouse.up();
    const own = form(page, 'expander1');
    await own.waitFor();
    let t = (await state(page)).docs[0]?.text ?? '';
    assert.match(t, /\[unit\.expander1\]\ntype = "expander"\nin = "cold"\nout = "expander1_out"\n/);
    assert.equal(await own.getByRole('combobox', { name: 'Inlet' }).inputValue(), 's:cold', 'on the stream');
    assert.equal(await own.getByLabel('Needed before it solves').count(), 2, 'its pressure and its efficiency');
    await shot(page, 'unit_form');
    // What's left to do, from Messages: a click goes to its field.
    await press(page, 'Escape');
    await page.locator('footer.status').getByRole('button', { name: '2 things to do before it solves' }).click();
    await page.locator('.results').getByText('Give expander1 its efficiency.').click();
    const efficiency = own.getByRole('textbox', { name: 'Efficiency' });
    await efficiency.waitFor();
    await page.waitForFunction(() => document.activeElement?.getAttribute('aria-label') === 'Efficiency');
    await page.keyboard.type('high');
    await press(page, 'Enter');
    // What the file can't take is said at the field, with the file as it was.
    await own.getByRole('alert').waitFor();
    t = (await state(page)).docs[0]?.text ?? '';
    assert.doesNotMatch(t.slice(t.indexOf('[unit.expander1]')), /efficiency/);
    await efficiency.fill('80%');
    await press(page, 'Enter');
    await until(page, 'the efficiency', (x) => /\nefficiency = 0\.8\n/.test(x.docs[0]?.text ?? ''));
    await own.getByRole('alert').waitFor({ state: 'detached' });
    await own.getByRole('combobox', { name: 'Given by' }).selectOption('Pressure drop');
    const drop = own.getByRole('textbox', { name: 'Pressure drop' });
    await drop.fill('5');
    await drop.press('Tab');
    await own.getByRole('combobox', { name: "Pressure drop's unit" }).selectOption('bar');
    await until(page, 'the drop', (x) => /\ndelta_P = "5 bar"\n/.test(x.docs[0]?.text ?? ''));
    // Nothing left to do: it solves by itself, and its work is shown.
    await until(page, 'the solve', (x) => x.solved?.status === 'solved');
    await pane(page).getByText('Power produced').waitFor();
    assert.equal(await own.getByLabel('Needed before it solves').count(), 0);
    // Emptied, it's to do again; undone step by step, the file is as it was.
    await efficiency.fill('');
    await press(page, 'Enter');
    await until(page, 'it emptied', (x) => !/\nefficiency = 0\.8\n/.test(x.docs[0]?.text ?? ''));
    await own.getByLabel('Needed before it solves').first().waitFor();
    for (let i = 0; i < 8 && (await text(page)) !== original; i++) {
      await page.getByRole('button', { name: 'Undo', exact: true }).click();
      await page.waitForTimeout(150);
    }
    assert.equal(await text(page), original);
    await own.waitFor({ state: 'detached' });

    // Its connections: an outlet's stream named, an inlet taken off and
    // joined again, each in the form.
    await page.locator('.canvas[aria-busy="false"]').first().waitFor();
    await clickBlock(page, 'valve');
    const valve = form(page, 'valve');
    await valve.waitFor();
    const inlet = valve.getByRole('combobox', { name: 'Inlet' });
    const was = await inlet.inputValue();
    await inlet.selectOption('');
    await until(page, 'the inlet off', (x) => /\[unit\.valve\]\ntype = "valve"\nin = ""\n/.test(x.docs[0]?.text ?? ''));
    await inlet.selectOption(was);
    await until(page, 'the inlet back', (x) =>
      new RegExp(`\\[unit\\.valve\\]\\ntype = "valve"\\nin = "${was.slice(2)}"\\n`).test(x.docs[0]?.text ?? ''),
    );
    const outlet = valve.getByRole('textbox', { name: /^Outlet to second/ });
    await outlet.fill('letdown');
    await press(page, 'Enter');
    await until(
      page,
      'the outlet named',
      (x) => /out = "letdown"/.test(x.docs[0]?.text ?? '') && /in = "letdown"/.test(x.docs[0]?.text ?? ''),
    );
    noErrors(page);
    await page.context().close();
  });

  it("sets a column's specifications in its form, and shows a reactor's reactions", async () => {
    const sheets = join(repo, 'testdata', 'flowsheets');
    const file = join(work, 'depropanizer.toml');
    copyFileSync(join(sheets, 'depropanizer.toml'), file);
    const col = await open(file, '', 'diagram');
    await clickBlock(col, 'column');
    const c = form(col, 'column');
    await c.waitFor();
    assert.equal(await c.getByRole('textbox', { name: 'Stages' }).inputValue(), '20');
    assert.match(await c.innerText(), /SPECIFICATIONS\s*2 of 2/i);
    await shot(col, 'column_form');
    // One taken out: one to give, said in the form and in Messages; another
    // kind in its place, and it solves to it.
    await c.getByRole('button', { name: 'Take this specification out' }).last().click();
    await until(col, 'it out', (x) => /specs = \["reflux_ratio = 2\.5"\]/.test(x.docs[0]?.text ?? ''));
    await c.getByText('1 of 2').waitFor();
    await col.locator('footer.status').getByRole('button', { name: '1 thing to do before it solves' }).waitFor();
    await c.getByRole('combobox', { name: 'Specification 2' }).selectOption({ label: 'Distillate flow' });
    const value = c.getByRole('textbox', { name: 'Its value' }).last();
    await value.fill('40');
    await value.press('Enter');
    await until(col, 'the other', (x) => /"distillate\.F = 40 mol\/s"/.test(x.docs[0]?.text ?? ''));
    await press(col, 'F5');
    await until(col, 'the solve', (x) => x.solved?.status === 'solved', 60_000);
    assert.match(
      (await pane(col).innerText()).replace(/\s+/g, ' '),
      /column Column Condenser heat removed .* W Reboiler heat added/,
    );
    noErrors(col);
    await col.context().close();

    // A PFR: each reaction by its equation typeset, chosen by its check box.
    const pfr = await open(join(sheets, 'reformer.toml'), '', 'diagram');
    await clickBlock(pfr, 'reformer');
    const r = form(pfr, 'reformer');
    await r.waitFor();
    assert.equal(await r.getByRole('checkbox', { checked: true }).count(), 3);
    assert.equal(await r.locator('.equation math').count(), 3);
    // What it holds is open, not folded away.
    assert.equal(await r.getByRole('button', { name: 'Catalyst', exact: true }).getAttribute('aria-expanded'), 'true');
    await shot(pfr, 'reactor_form');
    noErrors(pfr);
    await pfr.context().close();
  });

  it('a list opening under a still mouse keeps the choice the keyboard makes', async () => {
    // A browser says the pointer entered a row that opened under it. On CI
    // that came between End and Enter, and Enter ran the row under the mouse.
    const page = await open(reference, '', 'diagram');
    const still = async (keys: string, rows: ReturnType<Page['locator']>) => {
      const chosen = () => rows.evaluateAll((l) => l.findIndex((e) => e.classList.contains('at')));
      await press(page, keys);
      await rows.nth(2).waitFor();
      const b = await rows.nth(2).boundingBox();
      assert.ok(b);
      await press(page, 'Escape');
      await rows.first().waitFor({ state: 'detached' });
      await page.mouse.move(b.x + 30, b.y + b.height / 2);
      await press(page, keys);
      await rows.nth(2).waitFor();
      await page.waitForTimeout(150);
      assert.equal(await chosen(), 0, `${keys}: the first, not the one under the mouse`);
      // Moved, if only within its row, the mouse is followed.
      await page.mouse.move(b.x + 34, b.y + b.height / 2);
      for (let i = 0; i < 40 && (await chosen()) !== 2; i++) await page.waitForTimeout(25);
      assert.equal(await chosen(), 2, `${keys}: the row pointed at`);
    };
    await still('F10', page.getByRole('menu').getByRole('menuitem'));
    await press(page, 'Escape');
    await still('Control+P', page.locator('#overlay-list [role=option]'));
    // The rows change under it as a name is typed.
    await page.keyboard.type('drum');
    await page.waitForTimeout(150);
    assert.match(await page.locator('#overlay-list [role=option].at').innerText(), /^drum/);
    assert.equal(await page.locator('#overlay-list [role=option]').first().getAttribute('aria-selected'), 'true');
    await press(page, 'Escape');
    const m = await middle(page, body(page, 'cooler'));
    await page.mouse.click(m.x, m.y);
    await form(page, 'cooler').waitFor();
    await press(page, 'Escape');
    await form(page, 'cooler').waitFor({ state: 'detached' });
    await still('Shift+F10', page.getByRole('menu', { name: 'cooler' }).getByRole('menuitem'));
    noErrors(page);
    await page.context().close();
  });

  it('has a menu of its own for a unit, a stream, a feed and the drawing', async () => {
    const file = join(work, 'menus.toml');
    copyFileSync(reference, file);
    const original = readFileSync(file, 'utf8');
    const page = await open(file, '', 'diagram');
    const items = (name: string) => page.getByRole('menu', { name, exact: true }).getByRole('menuitem').allInnerTexts();
    const pick = (name: string) => page.getByRole('menuitem', { name }).click();
    const rightClick = async (l: ReturnType<Page['locator']>) => {
      const m = await middle(page, l);
      await page.mouse.click(m.x, m.y, { button: 'right' });
    };
    const said = (l: string[]) => l.map((x) => x.trim().split(/\s{2,}|\n/)[0]);
    await rightClick(body(page, 'cooler'));
    assert.deepEqual(said(await items('cooler')), [
      'Settings…',
      'Rename',
      'Flip left to right',
      'Flip top to bottom',
      'Show in the text',
      'Remove',
    ]);
    await shot(page, 'unit_menu');
    await pick('Flip left to right');
    await until(page, 'the flip', (x) => /flip = "horizontal"/.test(x.docs[0]?.text ?? ''));
    await undoAll(page, original);
    await rightClick(body(page, 'cooler'));
    await pick('Settings…');
    await form(page, 'cooler').waitFor();
    await press(page, 'Escape');
    // By keyboard: Shift+F10 beside the unit chosen, the arrows, Enter; Esc
    // puts it away with nothing done.
    await press(page, 'Shift+F10');
    const menu = page.getByRole('menu', { name: 'cooler' });
    await menu.waitFor();
    await press(page, 'Escape');
    await menu.waitFor({ state: 'detached' });
    await press(page, 'Shift+F10');
    await press(page, 'End');
    await press(page, 'Enter');
    let t = (await until(page, 'the unit removed', (x) => !/\[unit\.cooler\]/.test(x.docs[0]?.text ?? ''))).docs[0]
      ?.text;
    assert.match(t ?? '', /\[unit\.drum\]\ntype = "flash_drum"\nin = "mixed"\n/);
    await undoAll(page, original);

    // A stream: a unit inserted in it from the list, where it was clicked.
    const [a, b] = [await middle(page, body(page, 'cooler')), await middle(page, body(page, 'drum'))];
    const cold = { x: (a.x + b.x) / 2, y: a.y };
    await page.mouse.click(cold.x, cold.y, { button: 'right' });
    assert.deepEqual(said(await items('cold')), [
      'Rename',
      'Insert a unit…',
      'Plot its phase envelope',
      'Disconnect',
      'Show in the text',
    ]);
    await pick('Insert a unit…');
    await page.waitForFunction(() => document.activeElement?.getAttribute('aria-label') === 'Find a unit');
    await page.keyboard.type('throttle');
    await press(page, 'Enter');
    t = (await until(page, 'the valve', (x) => /\[unit\.valve1\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.valve1\]\ntype = "valve"\nin = "cold"/);
    await undoAll(page, original);
    await page.mouse.click(cold.x, cold.y, { button: 'right' });
    await pick('Disconnect');
    t = (
      await until(page, 'the stream let go', (x) =>
        /\[unit\.drum\]\ntype = "flash_drum"\nin = ""\n/.test(x.docs[0]?.text ?? ''),
      )
    ).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.cooler\]\ntype = "heater"\nin = "mixed"\nout = ""\n/);
    await undoAll(page, original);

    // A feed: no flip, an envelope; its form has the file's numbers.
    await rightClick(page.getByRole('option', { name: 'feed feed', exact: true }).locator('.hit'));
    assert.deepEqual(said(await items('feed')), [
      'Settings…',
      'Rename',
      'Plot its phase envelope',
      'Show in the text',
      'Remove',
    ]);
    await pick('Settings…');
    const feed = form(page, 'feed');
    await feed.waitFor();
    assert.equal(await feed.getByLabel('Temperature', { exact: true }).inputValue(), '300');
    await feed.getByLabel('Temperature', { exact: true }).fill('310');
    await feed.getByRole('button', { name: 'Apply' }).click();
    t = (await until(page, 'the feed changed', (x) => /T = "310 K"/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.equal(t, original.replace('T = "300 K"', 'T = "310 K"'), 'that alone changed');
    await undoAll(page, original);

    // The drawing: a unit added where it was clicked.
    const v = await page.locator('.canvas .view').boundingBox();
    assert.ok(v);
    const spot = { x: v.x + 30, y: v.y + v.height - 30 };
    await page.mouse.click(spot.x, spot.y, { button: 'right' });
    assert.deepEqual(said(await items('Diagram')).slice(0, 5), [
      'Add a unit…',
      'Add a feed…',
      'Select all',
      'Lay out',
      'Fit',
    ]);
    await pick('Add a unit…');
    await page.keyboard.type('pump');
    await press(page, 'Enter');
    t = (await until(page, 'the pump', (x) => /\[unit\.pump1\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.match(t ?? '', /\[unit\.pump1\]\ntype = "pump"\nin = ""\nout = ""\n/);
    await until(page, 'the pump chosen', (x) => x.selected?.id === 'unit.pump1');
    noErrors(page);
    await page.context().close();
  });

  it('finds a unit by typing, and folds the palette to its symbols, kept so', async () => {
    const page = await open(reference, '', 'diagram');
    const find = palette(page).getByRole('textbox', { name: 'Find a unit' });
    const shown = () =>
      palette(page)
        .locator('.item')
        .evaluateAll((l) => l.map((e) => e.getAttribute('aria-label')));
    assert.equal((await shown()).length, 22);
    // By what it's for, not its name alone.
    await find.fill('distill');
    assert.deepEqual(await shown(), ['Column', 'Shortcut column']);
    await find.fill('zzz');
    await palette(page)
      .getByText(/^No unit is called that/)
      .waitFor();
    await press(page, 'Escape');
    assert.equal((await shown()).length, 22, 'Esc clears it');
    const wide = (await palette(page).boundingBox())?.width ?? 0;
    await palette(page).getByRole('button', { name: 'Symbols alone' }).click();
    await until(page, 'the symbols alone', (x) => x.settings.panes.paletteNames === false);
    assert.equal(await find.count(), 0);
    assert.ok(((await palette(page).boundingBox())?.width ?? 999) < wide / 2, 'narrow');
    assert.equal((await shown()).length, 22, 'each still named to a screen reader');
    await page.reload();
    await until(page, 'the service', (x) => x.serviceState === 'ready');
    assert.equal((await state(page)).settings.panes.paletteNames, false);
    noErrors(page);
    await page.context().close();
  });

  it('shows every unit symbol on one sheet (criterion 6)', async () => {
    const page = await open(undefined, '');
    await page.getByRole('button', { name: 'Help' }).click();
    await page.getByRole('menuitem', { name: /^Unit symbols/ }).click();
    await page
      .getByRole('heading', { name: /symbols/i })
      .first()
      .waitFor();
    assert.equal((await page.locator('svg.pfd').count()) >= 20, true, 'the 20 types');
    // The sheet the height of the window: no flowsheet, so no results to show.
    await press(page, 'Control+J');
    await until(page, 'the bottom pane hidden', (x) => x.settings.panes.resultsVisible === false);
    await shot(page, 'symbols');
    noErrors(page);
    await page.context().close();
  });
});

describe('what writing the worked examples found (2026-12-24 and 25)', () => {
  const block = (page: Page, name: string) => page.getByRole('option', { name: `unit ${name}`, exact: true });
  const form = (page: Page, name: string) => page.getByRole('dialog', { name: `${name}'s settings`, exact: true });
  const middle = async (l: ReturnType<Page['locator']>) => {
    const b = await l.boundingBox();
    assert.ok(b);
    return { x: b.x + b.width / 2, y: b.y + b.height / 2 };
  };
  const click = async (page: Page, l: ReturnType<Page['locator']>) => {
    const m = await middle(l);
    await page.mouse.click(m.x, m.y);
  };
  const drawn = (page: Page) => page.locator('.canvas[aria-busy="false"]').first().waitFor();
  const textOf = async (page: Page) => (await state(page)).docs[0]?.text ?? '';
  /** The last solve, and the text's version it was of beside the text's own. */
  const solveOf = (page: Page) =>
    page.evaluate(() => {
      const a = (
        window as unknown as {
          __reflux: { solved: { status: string; version: number } | null; docs: { version: number }[] };
        }
      ).__reflux;
      return { status: a.solved?.status ?? '', of: a.solved?.version ?? -1, version: a.docs[0]?.version ?? 0 };
    });

  const head = `format = 9

[components]
names = ["methane", "ethane"]

[model]
equation = "PR"

[feed.feed1]
T = "300 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { methane = 0.5, ethane = 0.5 }
`;
  const heater = (name: string, inn: string, to: string, more = 'outlet_T = "310 K"') =>
    `\n[unit.${name}]\ntype = "heater"\nin = "${inn}"\nout = "${to}"\n${more}\n`;
  const places = '\n[diagram.unit.heater1]\nat = [12, 8]\n\n[diagram.unit.heater2]\nat = [34, 8]\n';
  const fileOf = (name: string, text: string) => {
    const file = join(work, name);
    writeFileSync(file, text);
    return file;
  };

  it('joins two units by a named outlet, and by a line from ring to ring', async () => {
    const named = fileOf(
      'named.toml',
      head +
        heater('heater1', 'feed1', 'mid') +
        heater('heater2', '', '') +
        places +
        '\n[diagram.stream.mid]\nat = [28, 10]\n\n[diagram.stream.feed1]\nat = [4, 10]\n',
    );
    const page = await open(named, '', 'diagram');
    await click(page, block(page, 'heater2').locator('.hit'));
    const f = form(page, 'heater2');
    const inlet = f.getByRole('combobox', { name: 'Inlet' });
    // A choice refused goes back to what the file has, and says why.
    await page.evaluate(() => {
      const a = (window as unknown as { __reflux: Record<string, unknown> }).__reflux;
      a.editText = () => Promise.resolve({ ok: false, why: 'not today' });
    });
    await inlet.selectOption('s:mid');
    await f.getByRole('alert').getByText('Not today').waitFor();
    assert.equal(await inlet.inputValue(), '', 'not left showing what the file has not');
    await page.evaluate(() => delete (window as unknown as { __reflux: Record<string, unknown> }).__reflux.editText);
    await inlet.selectOption('s:mid');
    let t = (
      await until(page, 'the join', (x) => /\[unit\.heater2\]\ntype = "heater"\nin = "mid"/.test(x.docs[0]?.text ?? ''))
    ).docs[0]?.text;
    assert.doesNotMatch(t ?? '', /diagram\.stream\.mid/, 'it ends at a unit now, not at a place of its own');
    assert.match(t ?? '', /\[diagram\.stream\.feed1\]\nat = \[4, 10\]/);
    noErrors(page);
    await page.context().close();

    const rings = await open(
      fileOf('rings.toml', head + heater('heater1', 'feed1', '') + heater('heater2', '', '') + places),
      '',
      'diagram',
    );
    await drawn(rings);
    const a = await middle(rings.getByRole('button', { name: "heater1's out, open", exact: true }));
    const b = await middle(rings.getByRole('button', { name: "heater2's in, open", exact: true }));
    await rings.mouse.move(a.x, a.y);
    await rings.mouse.down();
    await rings.mouse.move(b.x, b.y, { steps: 12 });
    await rings.mouse.up();
    t = (await until(rings, 'the line', (x) => /out = "heater1_out/.test(x.docs[0]?.text ?? ''))).docs[0]?.text ?? '';
    const s = /\[unit\.heater1\][^[]*out = "([^"]+)"/.exec(t)?.[1] ?? '';
    assert.match(t, new RegExp(`\\[unit\\.heater2\\]\\ntype = "heater"\\nin = "${s}"`), 'a join, not a product');
    noErrors(rings);
    await rings.context().close();
  });

  it('keeps every change typed in a form closed at once, however fast', async () => {
    const page = await open(
      fileOf('quick.toml', head + heater('heater1', 'feed1', '') + heater('heater2', '', '') + places),
      '',
      'diagram',
    );
    await click(page, block(page, 'heater1').locator('.hit'));
    const f = form(page, 'heater1');
    await f.waitFor();
    // In one go, faster than a hand: the outlet named, its temperature and
    // its pressure drop typed, and the form closed by its ×.
    const type = (label: string, value: string) =>
      page.evaluate(
        ([l, v]) => {
          const box = [...document.querySelectorAll<HTMLElement>('[role=dialog] .row')]
            .find((r) => r.textContent?.includes(l ?? ''))
            ?.querySelector<HTMLInputElement>('.control input');
          if (!box) throw new Error(`no field ${l}`);
          box.value = v ?? '';
          box.dispatchEvent(new Event('change', { bubbles: true }));
        },
        [label, value],
      );
    await type('Outlet', 'warm');
    await type('Outlet temperature', '333');
    await type('Pressure drop', '2');
    await f.getByRole('button', { name: 'Close', exact: true }).click();
    await f.waitFor({ state: 'detached' });
    const t = await until(page, 'all three', (x) => {
      const u = /\[unit\.heater1\][^[]*/.exec(x.docs[0]?.text ?? '')?.[0] ?? '';
      return /out = "warm"/.test(u) && /outlet_T = "333 K"/.test(u) && /pressure_drop = "2 Pa"/.test(u);
    });
    assert.deepEqual(t.notes, []);
    // One refused once its form has gone is said, not dropped.
    await click(page, block(page, 'heater1').locator('.hit'));
    await f.waitFor();
    await f.evaluate((form: HTMLElement) => {
      const box = [...form.querySelectorAll<HTMLElement>('.row')]
        .find((r) => r.textContent?.includes('Outlet temperature'))
        ?.querySelector<HTMLInputElement>('.control input');
      if (!box) throw new Error('no field');
      box.value = 'hot';
      box.dispatchEvent(new Event('change', { bubbles: true }));
      form.querySelector<HTMLElement>('[title="Close"], button:has([aria-label="Close"])')?.click();
    });
    await f.waitFor({ state: 'detached' });
    await until(page, 'the note', (x) => x.notes.some((n) => n.message.startsWith("heater1 wasn't changed: ")));
    // The text shown instead takes the diagram away too, whose drawing a
    // change waits on: two on their way and the one still being typed.
    await click(page, block(page, 'heater1').locator('.hit'));
    await f.waitFor();
    const T = f.getByRole('textbox', { name: 'Outlet temperature' });
    await T.fill('341');
    await type('Outlet', 'hotter');
    await type('Pressure drop', '3');
    await press(page, 'Control+E');
    await f.waitFor({ state: 'detached' });
    await until(page, 'all three again', (x) => {
      const u = /\[unit\.heater1\][^[]*/.exec(x.docs[0]?.text ?? '')?.[0] ?? '';
      return /out = "hotter"/.test(u) && /outlet_T = "341 K"/.test(u) && /pressure_drop = "3 Pa"/.test(u);
    });
    noErrors(page);
    await page.context().close();

    // Two steps of a reactor changed at once and the form closed: the second
    // had written the first back as it was.
    const steps = await open(
      fileOf(
        'steps.toml',
        `format = 9

[components]
names = ["methane", "ethane", "oxygen", "carbon dioxide", "water"]

[model]
equation = "PR"

[feed.feed1]
T = "500 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { methane = 0.1, ethane = 0.1, oxygen = 0.8 }

[unit.burner]
type = "conversion_reactor"
in = "feed1"
out = "gas"
conversions = [{ reaction = "r1", key = "methane", conversion = 0.1 }, { reaction = "r2", key = "ethane", conversion = 0.2 }]
T = "500 K"

[reaction.r1]
equation = "CH4 + 2 O2 = CO2 + 2 H2O"

[reaction.r2]
equation = "2 C2H6 + 7 O2 = 4 CO2 + 6 H2O"
`,
      ),
      '',
      'diagram',
    );
    await click(steps, block(steps, 'burner').locator('.hit'));
    await form(steps, 'burner').waitFor();
    await steps.evaluate(() => {
      const boxes = [...document.querySelectorAll<HTMLInputElement>('[role=dialog] .step input')];
      boxes.forEach((b, i) => {
        b.value = ['0.6', '0.7'][i] ?? '';
        b.dispatchEvent(new Event('change', { bubbles: true }));
      });
      document.querySelector<HTMLElement>('[role=dialog] button:has([aria-label="Close"])')?.click();
    });
    await until(steps, 'both steps', (x) =>
      /conversion = 0\.6 \}, \{ reaction = "r2", key = "ethane", conversion = 0\.7 \}/.test(x.docs[0]?.text ?? ''),
    );
    noErrors(steps);
    await steps.context().close();
  });

  it("says what Esc drops, and keeps what's typed in a feed's form closed by its cross", async () => {
    // The owner's answers of 2026-12-25. The fractions as percentages, which
    // the form would write as numbers: no change for all that.
    const file = fileOf(
      'esc.toml',
      head.replace('methane = 0.5, ethane = 0.5', 'methane = "50 %", ethane = "50 %"') +
        heater('heater1', 'feed1', 'mid') +
        places.slice(0, places.indexOf('[diagram.unit.heater2]')),
    );
    const page = await open(file, '', 'diagram');
    const original = await textOf(page);
    await click(page, block(page, 'heater1').locator('.hit'));
    const f = form(page, 'heater1');
    const T = f.getByRole('textbox', { name: 'Outlet temperature' });
    const said = f.getByRole('status');
    const over = async (box: ReturnType<Page['locator']>, text: string) => {
      await box.focus();
      await press(box.page(), 'Control+A');
      await box.page().keyboard.type(text);
    };
    // A number: put back, said, and the form still there for the next try.
    await over(T, '400');
    await press(page, 'Escape');
    await said.getByText("“400” wasn't kept: Esc puts back what was there.").waitFor();
    assert.equal(await T.inputValue(), '310');
    // Said until something else is typed; a field emptied has no text to name.
    await over(T, '3');
    await said.waitFor({ state: 'detached' });
    await press(page, 'Backspace');
    await press(page, 'Escape');
    await said.getByText("The change wasn't kept").waitFor();
    assert.equal(await T.inputValue(), '310');
    // Typed in one field and left as it was, then in the next: that one's own.
    await over(T, '310');
    const drop = f.getByRole('textbox', { name: 'Pressure drop' });
    await over(drop, '2');
    await press(page, 'Escape');
    await said.getByText('“2”').waitFor();
    assert.equal(await drop.inputValue(), '');
    // A name, whose form Esc used to close with not a word.
    const outlet = f.getByRole('textbox', { name: /^Outlet a product/ });
    await over(outlet, 'warm');
    await press(page, 'Escape');
    await said.getByText('“warm”').waitFor();
    assert.equal(await outlet.inputValue(), 'mid');
    await press(page, 'Escape');
    await f.waitFor({ state: 'detached' });
    assert.equal(await textOf(page), original, 'nothing of it written');
    // One entered is the file's: Esc then has nothing to put back.
    await click(page, block(page, 'heater1').locator('.hit'));
    await over(T, '333');
    await press(page, 'Enter');
    await until(page, 'the number', (x) => /outlet_T = "333 K"/.test(x.docs[0]?.text ?? ''));
    assert.equal(await said.count(), 0);
    await over(T, '334');
    await press(page, 'Escape');
    assert.equal(await T.inputValue(), '333', 'what it held when it was typed in, not when the form opened');
    await press(page, 'Escape');
    await f.waitFor({ state: 'detached' });
    assert.match(await textOf(page), /outlet_T = "333 K"/);
    // A feed's form, with nothing typed in it: closed, nothing written, by
    // its cross or by Esc, and a solve goes on.
    const feed = page.getByRole('option', { name: /^feed feed1/ });
    const g = form(page, 'feed1');
    const cross = g.getByRole('button', { name: 'Close', exact: true });
    const P = g.getByRole('textbox', { name: 'Pressure' });
    const before = await textOf(page);
    for (const shut of [() => cross.click(), () => press(page, 'Escape')]) {
      await click(page, feed.locator('.hit'));
      await P.focus();
      await shut();
      await g.waitFor({ state: 'detached' });
    }
    assert.equal(await textOf(page), before);
    await click(page, feed.locator('.hit'));
    await P.focus();
    await press(page, 'F5');
    await page.waitForFunction(() => {
      const a = (window as unknown as { __reflux: { run: unknown; lastSolve: Record<string, unknown> } }).__reflux;
      return !a.run && Object.keys(a.lastSolve).length > 0;
    });
    assert.equal(await g.locator('.problem').count(), 0, 'nothing wrong with it');
    // Esc puts back what's typed, says so, and closes it the next time,
    // though the field the keys were in has gone.
    await over(P, '12');
    await g.getByRole('combobox', { name: 'Given by' }).selectOption('PH');
    await over(g.getByRole('textbox', { name: 'Enthalpy' }), '7');
    await press(page, 'Escape');
    await g.getByRole('status').getByText("What you typed wasn't kept").waitFor();
    assert.equal(await P.inputValue(), '10');
    assert.equal(await g.getByRole('textbox', { name: 'Temperature' }).inputValue(), '300');
    await press(page, 'Escape');
    await g.waitFor({ state: 'detached' });
    assert.equal(await textOf(page), before);
    // Its cross keeps what's typed; what can't be kept is said, and stays.
    await click(page, feed.locator('.hit'));
    const [x1, x2] = [
      g.getByRole('textbox', { name: 'methane' }),
      g.getByRole('textbox', { name: 'ethane', exact: true }),
    ];
    await over(P, '12');
    await over(x1, '0.4');
    await over(x2, '0.5');
    await cross.click();
    await g.getByText('They sum to 0.9, not 1.').waitFor();
    await g.getByRole('status').getByText('Put this right to keep it, or press Cancel').waitFor();
    assert.equal(await textOf(page), before);
    await over(x2, '0.6');
    assert.equal(await g.getByRole('status').count(), 0);
    await cross.click();
    await g.waitFor({ state: 'detached' });
    await until(
      page,
      'the feed',
      (x) => /P = "12 bar"/.test(x.docs[0]?.text ?? '') && /methane = 0\.4, ethane = 0\.6/.test(x.docs[0]?.text ?? ''),
    );
    // Cancel drops it.
    const kept = await textOf(page);
    await click(page, feed.locator('.hit'));
    await over(P, '13');
    await g.getByRole('button', { name: 'Cancel' }).click();
    await g.waitFor({ state: 'detached' });
    assert.equal(await textOf(page), kept);

    // A new feed: nothing typed, nothing to say; typed and right, it's added.
    await drawn(page);
    const fresh = page.getByRole('dialog', { name: 'New feed' });
    const put = async () => {
      await page.getByRole('toolbar', { name: 'Units' }).getByRole('button', { name: 'Feed', exact: true }).focus();
      await press(page, 'Enter');
      await fresh.waitFor();
    };
    await put();
    await fresh.getByRole('button', { name: 'Close', exact: true }).click();
    await fresh.waitFor({ state: 'detached' });
    assert.equal(await textOf(page), kept);
    await put();
    await over(fresh.getByRole('textbox', { name: 'Temperature' }), '320');
    await fresh.getByRole('button', { name: 'Close', exact: true }).click();
    await fresh.getByRole('status').getByText('press Cancel to leave the feed out').waitFor();
    assert.notEqual(await fresh.locator('.problem').count(), 0);
    // Put back, it's as new: nothing it needs is said before it's asked for.
    await press(page, 'Escape');
    await fresh.getByRole('status').getByText("What you typed wasn't kept").waitFor();
    assert.equal(await fresh.locator('.problem').count(), 0);
    await over(fresh.getByRole('textbox', { name: 'Temperature' }), '320');
    await over(fresh.getByRole('textbox', { name: 'Pressure' }), '2');
    await over(fresh.getByRole('textbox', { name: 'Flow' }), '1');
    await over(fresh.getByRole('textbox', { name: 'methane' }), '1');
    await fresh.getByRole('button', { name: 'Close', exact: true }).click();
    await fresh.waitFor({ state: 'detached' });
    await until(page, 'the new feed', (x) => /\[feed\.feed2\]/.test(x.docs[0]?.text ?? ''));
    noErrors(page);
    await page.context().close();

    // A row not written yet: what's put back is what's added.
    const python = await open(
      fileOf('own.toml', head + '\n[unit.own]\ntype = "python"\nclass = "own:Unit"\nin = "feed1"\nout = "out"\n'),
      '',
      'diagram',
    );
    await click(python, block(python, 'own').locator('.hit'));
    const own = form(python, 'own');
    await own.getByRole('button', { name: 'Add a parameter' }).click();
    await over(own.getByRole('textbox', { name: "New parameter's name" }), 'k');
    await press(python, 'Escape');
    await over(own.getByRole('textbox', { name: "New parameter's value" }), '3');
    await press(python, 'Enter');
    await own.getByRole('button', { name: 'Close', exact: true }).click();
    await own.waitFor({ state: 'detached' });
    // A save waits for every change on its way, so one wrongly made is in it.
    await python.evaluate(() => {
      const a = (window as unknown as { __reflux: { docs: { saved: string }[] } }).__reflux;
      if (a.docs[0]) a.docs[0].saved = '';
    });
    await press(python, 'Control+S');
    await until(python, 'the save', (x) => !!x.docs[0]?.saved);
    assert.doesNotMatch(await textOf(python), /parameters/);
    noErrors(python);
    await python.context().close();
  });

  it('solves and saves with what is typed in the field the keys are in', async () => {
    const file = fileOf(
      'typed.toml',
      head + heater('heater1', 'feed1', 'mid') + heater('heater2', 'mid', 'out', 'outlet_T = "320 K"') + places,
    );
    const page = await open(file, '', 'diagram');
    await page.evaluate(() => ((window as unknown as { __here: boolean }).__here = true));
    await click(page, block(page, 'heater1').locator('.hit'));
    const T = form(page, 'heater1').getByRole('textbox', { name: 'Outlet temperature' });
    await T.fill('');
    await T.pressSequentially('345');
    await press(page, 'F5');
    await until(page, 'the solve', (x) => x.solved?.status === 'solved' && !x.run);
    assert.match(await textOf(page), /outlet_T = "345 K"/);
    let s = await solveOf(page);
    assert.equal(s.of, s.version, 'the answer is of the number on the screen');
    assert.equal(await T.evaluate((e) => e === document.activeElement), true, 'the keys stay in the field');
    await T.pressSequentially('.5');
    await press(page, 'Control+S');
    await until(page, 'the save', (x) => /345\.5 K/.test(x.docs[0]?.saved ?? ''));
    assert.match(readFileSync(file, 'utf8'), /outlet_T = "345\.5 K"/);
    await form(page, 'heater1').getByRole('button', { name: 'Close', exact: true }).click();

    // Auto-solve's solve isn't asked for: what's being typed is left alone.
    // It solves after an edit where the last solve was quick, as this one is
    // taken to have been, however busy the machine.
    await page.evaluate(() => {
      const a = (window as unknown as { __reflux: { lastSolve: Record<string, { ms: number }> } }).__reflux;
      for (const x of Object.values(a.lastSolve)) x.ms = 1;
    });
    await click(page, block(page, 'heater1').locator('.hit'));
    await T.fill('350');
    await T.press('Tab');
    const next = page.locator('[role=dialog] input[aria-label="Heat added"], [role=dialog] .row input').last();
    await next.focus();
    await page.keyboard.type('1');
    await until(
      page,
      'the automatic solve',
      (x) => /350 K/.test(x.docs[0]?.text ?? '') && x.solved?.status === 'solved',
    );
    await page.waitForFunction(() => {
      const a = (
        window as unknown as { __reflux: { run: unknown; solved: { version: number }; docs: { version: number }[] } }
      ).__reflux;
      return !a.run && a.solved.version === a.docs[0]?.version;
    });
    assert.equal(await next.evaluate((e: HTMLInputElement) => (e === document.activeElement ? e.value : 'left')), '1');
    assert.doesNotMatch(await textOf(page), /pressure_drop/, 'not written while it is typed');
    await next.fill('');
    await form(page, 'heater1').getByRole('button', { name: 'Close', exact: true }).click();

    // A feed's form writes on Apply: a solve applies it. Its keys reach the
    // application, where F5 was the web view's reload.
    const feed = page.getByRole('option', { name: /^feed feed1/ });
    await click(page, feed.locator('.hit'));
    const f = form(page, 'feed1');
    const P = f.getByRole('textbox', { name: 'Pressure' });
    await P.fill('12');
    await press(page, 'F5');
    await until(page, 'the feed applied', (x) => /P = "12 bar"/.test(x.docs[0]?.text ?? ''));
    await page.waitForFunction(() => {
      const a = (
        window as unknown as { __reflux: { run: unknown; solved: { version: number }; docs: { version: number }[] } }
      ).__reflux;
      return !a.run && a.solved.version === a.docs[0]?.version;
    });
    s = await solveOf(page);
    assert.equal(s.status, 'solved');
    // One that can't be applied is said there, and nothing older is solved.
    await click(page, feed.locator('.hit'));
    await P.fill('much');
    await page.evaluate(() => {
      const w = window as unknown as { __reflux: { solved: unknown }; __last: unknown };
      w.__last = w.__reflux.solved;
    });
    await press(page, 'F5');
    await f.locator('.problem').first().waitFor();
    await page.waitForTimeout(1500);
    assert.ok(
      await page.evaluate(() => {
        const w = window as unknown as { __reflux: { solved: unknown }; __last: unknown };
        return w.__last === w.__reflux.solved;
      }),
      'nothing solved',
    );
    assert.match(await textOf(page), /P = "12 bar"/);
    assert.equal((await state(page)).run, null);
    assert.equal(await page.evaluate(() => (window as unknown as { __here?: boolean }).__here), true, 'never reloaded');
    await P.fill('12');
    await f.getByRole('button', { name: 'Cancel' }).click();

    // Closing a saved file asks about what's typed too, and Save saves it.
    await press(page, 'Control+S');
    await until(page, 'nothing unsaved', (x) => x.docs[0]?.saved === x.docs[0]?.text);
    await click(page, block(page, 'heater1').locator('.hit'));
    await T.fill('355');
    await page.evaluate(() => ((window as unknown as { __refluxAnswers: string[] }).__refluxAnswers = ['yes']));
    await press(page, 'Control+W');
    await until(page, 'the close', (x) => x.docs.length === 0);
    assert.match(readFileSync(file, 'utf8'), /outlet_T = "355 K"/);
    noErrors(page);
    await page.context().close();
  });

  it('keeps what is typed while the change before it is still being read back', async () => {
    const file = fileOf(
      'back.toml',
      head + heater('heater1', 'feed1', 'warm') + places.split('\n[diagram.unit.heater2]')[0],
    );
    const page = await open(file, '', 'diagram', slow('reflux/values', 700));
    await click(page, block(page, 'heater1').locator('.hit'));
    const T = form(page, 'heater1').getByRole('textbox', { name: 'Outlet temperature' });
    await T.fill('345');
    await press(page, 'F5');
    await until(page, 'the solve', (x) => x.solved?.status === 'solved' && !x.run);
    // The form reads the 345 back some 760 ms after it was written: after this is typed.
    await press(page, 'End');
    await T.pressSequentially('.5');
    await page.waitForTimeout(1500);
    assert.equal(await T.inputValue(), '345.5', "what's typed is still there");
    await press(page, 'Control+S');
    await until(page, 'the save', (x) => /345\.5 K/.test(x.docs[0]?.saved ?? ''));
    // Not being typed in, it shows what the file has: an undo's.
    await page.getByRole('button', { name: 'Undo', exact: true }).click();
    const shown = (v: string) =>
      T.evaluate(async (e, was) => {
        const end = performance.now() + 10_000;
        while ((e as HTMLInputElement).value !== was && performance.now() < end)
          await new Promise((r) => setTimeout(r, 20));
        return (e as HTMLInputElement).value;
      }, v).then((now) => assert.equal(now, v, "it shows the file's"));
    await shown('345');
    // One undone as soon as it's in the file, before the form would have asked for it.
    await T.fill('350');
    await page.evaluate(async () => {
      type A = { docs: { text: string }[]; undo(redo: boolean): void };
      const app = (window as unknown as { __reflux: A }).__reflux;
      (document.activeElement as HTMLElement).blur();
      while (!app.docs[0]?.text.includes('350 K')) await new Promise((r) => setTimeout(r, 1));
      app.undo(false);
    });
    await shown('345');
  });
  it('loses no key pressed while Auto-solve is solving, and solves no text twice', async () => {
    const page = await open(
      fileOf(
        'meanwhile.toml',
        head +
          heater('heater1', 'feed1', 'warm') +
          `\n[study.pressures]\nvary = [{ key = "feed.feed1.P", values = ["10 bar", "12 bar"] }]\nreport = { T = "warm.T" }\n` +
          places.split('\n[diagram.unit.heater2]')[0],
      ),
      '',
      'diagram',
    );
    interface Held {
      __reflux: {
        docs: { version: number; text: string }[];
        run: { auto: boolean; kind: string } | null;
        busy: boolean;
        results: string;
        solved: { version: number; status: string } | null;
        lastSolve: Record<string, { ms: number }>;
        outcomes: Record<string, { version: number; status: string; message: string }>;
        service: { request: (m: string, ...rest: unknown[]) => { result: Promise<unknown>; cancel(): void } };
      };
      /** A solve's answers wait while it's true. */
      __held: boolean;
      /** The answers to come are failures. */
      __bad: boolean;
      /** How many solves the service was asked for. */
      __solves: number;
    }
    // A solve's answer waits for the test, so Auto-solve's is under way for
    // as long as it takes to press the keys.
    await page.evaluate(() => {
      const w = window as unknown as Held;
      w.__held = w.__bad = false;
      w.__solves = 0;
      const { service } = w.__reflux;
      const ask = service.request.bind(service);
      service.request = (m, ...rest) => {
        const r = ask(m, ...rest);
        if (m !== 'reflux/solve') return r;
        w.__solves++;
        let stopped = false;
        const result = r.result.then(async (x) => {
          while (w.__held && !stopped) await new Promise((go) => setTimeout(go, 10));
          if (w.__bad) throw new Error('not today');
          return x;
        });
        const cancel = () => {
          stopped = true;
          r.cancel();
        };
        return { result, cancel };
      };
    });
    const hold = (held: boolean, bad = false) =>
      page.evaluate(
        ([h, b]) => {
          const w = window as unknown as Held;
          // Auto-solve solves after an edit where the last solve was quick,
          // as this one's taken to have been.
          for (const x of Object.values(w.__reflux.lastSolve)) x.ms = 1;
          w.__held = h;
          w.__bad = b;
        },
        [held, bad] as const,
      );
    const now = () =>
      page.evaluate(() => {
        const w = window as unknown as Held;
        const a = w.__reflux;
        const d = a.docs[0];
        return {
          auto: a.run?.auto ?? null,
          busy: a.busy,
          solves: w.__solves,
          text: d?.text ?? '',
          results: a.results,
          status: a.solved?.status ?? '',
          current: a.solved?.version === d?.version,
          study: Object.values(a.outcomes).map((o) => ({ ...o, current: o.version === d?.version })),
        };
      });
    const when = async (what: string, ok: (s: Awaited<ReturnType<typeof now>>) => boolean) => {
      const end = Date.now() + 20_000;
      for (;;) {
        const s = await now();
        if (ok(s)) return s;
        if (Date.now() > end) assert.fail(`timed out waiting for ${what}: ${JSON.stringify(s)}`);
        await page.waitForTimeout(20);
      }
    };
    await click(page, block(page, 'heater1').locator('.hit'));
    const T = form(page, 'heater1').getByRole('textbox', { name: 'Outlet temperature' });
    const dP = form(page, 'heater1').getByRole('textbox', { name: 'Pressure drop' });

    // F5 with a number typed is one solve, not another of Auto-solve's after it.
    await T.fill('345');
    await press(page, 'F5');
    await when('the solve', (x) => /345 K/.test(x.text) && x.status === 'solved' && !x.busy);
    await page.waitForTimeout(400);
    let s = await now();
    assert.deepEqual([s.solves, s.current, s.busy], [1, true, false], 'the text solved once');

    // Pressed with another number typed while the last one's being solved.
    await hold(true);
    await T.fill('350');
    await T.press('Tab');
    await when("Auto-solve's solve", (x) => x.auto === true && /350 K/.test(x.text));
    const solve = page.getByRole('button', { name: 'Solve', exact: true });
    assert.equal(await solve.isEnabled(), true, 'Solve can be pressed');
    await dP.fill('0.5');
    await press(page, 'F5');
    s = await when('the solve asked for', (x) => x.auto === false);
    assert.match(s.text, /pressure_drop = "0\.5 /, 'what was typed is written');
    // Past Auto-solve's 120 ms for what was just written: it's still the one asked for.
    await page.waitForTimeout(400);
    assert.equal((await now()).auto, false);
    assert.equal(await solve.isEnabled(), false, 'asked for, and under way');
    await hold(false);
    s = await when('its answer', (x) => !x.busy);
    assert.deepEqual([s.status, s.current, s.solves], ['solved', true, 3]);

    // With nothing else typed, the one under way is the one asked for: it
    // isn't begun again, and its failure is shown.
    await hold(true);
    await T.fill('351');
    await T.press('Tab');
    await when("Auto-solve's solve", (x) => x.auto === true && /351 K/.test(x.text));
    await press(page, 'F5');
    await when('it asked for', (x) => x.auto === false);
    await hold(false, true);
    s = await when('its failure', (x) => !x.busy);
    assert.deepEqual([s.status, s.current, s.solves, s.results], ['failed', true, 4, 'messages']);

    // Nobody asked for this one: its failure turns no page.
    await page.evaluate(() => ((window as unknown as Held).__reflux.results = 'streams'));
    await T.fill('352');
    await T.press('Tab');
    s = await when('its failure', (x) => /352 K/.test(x.text) && x.current && !x.busy);
    assert.deepEqual([s.status, s.solves, s.results], ['failed', 5, 'streams']);

    // A study asked for meanwhile runs once Auto-solve's solve is over.
    await hold(true);
    await T.fill('353');
    await T.press('Tab');
    await when("Auto-solve's solve", (x) => x.auto === true && /353 K/.test(x.text));
    const group = page.locator('[role=treeitem][data-id="analysis.studies"][aria-expanded]');
    if ((await group.getAttribute('aria-expanded')) === 'false') await group.locator('.chev').click();
    await page.evaluate(() => {
      const a = (window as unknown as { __reflux: { docs: { uri: string }[]; showPlot(uri: string, r: object): void } })
        .__reflux;
      a.showPlot(a.docs[0]?.uri ?? '', { kind: 'study', name: 'pressures' });
    });
    const plotted = page.locator('.plotdoc button.default');
    await plotted.waitFor();
    assert.equal(await plotted.isEnabled(), true, 'and on its plot');
    await row(page, 'study.pressures').click();
    const run = page.getByTitle('Run (Ctrl+F5)', { exact: true });
    await run.waitFor();
    assert.equal(await run.isEnabled(), true, 'Run can be pressed');
    await press(page, 'Control+F5');
    await page.waitForTimeout(200);
    assert.deepEqual((await now()).study, [], 'one run at a time');
    await hold(false);
    s = await when('the study', (x) => x.study.length === 1 && !x.busy);
    assert.deepEqual([s.study[0]?.status, s.study[0]?.current], ['done', true], s.study[0]?.message);
    assert.deepEqual([s.status, s.current, s.solves], ['solved', true, 6]);
    noErrors(page);
    await page.context().close();
  });

  it('runs a study with a change still on its way, and puts a refused choice back in every form', async () => {
    const study = await open(
      fileOf(
        'study.toml',
        head +
          heater('heater1', 'feed1', 'warm') +
          `\n[study.pressures]\nvary = [{ key = "feed.feed1.P", values = ["10 bar", "12 bar"] }]\nreport = { T = "warm.T" }\n` +
          places.split('\n[diagram.unit.heater2]')[0],
      ),
      '',
      'diagram',
    );
    await click(study, block(study, 'heater1').locator('.hit'));
    await form(study, 'heater1').getByRole('textbox', { name: 'Outlet temperature' }).waitFor();
    const ran = await study.evaluate(async () => {
      interface Reflux {
        docs: { uri: string; version: number; text: string }[];
        run: unknown;
        outcomes: Record<string, { version: number; status: string; message: string; csv: string | null }>;
        runNamed(kind: string, uri: string, name: string): Promise<void>;
      }
      const a = (window as unknown as { __reflux: Reflux }).__reflux;
      while (a.run) await new Promise((r) => setTimeout(r, 20));
      const box = document.querySelector<HTMLInputElement>('[role=dialog] input[aria-label="Outlet temperature"]');
      if (!box) throw new Error('no field');
      box.value = '366';
      box.dispatchEvent(new Event('change', { bubbles: true }));
      await a.runNamed('study', a.docs[0]?.uri ?? '', 'pressures');
      const o = Object.values(a.outcomes)[0];
      return { ...o, now: a.docs[0]?.version };
    });
    assert.equal(ran.status, 'done', ran.message);
    assert.equal(ran.version, ran.now);
    assert.match(ran.csv ?? '', /366/);
    noErrors(study);
    await study.context().close();

    // Every list and tick in every unit's form, each choice refused.
    const page = await open(join(repo, 'testdata', 'flowsheets', 'every_unit.toml'), '', 'diagram');
    const files = [
      { page, units: ['join', 'warm', 'part', 'share', 'settle'] },
      {
        page: await open(join(repo, 'testdata', 'flowsheets', 'depropanizer.toml'), '', 'diagram'),
        units: ['column', 'shortcut'],
      },
      { page: await open(join(repo, 'testdata', 'flowsheets', 'reformer.toml'), '', 'diagram'), units: ['reformer'] },
    ];
    let tried = 0;
    for (const f of files) {
      await f.page.evaluate(() => {
        const a = (window as unknown as { __reflux: Record<string, unknown> }).__reflux;
        a.editText = () => Promise.resolve({ ok: false, why: 'not today' });
      });
      for (const u of f.units) {
        await click(f.page, block(f.page, u).locator('.hit'));
        const dialog = form(f.page, u);
        await dialog.waitFor();
        await dialog.locator('.row select, .row input').first().waitFor();
        const stuck = await dialog.evaluate(async (d) => {
          const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
          const out: string[] = [];
          let n = 0;
          // Not a specification's kind, which waits here for its number, nor
          // a unit of measure, part of the number typed.
          const own = () =>
            [...d.querySelectorAll<HTMLSelectElement | HTMLInputElement>('select, input[type=checkbox]')].filter(
              (e) => !e.disabled && !/^Specification|'s unit$|^Of which/.test(e.getAttribute('aria-label') ?? ''),
            );
          for (let i = 0; i < own().length; i++) {
            const e = own()[i];
            if (!e) break;
            const name = e.getAttribute('aria-label') ?? e.closest('.row')?.textContent?.trim().slice(0, 40) ?? '';
            const value = () => (e instanceof HTMLSelectElement ? e.value : String(e.checked));
            const was = value();
            if (e instanceof HTMLSelectElement) {
              const to = [...e.options].find((o) => o.value !== was && o.value !== 'new' && !o.disabled);
              if (!to) continue;
              e.value = to.value;
            } else e.checked = !e.checked;
            e.dispatchEvent(new Event('change', { bubbles: true }));
            n++;
            for (let t = 0; t < 40 && value() !== was; t++) await wait(50);
            if (value() !== was) out.push(`${name}: ${value()}, not ${was}`);
          }
          return { n, out };
        });
        assert.deepEqual(stuck.out, [], `${u}: left showing what the file hasn't`);
        assert.ok(stuck.n > 0, `${u}: nothing to choose`);
        tried += stuck.n;
        if (u === 'column') {
          // Another specification chosen, and the old one kept by the file:
          // both are shown, with why.
          await dialog.getByRole('combobox', { name: 'Specification 2' }).selectOption({ label: 'Distillate flow' });
          await dialog.locator('[data-at="spec.2"]').waitFor();
          const kinds = await dialog
            .getByRole('combobox', { name: /^Specification/ })
            .evaluateAll((all) => all.map((e) => (e as HTMLSelectElement).value));
          assert.deepEqual(kinds, ['reflux_ratio', 'flow:distillate', 'flow:bottoms']);
          await dialog.getByRole('alert').getByText('Not today').waitFor();
        }
        await dialog.getByRole('button', { name: 'Close', exact: true }).click();
      }
      noErrors(f.page);
      await f.page.context().close();
    }
    assert.ok(tried >= 15, `${tried} choices tried`);
  });

  it('writes two parts of one list changed at once, each on the one before', async () => {
    const page = await open(
      fileOf(
        'lists.toml',
        head + '\n[unit.share]\ntype = "splitter"\nin = "feed1"\nout = ["a", "b", "c"]\nfractions = [0.5, "", ""]\n',
      ),
      '',
      'diagram',
    );
    await click(page, block(page, 'share').locator('.hit'));
    await form(page, 'share').getByText('Split').first().waitFor();
    await page.waitForFunction(() => document.querySelectorAll('[role=dialog] input.num').length >= 3);
    await page.evaluate(() => {
      const boxes = [...document.querySelectorAll<HTMLInputElement>('[role=dialog] input.num')].slice(1, 3);
      boxes.forEach((b, i) => {
        b.value = ['0.3', '0.2'][i] ?? '';
        b.dispatchEvent(new Event('change', { bubbles: true }));
      });
    });
    await until(page, 'both fractions', (x) => /fractions = \[0\.5, 0\.3, 0\.2\]/.test(x.docs[0]?.text ?? ''));
    noErrors(page);
    await page.context().close();

    // Two reactions of a reactor unticked at once.
    const pfr = await open(join(repo, 'testdata', 'flowsheets', 'reformer.toml'), '', 'diagram');
    await click(pfr, block(pfr, 'reformer').locator('.hit'));
    await form(pfr, 'reformer').getByRole('checkbox').nth(2).waitFor();
    await pfr.evaluate(() => {
      const boxes = [...document.querySelectorAll<HTMLInputElement>('[role=dialog] input[type=checkbox]')].slice(0, 2);
      for (const b of boxes) {
        b.checked = false;
        b.dispatchEvent(new Event('change', { bubbles: true }));
      }
    });
    await until(pfr, 'both out', (x) =>
      /\nreactions = \["[^",]+"\]\n/.test((x.docs[0]?.text ?? '').split('[unit.reformer]')[1] ?? ''),
    );
    noErrors(pfr);
    await pfr.context().close();
  });

  it('says a search is under way, asks again when one fails, and puts n-butane first', async () => {
    const page = await open(fileOf('search.toml', head + heater('heater1', 'feed1', 'mid')));
    await section(page, 'components');
    // The first two searches fail, as they may while the database loads.
    await page.evaluate(() => {
      type Service = { request(m: string, p: { query?: string }, on?: unknown): { result: Promise<unknown> } };
      const s = (window as unknown as { __reflux: { service: Service } }).__reflux.service;
      const real = s.request.bind(s);
      let fails = 2;
      s.request = (m, p, on) =>
        m === 'reflux/compounds' && p.query !== undefined && fails-- > 0
          ? { result: Promise.reject(new Error('still loading')) }
          : real(m, p, on);
    });
    await page
      .getByRole('searchbox')
      .or(page.getByPlaceholder(/search|find|add/i))
      .first()
      .fill('butane');
    await page.getByText('Searching the database…').waitFor();
    assert.equal(await page.getByText('No compound in the database matches.').count(), 0);
    await page.locator('tr.match').first().waitFor();
    assert.match(await page.locator('tr.match').first().innerText(), /^\s*n-butane/i);
    await page
      .getByRole('searchbox')
      .or(page.getByPlaceholder(/search|find|add/i))
      .first()
      .fill('unobtainium');
    await page.getByText('No compound in the database matches.').waitFor();
    noErrors(page);
    await page.context().close();
  });

  it("shows a specification's unit whole, and the model families on one line each in a narrow window", async () => {
    const page = await open(join(repo, 'testdata', 'flowsheets', 'depropanizer.toml'), '', 'diagram');
    await click(page, block(page, 'column').locator('.hit'));
    const c = form(page, 'column');
    // The most rows it ever shows: one being replaced never stands beside its
    // replacement, where a number typed would go with it.
    await c.evaluate((f: HTMLElement) => {
      const w = window as unknown as { __most: number };
      w.__most = 0;
      const count = () => (w.__most = Math.max(w.__most, f.querySelectorAll('[data-at^="spec."]').length));
      count();
      new MutationObserver(count).observe(f, { subtree: true, childList: true });
    });
    await c.getByRole('combobox', { name: 'Specification 2' }).selectOption({ label: 'Distillate flow' });
    await c.getByRole('textbox', { name: 'Its value' }).last().fill('40');
    await press(page, 'Tab');
    const unit = c.getByRole('combobox', { name: "Its value's unit" }).last();
    // The number typed and its unit chosen as the row they replace was still
    // leaving the file: neither lost.
    await unit.selectOption('kmol/h');
    await until(page, 'kmol/h', (x) => (x.docs[0]?.text ?? '').includes('40 kmol/h'));
    assert.match(await textOf(page), /specs = \["reflux_ratio = 2\.5", "distillate\.F = 40 kmol\/h"\]/);
    // One the file has already, changed three times at once: the last number
    // in the last unit.
    await c.evaluate((f: HTMLElement) => {
      const row = f.querySelector<HTMLElement>('[data-at="spec.1"]');
      const [n, u] = [
        row?.querySelector<HTMLInputElement>('input.num'),
        row?.querySelector<HTMLSelectElement>('select[aria-label="Its value\'s unit"]'),
      ];
      if (!n || !u) throw new Error('no number and unit');
      for (const [e, v] of [
        [n, '45'],
        [n, '50'],
        [u, 'mol/s'],
      ] as const) {
        e.value = v;
        e.dispatchEvent(new Event('change', { bubbles: true }));
      }
    });
    await until(
      page,
      'the last of three',
      (x) => !!x.docs[0]?.text.includes('specs = ["reflux_ratio = 2.5", "distillate.F = 50 mol/s"]'),
    );
    assert.equal(await page.evaluate(() => (window as unknown as { __most: number }).__most), 2, 'rows at once');
    // Each unit whole beside the list's arrow, in the list's own font: at
    // 15.8 px "kmol/h" lost half its h, and read "kmol/l".
    const room = await unit.evaluate((e: HTMLSelectElement) => {
      const s = getComputedStyle(e);
      const g = document.createElement('canvas').getContext('2d');
      const shown = e.selectedOptions[0];
      if (!g || !shown) throw new Error('nothing to measure');
      g.font = `${s.fontWeight} ${s.fontSize} ${s.fontFamily}`;
      return ['K', 'mmHg', 'kmol/h', 'mol/min', 'MJ/kmol'].map((u) => {
        shown.textContent = u;
        return e.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight) - g.measureText(u).width;
      });
    });
    assert.ok(Math.min(...room) >= 19, `${room.join(', ')} px beside the units`);
    noErrors(page);
    await page.context().close();

    const models = await open(join(repo, 'testdata', 'flowsheets', 'reference.toml'));
    await models.setViewportSize({ width: 1200, height: 800 });
    await section(models, 'models');
    const box = await models.locator('.segmented').boundingBox();
    const beside = await pane(models).boundingBox();
    assert.ok(box && beside);
    assert.ok(box.x + box.width <= beside.x, 'none under the pane beside it');
    const cut = await models
      .locator('.segmented button')
      .evaluateAll((all) => all.filter((b) => b.scrollHeight > b.clientHeight || b.scrollWidth > b.clientWidth).length);
    assert.equal(cut, 0, 'no name cut off');
    noErrors(models);
    await models.context().close();
  });
});

// What M16's steps 3 and 4 put right: a refusal's amounts in the units chosen, a
// percentage in a feed's form, a splitter of three outlets, a shortcut column's
// design, and the basis in a narrow window.
describe('everyday faults (M16)', () => {
  const at = (page: Page, name: string) => page.getByRole('option', { name, exact: true });
  const form = (page: Page, name: string) => page.getByRole('dialog', { name: `${name}'s settings`, exact: true });
  const click = async (page: Page, name: string) => {
    const b = await at(page, name).locator('.hit').boundingBox();
    assert.ok(b);
    await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
  };
  const text = async (page: Page) => (await state(page)).docs[0]?.text ?? '';
  const written = async (page: Page, what: RegExp) => {
    for (let i = 0; i < 200 && !what.test(await text(page)); i++) await page.waitForTimeout(25);
    assert.match(await text(page), what);
  };

  it('keeps percentages, changes one share of three, and refuses in the units chosen', async () => {
    const path = join(work, 'everyday.toml');
    writeFileSync(
      path,
      `format = 9

[components]
names = ["methane", "ethane"]

[model]
equation = "PR"

[feed.feed1]
T = "300 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { methane = "40 %", ethane = "60 %" }

[unit.splitter1]
type = "splitter"
in = "feed1"
out = ["a", "b", "c"]
fractions = [0.2, 0.3, 0.5]

[unit.valve1]
type = "valve"
in = "c"
out = "low"
outlet_P = "5 bar"

[diagram.stream.feed1]
at = [4, 8]

[diagram.unit.splitter1]
at = [12, 8]

[diagram.unit.valve1]
at = [30, 8]
`,
    );
    const page = await open(path, '', 'diagram');
    await page.evaluate(() =>
      (window as unknown as { __reflux: { setUnits(u: string): Promise<void> } }).__reflux.setUnits('engineering'),
    );
    await until(page, 'the service in the new units', (s) => s.serviceState === 'ready');

    // The feed's form has its percentages, and changing its flow leaves them.
    await click(page, 'feed feed1');
    const feed = page.getByRole('dialog', { name: /feed1/ });
    const share = feed.locator('#feed-x-methane');
    assert.equal(await share.inputValue(), '40 %');
    await feed.locator('#feed-x-ethane').fill('70%');
    await feed.locator('#feed-x-methane').fill('30 %');
    await feed.getByRole('textbox', { name: 'Flow' }).fill('20');
    await feed.locator('button.default').click();
    await written(page, /flow = "20 mol\/s"/);
    await written(page, /mole_fractions = \{ methane = "30 %", ethane = "70 %" \}/);
    await press(page, 'Escape');

    // The third outlet's share: the last of the others takes what's left.
    await click(page, 'unit splitter1');
    const third = form(page, 'splitter1').getByRole('textbox', { name: "c's fraction" });
    await third.fill('0.4');
    await third.press('Tab');
    await written(page, /fractions = \[0\.2, 0\.4, 0\.4\]/);
    await form(page, 'splitter1').getByRole('textbox', { name: "a's fraction" }).fill('0.1');
    await press(page, 'Tab');
    await written(page, /fractions = \[0\.1, 0\.4, 0\.5\]/);
    await press(page, 'Escape');

    // A valve can't raise the pressure, and says so in bar.
    await click(page, 'unit valve1');
    const box = form(page, 'valve1').getByRole('textbox', { name: 'Outlet pressure' });
    await box.fill('20');
    await box.press('Tab');
    await written(page, /outlet_P = "20 bar"/);
    await press(page, 'F5');
    const s = await until(page, 'the refusal', (x) => x.solved?.status === 'failed');
    assert.match(s.solved?.message ?? '', /can't raise 10 bar to 20 bar/);
    assert.match(await page.locator('main, body').first().innerText(), /can't raise 10 bar to 20 bar/);
    noErrors(page);
    await page.context().close();
  });

  it("says which stages a shortcut column's design counts, and fits the basis in a narrow window", async () => {
    const page = await open(join(repo, 'testdata', 'flowsheets', 'depropanizer.toml'), '', 'diagram');
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved');
    await row(page, 'unit.shortcut').click();
    const design = page.getByRole('table', { name: "shortcut's design" });
    await design.waitFor();
    const rows = await design
      .locator('tr')
      .evaluateAll((all) =>
        all.map((r) => [r.querySelector('th')?.textContent?.trim(), r.querySelector('td.num')?.textContent?.trim()]),
      );
    const of = (name: string) => rows.find((r) => r[0] === name)?.[1];
    assert.match(of('Equilibrium stages') ?? '', /^19\.\d+$/);
    assert.equal(of('Stages in a column'), '21');
    assert.equal(of('Feed stage'), '11');
    assert.ok(Number(of('Relative volatility of propane')) > 1, JSON.stringify(rows));
    assert.match(
      await pane(page).innerText(),
      /leave out a total condenser\. A column counts its condenser and reboiler among/,
    );
    await shot(page, 'shortcut_design');

    // With the tree and the results beside it.
    await page.setViewportSize({ width: 1240, height: 800 });
    await section(page, 'models');
    await page.locator('#eq').waitFor();
    const right = await page.locator('.page > .form').evaluate((e) => {
      const style = getComputedStyle(e);
      return e.getBoundingClientRect().left + e.clientWidth - parseFloat(style.paddingRight);
    });
    for (const id of ['#eq', '#alpha', '.matrix']) {
      const b = await page.locator(id).boundingBox();
      assert.ok(b && b.x + b.width <= right + 0.5, `${id} ends at ${(b?.x ?? 0) + (b?.width ?? 0)} of ${right}`);
    }
    const cut = await page
      .locator('.models button')
      .evaluateAll((all) => all.filter((b) => b.scrollHeight > b.clientHeight || b.scrollWidth > b.clientWidth).length);
    assert.equal(cut, 0, 'nothing cut in the list of models');
    await shot(page, 'models_narrow');
    await section(page, 'components');
    const said = page.locator('.bar .total');
    const line = await said.evaluate((e) => [e.getClientRects().length, e.getBoundingClientRect().height]);
    assert.ok(line[0] === 1 && (line[1] ?? 99) < 24, `one line: ${line.join(', ')}`);
    noErrors(page);
    await page.context().close();
  });
});

// The forms for specifications, studies and optimisations (M15's steps 5 to
// 7): each added, changed, run, renamed and removed without the text, each
// change one step of undo that keeps every other byte (criteria 3 and 4).
describe('specifications, studies and optimisations (M15)', () => {
  const plant = readFileSync(reference, 'utf8').replace(/\r\n/g, '\n').replace('format = 1', 'format = 9');
  const spec = `
[spec.stable]
vary = "unit.valve.outlet_P"
between = ["1 bar", "20 bar"]
until = "product.y[CH4] = 0.02"
`;
  const study = `
[study.cooler]
vary = [{ key = "unit.cooler.outlet_T", from = "225 K", to = "260 K", points = 8 }]
report = { gas_methane = "gas.y[CH4]", recovery = "product.n[C3H8] / feed.n[C3H8]" }
`;
  const best = `
[optimize.recovery]
vary = [
    { key = "unit.cooler.outlet_T", between = ["225 K", "260 K"] },
    { key = "feed.feed.P", between = ["25 bar", "31 bar"] },
]
maximize = "product.n[C3H8]"
subject_to = ["cooler.duty >= -650 kW", "gas.y[CH4] >= 0.9"]
`;
  const fileOf = (name: string, text: string) => {
    const file = join(work, name);
    writeFileSync(file, text);
    return file;
  };
  const textOf = async (page: Page) => (await state(page)).docs[0]?.text ?? '';
  const untilText = async (page: Page, what: string, ok: (text: string) => boolean) => {
    let text = '';
    try {
      return await until(page, what, (s) => ok((text = s.docs[0]?.text ?? '')));
    } catch {
      return assert.fail(`timed out waiting for ${what}, the text\n${text}`);
    }
  };
  /** The last solve is of the text as it is, and nothing's running. */
  async function solvedNow(page: Page, status = 'solved') {
    await page.waitForFunction(
      (want) => {
        const a = (
          window as unknown as {
            __reflux: {
              busy: boolean;
              solved: { version: number; status: string } | null;
              docs: { version: number }[];
            };
          }
        ).__reflux;
        return !a.busy && a.solved?.status === want && a.solved.version === a.docs[0]?.version;
      },
      status,
      { timeout: 30_000 },
    );
  }
  /** By F5: Auto-solve leaves a solve that takes over a second, as on a busy machine, to it. */
  const solve = async (page: Page, status = 'solved') => {
    await press(page, 'F5');
    await solvedNow(page, status);
  };
  /** A group of the tree opened. */
  async function group(page: Page, id: string) {
    const g = page.locator(`[role=treeitem][data-id="${id}"][aria-expanded]`);
    await g.waitFor();
    if ((await g.getAttribute('aria-expanded')) === 'false') await g.locator('.chev').click();
  }
  /** A field's text, given and left by Tab. */
  async function give(l: ReturnType<Page['locator']>, text: string) {
    await l.fill(text);
    await l.press('Tab');
  }
  const at = (l: ReturnType<Page['locator']> | Page, id: string) => l.locator(`[data-at="${id}"]`);
  const undo = (page: Page) => page.getByRole('button', { name: 'Undo', exact: true }).click();
  const specForm = (page: Page, name: string) =>
    page.getByRole('dialog', { name: `${name}, a specification`, exact: true });
  /** A unit chosen by a click on its symbol, which is over its box. */
  async function chooseUnit(page: Page, name: string) {
    const b = await page
      .getByRole('option', { name: `unit ${name}`, exact: true })
      .locator('.hit')
      .boundingBox();
    assert.ok(b);
    await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
  }
  const setup = (page: Page) => page.locator('.setup');
  const said = (page: Page) => page.locator('.run .status');
  const run = (page: Page) => page.locator('.run').getByRole('button', { name: 'Run', exact: true });
  it('adds a specification on the diagram, marks what it varies and reads, and says what it found', async () => {
    const page = await open(fileOf('spec.toml', plant), '', 'diagram');
    await solve(page);
    // Begun from the tree: its form on the diagram, nothing in the file.
    await row(page, 'flowsheet.specs').getByRole('button', { name: 'New specification…' }).click();
    const form = specForm(page, 'spec1');
    await form.waitFor();
    assert.equal(await textOf(page), plant);
    assert.match(await row(page, 'spec.spec1').innerText(), /spec1/);
    assert.match(await form.getByRole('status').innerText(), /Needed before it goes in the file/);
    // What it varies, by typing: the list has the keys at once.
    await at(form, 'vary').click();
    await page.keyboard.type('valve: pres');
    await press(page, 'Enter');
    assert.match(await at(form, 'vary').innerText(), /valve: outlet pressure/);
    assert.match(await form.innerText(), /It starts from the 5 bar in the file\./);
    await give(at(form, 'lo'), '1');
    await give(at(form, 'hi'), '20');
    // What it meets, from the picker: a stream, its fractions, a compound.
    await form.getByRole('button', { name: 'Choose a variable' }).click();
    await page.keyboard.type('prod');
    await press(page, 'Enter');
    await page
      .getByRole('option', { name: /mole fraction/ })
      .first()
      .click();
    await shot(page, 'choose_variable');
    await page
      .getByRole('listbox', { name: 'Of which component' })
      .getByRole('option', { name: /^methane/ })
      .click();
    assert.equal(await at(form, 'until').inputValue(), 'product.y[CH4]');
    await form.getByText('The mole fraction of methane in product.').waitFor();
    assert.equal(await textOf(page), plant, 'nothing half made is written');
    await give(at(form, 'equals'), '0.02');
    // The last field written, the whole goes in the file, every byte before it kept.
    await untilText(page, 'the specification', (t) => t.includes('[spec.spec1]'));
    assert.equal(await textOf(page), plant + spec.replace('stable', 'spec1'));
    await solve(page);
    await form.getByRole('img', { name: 'Met', exact: true }).waitFor();
    assert.match(await form.innerText(), /140130\s*Pa/);
    // What it reads (a product: its tag boxed, no line of it marked) joined to what it varies.
    await page.locator('.canvas .link').waitFor({ state: 'attached' });
    assert.equal(await page.locator('.canvas .read').count(), 0);
    await shot(page, 'spec_form');
    // One step back is as it was; the form goes with it.
    await press(page, 'Escape');
    await form.waitFor({ state: 'detached' });
    assert.equal(await page.locator('.canvas .link').count(), 0);
    await undo(page);
    await untilText(page, 'the undo', (t) => t === plant);
    noErrors(page);
    await page.context().close();
  });

  it("shows a specification's refusal at its field and an unreachable target in its form, and renames and removes it", async () => {
    const page = await open(fileOf('refused.toml', plant + spec), '', 'diagram');
    await solve(page);
    await group(page, 'flowsheet.specs');
    await row(page, 'spec.stable').click();
    const form = specForm(page, 'stable');
    await form.waitFor();
    // Refused in reflux's own words, under the range; the file as it was.
    await give(at(form, 'hi'), '0.5');
    await form.getByRole('alert').filter({ hasText: 'Its least value must be below its most.' }).waitFor();
    assert.equal(await textOf(page), plant + spec);
    assert.match(await form.getByRole('status').innerText(), /The file is as it was/);
    await form.getByRole('button', { name: 'Put back the file’s' }).click();
    assert.equal(await at(form, 'hi').inputValue(), '20');
    // Esc in a field puts back what it held, and keeps the form.
    await at(form, 'hi').fill('7');
    await press(page, 'Escape');
    assert.equal(await at(form, 'hi').inputValue(), '20');
    assert.match(await form.getByRole('status').innerText(), /“7” wasn't kept/);
    // A target out of reach: the reason in the range's own units.
    await give(at(form, 'equals'), '0.5');
    await solve(page, 'failed');
    await form.getByText(/^Its target is out of reach: with unit\.valve\.outlet_P from 1 bar to 20 bar, /).waitFor();
    await row(page, 'spec.stable').getByRole('img', { name: 'Failed' }).waitFor();
    assert.match((await row(page, 'spec.stable').getAttribute('title')) ?? '', /^its target is out of reach/);
    await shot(page, 'spec_unreached');
    await give(at(form, 'equals'), '0.02');
    await solve(page);
    // Renamed: the same form, the same place, its row and its table.
    await give(at(form, 'name'), 'light ends');
    await untilText(page, 'the new name', (t) => t === plant + spec.replace('stable', '"light ends"'));
    await specForm(page, 'light ends').waitFor();
    await row(page, 'spec.light ends').waitFor();
    // The unit it varies says so, and leads back to it.
    await specForm(page, 'light ends').getByRole('button', { name: 'Close', exact: true }).click();
    await chooseUnit(page, 'valve');
    const valve = page.getByRole('dialog', { name: "valve's settings", exact: true });
    await valve.getByText(/varies this, and found 140130 Pa\. It starts from here\./).waitFor();
    await valve.getByRole('button', { name: 'light ends', exact: true }).click();
    await specForm(page, 'light ends').waitFor();
    // Removed, then put back by one undo.
    await specForm(page, 'light ends').getByRole('button', { name: 'Remove', exact: true }).click();
    await untilText(page, 'the removal', (t) => t.trimEnd() === plant.trimEnd());
    await specForm(page, 'light ends').waitFor({ state: 'detached' });
    await undo(page);
    await untilText(page, 'the undo', (t) => t.includes('[spec."light ends"]'));
    noErrors(page);
    await page.context().close();
  });

  it('makes a specification by the keyboard alone', async () => {
    const page = await open(fileOf('keys.toml', plant), '', 'diagram');
    await solve(page);
    // The Run menu's: the tree's + is a pointer's.
    await press(page, 'F10');
    for (let i = 0; i < 9 && !(await page.getByRole('menu', { name: 'Run' }).count()); i++)
      await press(page, 'ArrowRight');
    const chosen = () => page.locator('[role=menuitem].at').innerText();
    for (let i = 0; i < 20 && !/New specification/.test(await chosen()); i++) await press(page, 'ArrowDown');
    await press(page, 'Enter');
    const form = specForm(page, 'spec1');
    await form.waitFor();
    const on = () => page.evaluate(() => document.activeElement?.getAttribute('data-at') ?? '');
    for (let i = 0; i < 3 && (await on()) !== 'vary'; i++) await press(page, 'Tab');
    assert.equal(await on(), 'vary');
    await press(page, 'Enter');
    await page.keyboard.type('valve');
    await page.getByRole('option', { name: /^Outlet pressure/ }).waitFor();
    await press(page, 'ArrowUp');
    await press(page, 'Enter');
    assert.equal(await on(), 'vary', 'the keys back on the field');
    const to = async (field: string) => {
      for (let i = 0; i < 6 && (await on()) !== field; i++) await press(page, 'Tab');
      assert.equal(await on(), field);
    };
    await to('lo');
    await page.keyboard.type('1');
    await to('hi');
    await page.keyboard.type('20');
    await to('until');
    // Finished as it's typed: the stream, then its variable.
    await page.keyboard.type('prod');
    await page.getByRole('option', { name: /^product\./ }).waitFor();
    await press(page, 'Enter');
    await page.keyboard.type('y[CH');
    await page.getByRole('option', { name: /^product\.y\[CH4\]/ }).waitFor();
    await press(page, 'Enter');
    assert.equal(await at(form, 'until').inputValue(), 'product.y[CH4]');
    await to('equals');
    await page.keyboard.type('0.02');
    await press(page, 'Enter');
    await untilText(page, 'the specification', (t) => t === plant + spec.replace('stable', 'spec1'));
    noErrors(page);
    await page.context().close();
  });

  it("takes Enter in the variables' list before the service has given it, by what's typed when it does", async () => {
    // Typed on after Enter, that Enter was for the old words: nothing's chosen till the next.
    for (const on of [false, true]) {
      const answers = holding();
      const page = await open(fileOf('late.toml', plant), '', 'diagram', answers.first);
      await solve(page);
      await row(page, 'flowsheet.specs').getByRole('button', { name: 'New specification…' }).click();
      const choose = specForm(page, 'spec1').getByRole('button', { name: 'Choose a variable' });
      await choose.waitFor();
      answers.hold();
      await choose.click();
      const picker = page.getByRole('dialog', { name: 'Choose a variable' });
      const chosen = picker.getByRole('listbox', { name: 'Streams and units' }).getByRole('option', { selected: true });
      await picker.getByText('Reading…').waitFor();
      await page.keyboard.type('pro');
      await press(page, 'Enter');
      if (on) await page.keyboard.type('d');
      // Before there's a list, an arrow stays at its head.
      await press(page, 'ArrowDown');
      await picker.getByText('Reading…').waitFor();
      answers.release();
      if (on) {
        await chosen.filter({ hasText: 'product' }).waitFor();
        await page.waitForTimeout(600);
        await picker.getByText('Choose a stream or a unit.').waitFor();
        await press(page, 'Enter');
      }
      await picker.getByRole('option', { name: /mole fraction/ }).waitFor();
      noErrors(page);
      await page.context().close();
    }
  });
  it("adds a feed by Enter pressed before the file's compounds are known", async () => {
    const text = '# One feed to come.\nformat = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n';
    const answers = holding();
    const page = await open(fileOf('feed.toml', text), '', 'diagram', answers.first);
    await press(page, 'Control+E');
    await page.locator('.canvas text.empty').waitFor();
    await page.getByRole('toolbar', { name: 'Units' }).getByRole('button', { name: 'Feed', exact: true }).focus();
    answers.hold();
    await press(page, 'Enter');
    const form = page.getByRole('dialog', { name: 'New feed' });
    const fill = async (what: string, value: string, unit: string) => {
      await form.getByLabel(what, { exact: true }).fill(value);
      await form.getByLabel(`${what}'s unit`).selectOption(unit);
    };
    await fill('Temperature', '320', 'K');
    await fill('Pressure', '2', 'bar');
    await fill('Flow', '1', 'mol/s');
    assert.equal(await form.getByLabel('methane').count(), 0, 'not known yet');
    await press(page, 'Enter');
    answers.release();
    await form.waitFor({ state: 'detached' });
    await untilText(page, 'the feed', (x) => /\[feed\.feed1\]\nT = "320 K"\nP = "2 bar"\n/.test(x));
    noErrors(page);
    await page.context().close();
  });
  it('asks of each expression once, however slow the answers', async () => {
    const page = await open(fileOf('slow.toml', plant + best), '', 'diagram', late(150));
    await solve(page);
    const asked = () => {
      const times: Record<string, number> = {};
      for (const m of sentLog.slice(from) as { method?: string; params?: { text?: string; equation?: boolean } }[])
        if (m.method === 'reflux/expression') {
          const of = `${m.params?.equation ? '= ' : ''}${m.params?.text}`;
          times[of] = (times[of] ?? 0) + 1;
        }
      return times;
    };
    const from = sentLog.length;
    await group(page, 'analysis.optimisations');
    await row(page, 'optimize.recovery').click();
    await setup(page)
      .getByText(/−696330 W, not met/)
      .waitFor();
    await page.waitForTimeout(500);
    // The goal and each constraint's own side, then both constraints whole: none again as another's answer comes.
    const each = ['product.n[C3H8]', 'cooler.duty', 'gas.y[CH4]', '= cooler.duty >= -650 kW', '= gas.y[CH4] >= 0.9'];
    assert.deepEqual(asked(), Object.fromEntries(each.map((e) => [e, 1])));
    noErrors(page);
    await page.context().close();
  });
  it("begins a study from a unit's own setting, and runs it once nothing's still needed", async () => {
    const file = fileOf('study.toml', plant);
    const page = await open(file, '', 'diagram');
    await solve(page);
    await chooseUnit(page, 'cooler');
    const cooler = page.getByRole('dialog', { name: "cooler's settings", exact: true });
    await cooler.getByRole('button', { name: 'Vary the outlet temperature' }).click();
    await shot(page, 'vary_menu');
    await page.getByRole('menuitem', { name: /^New study…/ }).click();
    // Its document, the input chosen, the keys at the first field needed.
    await setup(page).waitFor();
    await at(page, 'vary.0').filter({ hasText: 'cooler: outlet temperature' }).waitFor();
    await page.waitForFunction(() => document.activeElement?.getAttribute('data-at') === 'vary.0.from');
    assert.match(await said(page).innerText(), /Needed before it can run\. It isn’t in the file yet\./);
    await give(at(page, 'vary.0.from'), '225');
    await give(at(page, 'vary.0.to'), '260 K');
    await give(at(page, 'vary.0.points'), '8');
    assert.match(await setup(page).innerText(), /every 5 K/);
    await give(at(page, 'report.0.name'), 'recovery');
    // Run goes to what's still needed, never greyed out for it.
    assert.equal(await run(page).isEnabled(), true);
    await run(page).click();
    await page.waitForFunction(() => document.activeElement?.getAttribute('data-at') === 'report.0.text');
    assert.equal(await textOf(page), plant);
    // What can't be read says why under it, and isn't written.
    await give(at(page, 'report.0.text'), 'product.n[C3H8] / fed.n[C3H8]');
    // Refused by the file too, and said once: under its field, not at the foot as well.
    await setup(page)
      .getByRole('alert')
      .filter({ hasText: /^no stream or unit fed here$/ })
      .waitFor();
    await changesMade(page);
    assert.deepEqual(await setup(page).getByRole('alert').allInnerTexts(), ['no stream or unit fed here']);
    await at(page, 'report.0.text').fill('product.n[C3H8] / feed.n[C3H8]');
    // Run at once: what's typed is written first, then run.
    await press(page, 'Control+F5');
    await said(page).filter({ hasText: '8 points: 8 solved' }).waitFor({ timeout: 60_000 });
    const table = `
[study.study1]
vary = [{ key = "unit.cooler.outlet_T", from = "225 K", to = "260 K", points = 8 }]
report = { recovery = "product.n[C3H8] / feed.n[C3H8]" }
`;
    assert.equal(await textOf(page), plant + table);
    // Undone in one step, its document with it; done again, it's back.
    await undo(page);
    await untilText(page, 'the undo', (t) => t === plant);
    await page.getByRole('button', { name: 'Redo', exact: true }).click();
    await untilText(page, 'the redo', (t) => t === plant + table);
    noErrors(page);
    await page.context().close();
  });

  it('draws the flowsheet as it is after a study’s page covered it, a save under another name, and a file opened again', async () => {
    const page = await open(fileOf('drawn.toml', plant + study), '', 'diagram');
    await solve(page);
    const symbol = (name: string) => page.locator(`.node[data-id="unit:${name}"]`);
    const heater = () =>
      page.evaluate(() => {
        type A = { diagram: { insert: (type: string, on: null, at: { x: number; y: number }) => Promise<void> } };
        return (window as unknown as { __reflux: A }).__reflux.diagram.insert('heater', null, { x: 60, y: 40 });
      });
    // The diagram's own page gone while a study's is shown: it still follows the file after.
    await group(page, 'analysis.studies');
    await row(page, 'study.cooler').click();
    await setup(page).waitFor();
    await page.getByRole('tab', { name: 'drawn.toml' }).click();
    await symbol('cooler').waitFor();
    await heater();
    await symbol('heater1').waitFor();
    // Under another name it's the same drawing, looked at from the same place.
    const at = () => page.locator('.canvas g[transform^="scale("]').first().getAttribute('transform');
    await page.getByRole('button', { name: 'Zoom in' }).click();
    const looked = await at();
    const to = join(work, 'drawn_again.toml');
    await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), to);
    await press(page, 'Control+Shift+S');
    await page.getByRole('tab', { name: 'drawn_again.toml' }).waitFor();
    assert.equal(await at(), looked);
    await heater();
    await symbol('heater2').waitFor();
    // Closed without that, and opened again: as it was saved.
    await page.evaluate((path) => {
      type A = {
        shell: { ask: unknown };
        area: { groups: { id: number; active: number }[] };
        mayClose: () => Promise<boolean>;
        closeTab: (group: number, index: number) => Promise<void>;
        openPath: (path: string) => Promise<void>;
      };
      const app = (window as unknown as { __reflux: A }).__reflux;
      app.mayClose = () => Promise.resolve(true);
      const g = app.area.groups[0];
      return app.closeTab(g?.id ?? 0, g?.active ?? 0).then(() => app.openPath(path));
    }, to);
    await symbol('heater1').waitFor();
    assert.equal(await symbol('heater2').count(), 0);
    await heater();
    await symbol('heater2').waitFor();
    // The first file is another flowsheet now, as it was saved before any of this.
    await page.evaluate(
      (path) =>
        (window as unknown as { __reflux: { openPath: (path: string) => Promise<void> } }).__reflux.openPath(path),
      join(work, 'drawn.toml'),
    );
    await symbol('heater1').waitFor({ state: 'detached' });
    await symbol('cooler').waitFor();
    noErrors(page);
    await page.context().close();
  });

  it('keeps its results when saved under another name, and solves what was changed just before', async () => {
    const page = await open(fileOf('before.toml', plant + study), '', 'diagram');
    await solve(page);
    await group(page, 'analysis.studies');
    await row(page, 'study.cooler').click();
    await setup(page).waitFor();
    for (const n of ['7', '6']) {
      await give(at(page, 'vary.0.points'), n);
      await untilText(page, 'the points', (t) => t.includes(`points = ${n}`));
    }
    // Solved as it is now, by asking: Auto-solve leaves a file alone while its study runs, and
    // one whose last solve took a second, as a busy machine's may.
    await solve(page);
    await run(page).click();
    const done = said(page).filter({ hasText: /points: \d+ solved/ });
    await done.waitFor({ timeout: 60_000 });
    const saveAs = async (name: string) => {
      const to = join(work, name);
      await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), to);
      await press(page, 'Control+Shift+S');
      await until(page, 'the save', (s) => s.docs[0]?.path === to.replaceAll('\\', '/') || s.docs[0]?.path === to);
    };
    const words = await done.innerText();
    await page.evaluate(() => {
      const a = (window as unknown as { __reflux: { docs: { uri: string }[]; shownStreams: Record<string, string[]> } })
        .__reflux;
      a.shownStreams = { [a.docs[0]?.uri ?? '']: ['gas'] };
    });
    await saveAs('after.toml');
    await page.waitForTimeout(500);
    assert.equal(await said(page).innerText(), words, "the study's");
    assert.match(await page.locator('footer').innerText(), /Solved in/, "the solve's");
    const chosen = await page.evaluate(() => {
      const a = (window as unknown as { __reflux: { docs: { uri: string }[]; shownStreams: Record<string, string[]> } })
        .__reflux;
      return [Object.keys(a.shownStreams).length, a.shownStreams[a.docs[0]?.uri ?? '']];
    });
    assert.deepEqual(chosen, [1, ['gas']], 'the streams chosen for the table');
    // Its setup still follows the text.
    await page.evaluate(() => {
      type A = { docs: { uri: string; text: string }[]; change(uri: string, text: string): void };
      const a = (window as unknown as { __reflux: A }).__reflux;
      const d = a.docs[0];
      if (d) a.change(d.uri, d.text.replace('points = 6', 'points = 5'));
    });
    await page.waitForFunction(
      () => document.querySelector<HTMLInputElement>('[data-at="vary.0.points"]')?.value === '5',
    );
    noErrors(page);
    await page.context().close();

    // Changed, and saved before Auto-solve's moment has passed: solved all the same, and nothing's left waiting.
    // One drum, which any machine solves within Auto-solve's second.
    const flash = readFileSync(join(repo, 'examples', 'first-flash.toml'), 'utf8');
    const small = await open(fileOf('drum.toml', flash), '', 'diagram');
    await solve(small);
    await small.evaluate(
      async (to) => {
        type A = {
          autoTimers: object;
          lastSolve: Record<string, { ms: number }>;
          docs: { uri: string; text: string; version: number; checked: number }[];
          change(uri: string, text: string): void;
          saveDoc(d: unknown, as: boolean): Promise<boolean>;
        };
        const w = window as unknown as { __reflux: A; __refluxDialogs: string[] };
        const d = w.__reflux.docs[0];
        if (!d) throw new Error('no document');
        w.__refluxDialogs = [to];
        // Auto-solve leaves a file alone whose last solve took over a second, as a busy machine's may.
        for (const x of Object.values(w.__reflux.lastSolve)) x.ms = 1;
        w.__reflux.change(d.uri, d.text.replace('"5 bar"', '"4 bar"'));
        while (!Object.keys(w.__reflux.autoTimers).length) await new Promise((r) => setTimeout(r, 1));
        await w.__reflux.saveDoc(d, true);
      },
      join(work, 'quick.toml'),
    );
    await small.waitForFunction(() => {
      type A = {
        busy: boolean;
        solved: { uri: string; version: number } | null;
        docs: { uri: string; version: number }[];
      };
      const a = (window as unknown as { __reflux: A }).__reflux;
      const d = a.docs[0];
      return !a.busy && !!d?.uri.endsWith('quick.toml') && a.solved?.uri === d.uri && a.solved.version === d.version;
    });
    noErrors(small);
    await small.context().close();
  });
  it("lets another flowsheet's solve finish before Auto-solve's own, and stops its own older one", async () => {
    const flash = readFileSync(join(repo, 'examples', 'first-flash.toml'), 'utf8');
    const page = await open(fileOf('one.toml', flash), '', 'diagram', slow('reflux/solve', 500));
    await solve(page);
    await page.evaluate(
      (f) => (window as unknown as { __reflux: { openPath(p: string): Promise<void> } }).__reflux.openPath(f),
      fileOf('two.toml', flash),
    );
    await page.waitForFunction(() => {
      type A = { docs: { version: number; checked: number }[] };
      const { docs } = (window as unknown as { __reflux: A }).__reflux;
      return docs.length === 2 && docs.every((d) => d.checked === d.version);
    });
    const stops = () => sentLog.filter((m) => (m as { method?: string }).method === '$/cancelRequest').length;
    // One is changed while a solve is under way, and how each stands once all are over.
    const during = (what: 'other' | 'own') =>
      page.evaluate(async (which) => {
        type D = { uri: string; text: string; version: number; solve: { status: string; stale: boolean } | null };
        type A = {
          autoTimers: object;
          lastSolve: Record<string, { ms: number }>;
          busy: boolean;
          run: object | null;
          docs: D[];
          change(uri: string, text: string): void;
          solve(d: D): Promise<void>;
        };
        const a = (window as unknown as { __reflux: A }).__reflux;
        const [one, two] = a.docs as [D, D];
        const change = async (d: D, to: string) => {
          // Auto-solve leaves a file alone whose last solve took over a second, as a busy machine's may.
          for (const x of Object.values(a.lastSolve)) x.ms = 1;
          a.change(d.uri, d.text.replace(/^P = "\d bar"/m, `P = "${to} bar"`));
          while (!Object.keys(a.autoTimers).length) await new Promise((r) => setTimeout(r, 1));
        };
        await change(one, which === 'other' ? '4' : '3');
        void a.solve(which === 'other' ? two : one);
        // Begun before the text moves on.
        while (!a.run) await new Promise((r) => setTimeout(r, 1));
        if (which === 'own') await change(one, '2');
        while (a.busy) await new Promise((r) => setTimeout(r, 5));
        return [one, two].map((d) => `${d.solve?.status}${d.solve?.stale ? ', of an older text' : ''}`);
      }, what);
    const before = stops();
    assert.deepEqual(await during('other'), ['solved', 'solved']);
    assert.equal(stops() - before, 0, 'the other left to finish');
    assert.deepEqual(await during('own'), ['solved', 'solved']);
    assert.equal(stops() - before, 1, 'its own older one stopped');
    noErrors(page);
    await page.context().close();
  });
  it("changes a study's every part in its document, each point the command's, and plots it", async () => {
    const page = await open(fileOf('parts.toml', plant + study), '', 'diagram');
    await solve(page);
    await group(page, 'analysis.studies');
    await row(page, 'study.cooler').click();
    await setup(page).waitFor();
    const written = (what: string, want: string) =>
      untilText(page, what, (t) => t === plant + want).catch(async (e: unknown) => {
        assert.equal(await textOf(page), plant + want, what);
        throw e;
      });
    // A second input, as a list.
    await setup(page).getByRole('button', { name: 'Add a second input' }).click();
    await at(page, 'vary.1').click();
    await page.keyboard.type('feed: pres');
    await press(page, 'Enter');
    await setup(page).getByLabel('Its values').nth(1).selectOption({ label: 'A list' });
    await give(at(page, 'vary.1.list'), '25, 28, 31');
    const two = study.replace(
      'points = 8 }]',
      'points = 8 }, { key = "feed.feed.P", values = ["25 bar", "28 bar", "31 bar"] }]',
    );
    await written('the second input', two);
    assert.match(await setup(page).innerText(), /8 × 3 = 24 points/);
    // Solved here: Auto-solve doesn't when the last solve took over a second.
    await solve(page);
    // One already varied can't be again: it says so in the list.
    await at(page, 'vary.1').click();
    assert.match(await page.getByRole('option', { name: /the other input/ }).innerText(), /Outlet temperature/);
    await shot(page, 'choose_input');
    await press(page, 'Escape');
    // Sensitivities: of an output, with respect to an input; then the points a cold start.
    await setup(page)
      .getByRole('button', { name: /^Sensitivities/ })
      .click();
    await setup(page).getByRole('checkbox', { name: 'recovery' }).check();
    assert.equal(await textOf(page), plant + two, 'half of it is not written');
    await setup(page).getByRole('button', { name: 'Add an input', exact: true }).click();
    await page.keyboard.type('cooler');
    await press(page, 'Enter');
    const sens = `${two}sensitivities = { outputs = ["recovery"], inputs = ["unit.cooler.outlet_T"] }\n`;
    await written('the sensitivities', sens);
    await setup(page)
      .getByRole('button', { name: /^Solving/ })
      .click();
    await give(at(page, 'chunk'), '4');
    await written('the chunk', `${sens}chunk = 4\n`);
    await solve(page);
    await at(page, 'report.1.text').focus();
    await setup(page).locator('math').waitFor();
    await shot(page, 'study_form');
    // An output renamed keeps its place and its derivatives.
    await give(at(page, 'report.1.name'), 'X');
    const named = `${sens}chunk = 4\n`.replace('recovery =', 'X =').replace('"recovery"', '"X"');
    await written("the output's name", named);
    // The study renamed: its tab, its row and what's typed in it stay.
    await give(at(page, 'name'), 'both');
    const both = named.replace('study.cooler', 'study.both');
    await written("the study's name", both);
    await page.getByRole('tab', { name: /^Study both(?! plot)/ }).waitFor();
    await row(page, 'study.both').waitFor();
    // Fewer points, then run: each point the command's.
    await give(at(page, 'vary.0.points'), '2');
    await give(at(page, 'vary.1.list'), '25; 31');
    const small = both
      .replace('points = 8', 'points = 2')
      .replace('"25 bar", "28 bar", "31 bar"', '"25 bar", "31 bar"');
    await written('the shorter list', small);
    await run(page).click();
    await said(page).filter({ hasText: '4 points: 4 solved' }).waitFor({ timeout: 60_000 });
    const points = page.getByRole('table', { name: 'points' });
    assert.match(await points.locator('thead').innerText(), /d\(X\)\/d\(unit\.cooler\.outlet_T\)/);
    // Its plot, from its own button; run again there.
    await page.locator('.run').getByRole('button', { name: 'Plot', exact: true }).click();
    await page.locator('.plotdoc svg').first().waitFor();
    await page
      .locator('.plotdoc label')
      .filter({ hasText: /^\s*Plot/ })
      .locator('select')
      .selectOption({ label: 'd(X)/d(unit.cooler.outlet_T)' });
    await page.locator('.plotdoc svg').first().waitFor();
    await page.getByRole('tab', { name: /^Study both(?! plot)/ }).click();
    // Folded away, a line says what it is.
    await setup(page)
      .getByRole('button', { name: /^Setup/ })
      .click();
    assert.match(
      await setup(page).innerText(),
      /varies cooler: outlet temperature and feed: pressure · 2 × 2 points · reports 2/,
    );
    await setup(page)
      .getByRole('button', { name: /^Setup/ })
      .click();
    // Out: its document and its plot's go with it.
    await setup(page).getByRole('button', { name: 'Remove', exact: true }).click();
    await untilText(page, 'the removal', (t) => t.trimEnd() === plant.trimEnd());
    await page.getByRole('tab', { name: /^Study both(?! plot)/ }).waitFor({ state: 'detached' });
    assert.equal(await page.locator('.plotdoc').count(), 0);
    noErrors(page);
    await page.context().close();
  });

  it('sets an optimisation up, runs it, and puts its optimum in the flowsheet in one step', async () => {
    const page = await open(fileOf('best.toml', plant + best), '', 'diagram');
    await solve(page);
    await group(page, 'analysis.optimisations');
    await row(page, 'optimize.recovery').click();
    await setup(page).waitFor();
    // Each constraint as the last solve leaves it.
    await setup(page)
      .getByText(/−696330 W, not met/)
      .waitFor();
    assert.match(await setup(page).innerText(), /0\.92048, met/);
    // One more, taken out again; a start given, then left to the file's.
    await setup(page).getByRole('button', { name: 'Add a constraint' }).click();
    await give(at(page, 'under.2.text'), 'gas.T');
    await setup(page).getByLabel('Held').nth(2).selectOption('>=');
    await give(at(page, 'under.2.limit'), '220 K');
    const three = best.replace('0.9"]', '0.9", "gas.T >= 220 K"]');
    await untilText(page, 'the constraint', (t) => t === plant + three);
    await setup(page).getByRole('button', { name: 'Take this constraint out' }).nth(2).click();
    await untilText(page, 'the constraint out', (t) => t === plant + best);
    await give(at(page, 'vary.0.start'), '232');
    await untilText(page, 'the start', (t) => t.includes('between = ["225 K", "260 K"], start = "232 K" }'));
    await give(at(page, 'vary.0.start'), '');
    await untilText(page, 'no start', (t) => t === plant + best);
    // The goal turned round, and back.
    await setup(page).getByLabel('Goal', { exact: true }).selectOption({ label: 'Minimise' });
    await untilText(page, 'the goal', (t) => t.includes('minimize = "product.n[C3H8]"') && !t.includes('maximize'));
    await undo(page);
    await untilText(page, 'the goal back', (t) => t === plant + best);
    await run(page).click();
    await said(page)
      .filter({ hasText: /Optimal after/ })
      .waitFor({ timeout: 60_000 });
    await solve(page);
    await shot(page, 'optimisation_form');
    // Its optimum, in the units the file has, and nothing else moved.
    await page.getByRole('button', { name: 'Use these values' }).click();
    const s = await untilText(page, 'the optimum', (t) => !t.includes('outlet_T = "230 K"'));
    const text = s.docs[0]?.text ?? '';
    const T = /outlet_T = "([\d.]+) K"/.exec(text)?.[1] ?? '';
    assert.ok(Math.abs(Number(T) - 234.734) < 0.01, T);
    assert.equal(
      text,
      (plant + best).replace('outlet_T = "230 K"', `outlet_T = "${T} K"`).replace('P = "30 bar"', 'P = "31 bar"'),
    );
    await page.getByText(/The flowsheet has them: 234\.73 K and/).waitFor();
    await undo(page);
    await untilText(page, 'the undo', (t) => t === plant + best);
    // Renamed and removed, as a study is; a new one from its +.
    await give(at(page, 'name'), 'most');
    await untilText(page, 'the name', (t) => t === plant + best.replace('recovery', 'most'));
    await setup(page).getByRole('button', { name: 'Remove', exact: true }).click();
    await untilText(page, 'the removal', (t) => t.trimEnd() === plant.trimEnd());
    await row(page, 'analysis.optimisations').getByRole('button', { name: 'New optimisation…' }).click();
    await at(page, 'vary.0').click();
    await page.keyboard.type('cooler');
    await press(page, 'Enter');
    await give(at(page, 'vary.0.lo'), '225');
    await give(at(page, 'vary.0.hi'), '260');
    await give(at(page, 'text'), 'product.n[C3H8]');
    await untilText(page, 'the new one', (t) => t.includes('[optimize.'));
    assert.equal(
      (await textOf(page)).trimEnd(),
      `${plant.trimEnd()}\n\n[optimize.optimisation1]\nvary = [{ key = "unit.cooler.outlet_T", between = ["225 K", "260 K"] }]\nmaximize = "product.n[C3H8]"`,
    );
    noErrors(page);
    await page.context().close();
  });

  it('reaches every control of a study and an optimisation by keyboard, each ringed', async () => {
    const page = await open(fileOf('tabs.toml', plant + study + best), '', 'diagram');
    await solve(page);
    for (const [g, id] of [
      ['analysis.studies', 'study.cooler'],
      ['analysis.optimisations', 'optimize.recovery'],
    ] as const) {
      await group(page, g);
      await row(page, id).click();
      await setup(page).waitFor();
      if (id.startsWith('study')) {
        await setup(page)
          .getByRole('button', { name: /^Sensitivities/ })
          .click();
        await setup(page)
          .getByRole('button', { name: /^Solving/ })
          .click();
      }
      const all = await setup(page).evaluate((s) => {
        const of = [...s.querySelectorAll<HTMLElement>('input,select,button')].filter((e) => !e.closest(':disabled'));
        of.forEach((e, i) => (e.dataset.n = String(i)));
        return of.length;
      });
      assert.ok(all > 15, `${id}: ${all} controls`);
      await setup(page).locator('[data-n="0"]').focus();
      const met = new Set<string>();
      for (let i = 0; i < all + 5; i++) {
        met.add(
          await page.evaluate(() => {
            const a = document.activeElement as HTMLElement;
            const o = getComputedStyle(a);
            return a.dataset.n !== undefined && o.outlineStyle === 'solid' && o.outlineWidth === '2px'
              ? a.dataset.n
              : '';
          }),
        );
        await press(page, 'Tab');
      }
      met.delete('');
      const missed = await setup(page).evaluate(
        (s, seen) =>
          [...s.querySelectorAll<HTMLElement>('[data-n]')]
            .filter((e) => !seen.includes(e.dataset.n ?? ''))
            .map((e) => e.outerHTML.slice(0, 120)),
        [...met],
      );
      // The first was focused by the test, with no key pressed.
      assert.deepEqual(missed.slice(met.has('0') ? 0 : 1), [], id);
    }
    noErrors(page);
    await page.context().close();
  });

  // --- readings, controllers and runs through time (M13) ------------------

  const separator = readFileSync(join(repo, 'testdata', 'm13_dynamic', 'separator.toml'), 'utf8').replace(
    /\r\n/g,
    '\n',
  );
  const plan = (text: string, from: string) => text.slice(text.indexOf(from));
  /** One table of it, to the blank line after it. */
  const table = (text: string, head: string) => `${plan(text, head).split('\n\n')[0]}\n`;
  /** A field of a form by its place, given and left. */
  const put = (l: ReturnType<Page['locator']> | Page, id: string, text: string) => give(at(l, id), text);
  /** Something to vary or change chosen by typing its name. */
  async function pick(page: Page, l: ReturnType<Page['locator']> | Page, id: string, name: string) {
    await at(l, id).click();
    await page.keyboard.type(name);
    await press(page, 'Enter');
  }
  const tuesday = [
    ['feed.F', '102.022 mol/s', '1.5 mol/s'],
    ['gas.F', '67.6649 mol/s', '1.0 mol/s'],
    ['recycle.F', '40.0586 mol/s', '0.6 mol/s'],
    ["'flash gas'.F", '9.90391 mol/s', '0.15 mol/s'],
    ['product.F', '24.6988 mol/s', '0.4 mol/s'],
    ['cold.T', '231.497 K', '0.5 K'],
    ['product.T', '210.291 K', '0.5 K'],
    ['gas.y[CH4]', '0.917982', '0.004'],
  ];
  it('reconciles readings pasted from a table, finds the bad one, and puts what it found in the flowsheet', async () => {
    const page = await open(fileOf('reconcile.toml', plant), '', 'diagram');
    await solve(page);
    await row(page, 'analysis.reconciliations').getByRole('button', { name: 'New reconciliation…' }).click();
    await setup(page).waitFor();
    assert.equal(await textOf(page), plant);
    assert.match(await said(page).innerText(), /Needed before it can run\./);
    await setup(page).getByRole('button', { name: 'Paste a table…' }).click();
    await setup(page)
      .getByRole('textbox', { name: /A row to each reading/ })
      .fill(tuesday.map((r) => r.join('\t')).join('\n'));
    await setup(page).getByRole('button', { name: 'Add the 8 readings' }).click();
    // Each beside what the last solve has there.
    await setup(page).getByText('34.807 mol/s').waitFor();
    await pick(page, setup(page), 'vary.0', 'feed: flow');
    // The last field it needs given, the whole goes in the file, a row to each reading.
    await untilText(page, 'the reconciliation', (t) => t.includes('[reconcile.'));
    for (const [i, name] of ['cooler: outlet', 'valve: outlet pr'].entries()) {
      await setup(page).getByRole('button', { name: 'Add an input' }).click();
      await pick(page, setup(page), `vary.${i + 1}`, name);
    }
    const reading = ([of = '', value = '', error = '']: string[]) => {
      const [v, e] = [value, error].map((x) => (x.includes(' ') ? `"${x}"` : x));
      return `    { of = "${of}", value = ${v}, error = ${e} },\n`;
    };
    const written = `${plant.replace('format = 9', 'format = 10')}
[reconcile.reconcile1]
readings = [
${tuesday.map(reading).join('')}]
vary = [{ key = "feed.feed.flow" }, { key = "unit.cooler.outlet_T" }, { key = "unit.valve.outlet_P" }]
`;
    await untilText(page, 'all three inputs', (t) => t.includes('outlet_P" }]'));
    assert.equal(await textOf(page), written);
    await shot(page, 'reconcile_form');
    await run(page).click();
    const found = page.getByRole('table', { name: 'Readings' });
    await found.waitFor({ timeout: 30_000 });
    assert.match(await said(page).innerText(), /^The readings don’t agree · 8 readings, \d+ iterations, \d+ solves/);
    await page
      .getByText('recycle.F disagrees most: 7.8 standard errors, where 2.7 is the most chance explains.')
      .waitFor();
    // The worst alone is offered to be left out, and it's seen as the page is scrolled to it.
    assert.deepEqual(await found.getByRole('button').allInnerTexts(), ['Leave it out']);
    await page.getByRole('button', { name: 'Use these values' }).scrollIntoViewIfNeeded();
    await shot(page, 'reconciliation');
    await page.getByRole('button', { name: 'Leave recycle.F out' }).click();
    await untilText(page, 'one left out', (t) => t.includes('use = false'));
    assert.equal(await textOf(page), written.replace('error = "0.6 mol/s" }', 'error = "0.6 mol/s", use = false }'));
    assert.equal(await at(setup(page), 'readings.2.text').isEnabled(), true);
    assert.equal(await page.getByRole('button', { name: 'Use these values' }).isDisabled(), true, 'stale');
    await run(page).click();
    await said(page).filter({ hasText: 'The readings agree · 7 readings, 1 left out' }).waitFor({ timeout: 30_000 });
    assert.match(await found.getByRole('row', { name: /recycle\.F/ }).innerText(), /left out/);
    // What it found, in the flowsheet as one change, the readings' own as they were.
    const before = await textOf(page);
    await page.getByRole('button', { name: 'Use these values' }).click();
    await page.locator('.use').getByText('The flowsheet has them: ').waitFor();
    const now = await textOf(page);
    assert.notEqual(now, before);
    assert.equal(plan(now, '[reconcile.'), plan(before, '[reconcile.'));
    assert.match(now, /outlet_T = "231\.\d+ K"/);
    await undo(page);
    await untilText(page, 'one undo', (t) => t === before);
    noErrors(page);
    await page.context().close();
  });

  it('controls a level, runs it through time, and shows any moment of it', async () => {
    const bare = separator.slice(0, separator.indexOf('[controller.pressure]')).trimEnd() + '\n';
    const page = await open(fileOf('run.toml', bare), '', 'diagram');
    await solve(page);
    // From the palette onto the valve: a controller that moves its opening, its form open.
    const palette = page.getByRole('button', { name: 'Controller', exact: true });
    await palette.scrollIntoViewIfNeeded();
    await palette.dragTo(page.locator('[data-id="unit:oil_valve"]'));
    const form = page.getByRole('dialog', { name: 'controller1, a controller', exact: true });
    await form.waitFor();
    assert.equal(await textOf(page), bare);
    assert.match(await at(form, 'moves').innerText(), /oil_valve: opening/);
    await put(form, 'reads', 'drum.level');
    await form.getByText('The level in drum.').waitFor();
    await put(form, 'set', '0.5');
    await at(form, 'action').selectOption({ label: 'it opens' });
    assert.equal(await textOf(page), bare, 'nothing half made is written');
    await put(form, 'gain', '4');
    await untilText(page, 'the controller', (t) => t.includes('[controller.controller1]'));
    await put(form, 'integral', '5');
    const controller = `
[controller.controller1]
reads = "drum.level"
set_point = 0.5
moves = "unit.oil_valve.opening"
action = "direct"
gain = 4
integral_time = "5 min"
`;
    await untilText(page, 'its integral time', (t) => t.endsWith('integral_time = "5 min"\n'));
    assert.equal(await textOf(page), bare + controller);
    // Drawn between what it reads and what it moves, and named there by its form.
    const circle = page.locator('[data-controller="controller1"]');
    await circle.waitFor();
    assert.match((await circle.textContent()) ?? '', /LC/);
    await solve(page);
    await shot(page, 'controller_form');
    await give(form.getByLabel('Name', { exact: true }), 'level');
    await page.locator('[data-controller="level"]').waitFor();
    await press(page, 'Escape');
    await form.waitFor({ state: 'detached' });
    await page.getByRole('dialog', { name: 'level, a controller', exact: true }).waitFor({ state: 'detached' });

    // One begun from the tree waits there with its ring, not in the file, till it's discarded.
    await row(page, 'flowsheet.controllers').getByRole('button', { name: 'New controller…' }).click();
    const begun = page.getByRole('dialog', { name: 'controller1, a controller', exact: true });
    await begun.waitFor();
    assert.match(await begun.getByRole('status').innerText(), /Needed before it goes in the file/);
    await row(page, 'controller.controller1').waitFor();
    assert.equal(await page.locator('[data-controller="controller1"]').count(), 0);
    await begun.getByRole('button', { name: 'Discard' }).click();
    await begun.waitFor({ state: 'detached' });
    await row(page, 'controller.controller1').waitFor({ state: 'detached' });
    assert.equal(await textOf(page), bare + controller.replace('controller1', 'level'));

    // A run through time: how long, and what changes in it.
    await row(page, 'analysis.dynamics').getByRole('button', { name: 'New dynamic run…' }).click();
    await setup(page).waitFor();
    await put(setup(page), 'lasts', '30');
    await setup(page).getByRole('button', { name: 'Add a change' }).click();
    await put(setup(page), 'changes.0.at', '5');
    await pick(page, setup(page), 'changes.0', 'feed: flow');
    await put(setup(page), 'changes.0.to', '12');
    await untilText(page, 'the run', (t) => t.includes('12 mol/s'));
    const all =
      bare +
      controller.replace('controller1', 'level') +
      '\n[dynamic.run1]\nlasts = "30 min"\nchanges = [{ at = "5 min", set = "feed.feed.flow", to = "12 mol/s" }]\n';
    assert.equal(await textOf(page), all);
    const flows = setup(page).getByRole('table', { name: 'What sets each flow' });
    await flows.getByText('0.5, moved by the controller level').waitFor();
    await shot(page, 'run_form');
    await run(page).click();
    const time = page.getByRole('slider');
    await time.waitFor({ timeout: 60_000 });
    assert.match(await said(page).innerText(), /^30 min in \d+ steps, balances closed to /);

    // The end, then the change by the keyboard, just before it and just after.
    await pane(page)
      .getByRole('heading', { name: 'At 30 min' })
      .or(pane(page).getByText('At 30 min'))
      .first()
      .waitFor();
    await time.focus();
    await press(page, 'Home');
    await pane(page).getByText('At 0 s').waitFor();
    await page.getByRole('button', { name: 'Go to the next change' }).click();
    await pane(page).getByText('At 5 min', { exact: true }).waitFor();
    const flow = page.getByRole('table', { name: 'Streams' }).getByRole('row', { name: /^molar flow/ });
    assert.match(await flow.innerText(), /12\.000/);
    await time.focus();
    await press(page, 'ArrowLeft');
    await pane(page).getByText('At 5 min, just before the change').waitFor();
    assert.match(await flow.innerText(), /10\.000/);
    await press(page, 'End');
    await pane(page).getByText('At 30 min').waitFor();
    // The steady solution in its place, and back.
    await page.getByRole('button', { name: 'Show the steady solution' }).click();
    assert.match(await flow.innerText(), /10\.000/);
    await page.getByRole('button', { name: 'Show run1 at 30 min' }).click();
    assert.match(await flow.innerText(), /12\.000/);
    await shot(page, 'run');
    noErrors(page);
    await page.context().close();
  });

  it('chooses how recycles are solved, and says what finished each', async () => {
    const text = plant.replace(/\[solver\]\n[^[]*/, '');
    assert.doesNotMatch(text, /solver/);
    const page = await open(fileOf('solver.toml', text), '', 'diagram');
    await solve(page);
    await page.getByRole('tab', { name: 'Convergence' }).click();
    const block = page.getByRole('heading', { name: /^Block 1/ });
    assert.match(await block.innerText(), /pump\s· by Wegstein$/);
    await page.getByRole('button', { name: 'How it’s solved…' }).click();
    const by = (name: RegExp) => page.getByRole('radio', { name });
    await by(/^Wegstein/).waitFor();
    assert.equal(await by(/^Wegstein/).isChecked(), true, 'the default');
    await by(/^Newton/).check();
    await untilText(page, 'Newton', (t) => t.includes('method = "newton"'));
    assert.equal(table(await textOf(page), '[solver]'), '[solver]\nmethod = "newton"\n');
    assert.match(await textOf(page), /^format = 10$/m);
    await solve(page);
    assert.match(await block.innerText(), /pump\s· by Newton, 1 step$/);
    // A tolerance that isn't one is refused beside it, the text as it was.
    const tol = page.getByLabel('Tolerance');
    const before = await textOf(page);
    await give(tol, '2');
    await page.getByText('A part of 1, above zero: 1e-9, say.').waitFor();
    assert.equal(await textOf(page), before);
    await give(tol, '1e-11');
    await untilText(page, 'a tolerance', (t) => t.includes('tol = '));
    assert.equal(table(await textOf(page), '[solver]'), '[solver]\nmethod = "newton"\ntol = 1e-11\n');
    await shot(page, 'solver');
    // Each at its default again, and the table is gone.
    await give(tol, '');
    await untilText(page, 'no tolerance', (t) => !t.includes('tol = '));
    await by(/^Wegstein/).check();
    await untilText(page, 'no table', (t) => !t.includes('[solver]'));
    assert.equal(await textOf(page), text.replace('format = 9', 'format = 10'));
    noErrors(page);
    await page.context().close();
  });

  it('says where a study’s derivatives come from', async () => {
    // Two feeds mixed at one pressure: raising one's moves nothing, lowering it does.
    const feed = (name: string, t: string) =>
      `[feed.${name}]\nT = "${t}"\nP = "20 bar"\nmolar_flows = { methane = "1 mol/s", ethane = "1 mol/s" }\n\n`;
    const text = `format = 10

[components]
names = ["methane", "ethane"]

[model]
equation = "PR"

${feed('a', '300 K')}${feed('b', '320 K')}[unit.mix]
type = "mixer"
in = ["a", "b"]
out = "c"

[study.pressures]
vary = [{ key = "feed.a.P", values = ["18 bar", "20 bar", "22 bar"] }]
report = { T = "c.T" }
sensitivities = { outputs = ["T"], inputs = ["feed.a.P", "feed.b.T"] }
`;
    const page = await open(fileOf('tied.toml', text), '', 'diagram');
    await group(page, 'analysis.studies');
    await row(page, 'study.pressures').click();
    await run(page).click();
    await page
      .getByText(/^Of 6 derivatives, 1 is from differences, good to .* of their size or better; the rest are exact\.$/)
      .waitFor({ timeout: 30_000 });
    await page
      .getByText(/^d\(T\)\/d\(feed\.a\.P\), at 1 point: of one side, from above: T turns a corner here;/)
      .waitFor();
    await shot(page, 'derivatives');
    noErrors(page);
    await page.context().close();
  });

  it('says what keeps a run from starting, and mends it', async () => {
    // Its oil shut in by nothing: a valve with no opening says nothing of its flow.
    const text = separator.slice(0, separator.indexOf('[controller.pressure]')).replace('opening = 0.5\n', '');
    const page = await open(fileOf('unready.toml', `${text}[dynamic.start]\nlasts = "10 min"\n`), '', 'diagram');
    await solve(page);
    await group(page, 'analysis.dynamics');
    // Ringed in the tree before its page is ever opened.
    const why = 'Can’t run yet: nothing sets the flow of oil out of drum';
    await row(page, 'dynamic.start').getByLabel('Not finished').waitFor();
    assert.equal(await row(page, 'dynamic.start').getAttribute('title'), why);
    await row(page, 'dynamic.start').click();
    const flows = setup(page).getByRole('table', { name: 'What sets each flow' });
    await flows.getByText('nothing yet').waitFor();
    assert.match(await said(page).innerText(), /^Can’t run yet: nothing sets the flow of oil out of drum$/);
    await shot(page, 'run_unready');
    // The valve's own form, at the opening it hasn't.
    await flows.getByRole('button', { name: 'Give oil_valve an opening' }).click();
    const valve = page.getByRole('dialog', { name: /^oil_valve/ });
    await valve.waitFor();
    await page.waitForFunction(() => document.activeElement?.closest('[data-at="opening"]'));
    await page.keyboard.type('0.5');
    await press(page, 'Tab');
    await untilText(page, 'its opening', (t) =>
      /outlet_P = "4 bar"\nopening = 0\.5\n/.test(plan(t, '[unit.oil_valve]')),
    );
    await row(page, 'dynamic.start').click();
    await flows.getByText('oil_valve’s opening').waitFor();
    await row(page, 'dynamic.start').getByLabel('Not finished').waitFor({ state: 'detached' });
    await run(page).click();
    await page.getByRole('slider').waitFor({ timeout: 60_000 });
    noErrors(page);
    await page.context().close();
  });

  it('puts a valve on a product, starts a vessel from its own state, and exports the run', async () => {
    const text = `${separator.slice(0, separator.indexOf('[unit.oil_valve]'))}[diagram.stream.oil]
at = [60, 24]

[dynamic.fill]
lasts = "2 min"
`;
    const answers = holding();
    const page = await open(fileOf('fill.toml', text), '', 'diagram', answers.first);
    await solve(page);
    await group(page, 'analysis.dynamics');
    const to = row(page, 'dynamic.fill');
    await to.click();
    const flows = setup(page).getByRole('table', { name: 'What sets each flow' });
    await flows.getByRole('button', { name: 'Put a valve on it' }).click();
    // On the way to the product, whose tag's place is the valve's own product's now.
    const valve = page.getByRole('dialog', { name: /^valve1/ });
    await valve.waitFor();
    await untilText(page, 'the tag', (t) => t.includes('[diagram.stream.valve1_out]\nat = [60, 24]\n'));
    await page.locator('.node[data-id="unit:valve1"]').waitFor();
    assert.ok(!(await textOf(page)).includes('[diagram.stream.oil]'));
    const field = (l: ReturnType<Page['locator']>, name: string) => l.getByRole('textbox', { name, exact: true });
    // What it still lacked was said on a line of its own: that goes, and the form stays where it is.
    const [was, lacked] = [await valve.boundingBox(), valve.getByText('Needed before it solves')];
    assert.ok(was && (await lacked.count()));
    await give(field(valve, 'Outlet pressure'), '4 bar');
    await lacked.first().waitFor({ state: 'detached' });
    const then = await valve.boundingBox();
    assert.deepEqual([then?.x, then?.y], [was.x, was.y]);
    assert.ok(then && then.height < was.height);
    await valve.getByRole('button', { name: /^Sets its flow in a dynamic run/ }).click();
    await give(field(valve, 'Opening'), '0.5');
    await untilText(page, 'its settings', (t) => t.includes('outlet_P = "4 bar"\nopening = 0.5\n'));
    await to.click();
    await flows.getByText('valve1’s opening').waitFor();
    assert.match(await said(page).innerText(), /^Not run yet/);
    // From the vessel's own start, which it hasn't: nor have the valves a steady flow to be sized by.
    await at(setup(page), 'from').selectOption('start');
    await setup(page).getByText('drum has no start of its own.').waitFor();
    await untilText(page, 'from', (t) => t.includes('from = "start"'));
    await to.getByLabel('Not finished').waitFor();
    assert.match(await said(page).innerText(), /^Can’t run yet: drum has no start of its own$/);
    await shot(page, 'run_own_start');
    await setup(page).getByRole('button', { name: 'Give drum its start' }).click();
    const drum = page.getByRole('dialog', { name: /^drum/ });
    await page.waitForFunction(() => document.activeElement?.closest('[data-at="start.T"]'));
    await give(field(drum, 'Starting temperature'), '300 K');
    await drum.getByRole('combobox', { name: 'Filled by' }).selectOption({ label: 'Starting pressure' });
    await give(field(drum, 'Starting pressure'), '8 bar');
    // Its fractions faster than reflux writes them: the second typed with the first on
    // its way, and the third with the second, and none is lost for it.
    const fraction = (of: string, x: string) =>
      give(drum.getByRole('textbox', { name: `${of}'s fraction at the start` }), x);
    const started = (x: string) => (t: string) =>
      t.includes(`start = { T = "300 K", P = "8 bar", mole_fractions = { ${x} } }`);
    await untilText(page, 'its pressure', (t) => t.includes('P = "8 bar"'));
    answers.hold();
    await fraction('methane', '0.5');
    await page.waitForTimeout(300);
    await fraction('n-butane', '0.3');
    answers.release();
    await untilText(page, 'both', started('methane = 0.5, n-butane = 0.3, n-hexane = ""'));
    await fraction('n-hexane', '0.2');
    await untilText(page, 'its start', started('methane = 0.5, n-butane = 0.3, n-hexane = 0.2'));
    // One alone can't be changed: it's kept in the form till another makes them 1 again.
    await fraction('methane', '0.4');
    await drum.getByRole('alert').filter({ hasText: 'They sum to 0.9, not 1.' }).waitFor();
    await fraction('n-butane', '0.4');
    await untilText(page, 'both changed', started('methane = 0.4, n-butane = 0.4, n-hexane = 0.2'));
    for (const [v, kv] of [
      ['gas_valve', '12 m3/h'],
      ['valve1', '1 m3/h'],
    ] as const) {
      await to.click();
      await setup(page)
        .getByRole('button', { name: `Give ${v} its Kv` })
        .click();
      const form = page.getByRole('dialog', { name: new RegExp(`^${v}`) });
      await page.waitForFunction(() => document.activeElement?.closest('[data-at="Kv"]'));
      await give(field(form, 'Size, Kv'), kv);
      await untilText(page, `${v}'s size`, (t) => t.includes(`Kv = "${kv}"`));
    }
    await to.click();
    await to.getByLabel('Not finished').waitFor({ state: 'detached' });
    await run(page).click();
    await page.getByRole('slider').waitFor({ timeout: 60_000 });
    // Its table is the command's, and its plots a picture.
    const now = await textOf(page);
    const file = join(work, 'fill_command.toml');
    writeFileSync(file, now);
    execFileSync(serviceExe(), ['dynamic', file, '--csv', join(work, 'fill_command.csv')]);
    const files = [join(work, 'fill.csv'), join(work, 'fill.svg')] as const;
    for (const [k, name] of ['Export CSV…', 'Export SVG…'].entries()) {
      await page.evaluate(
        (f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]),
        files[k] ?? '',
      );
      await page.locator('.run').getByRole('button', { name }).click();
      const deadline = Date.now() + 10_000;
      while (!existsSync(files[k] ?? '') && Date.now() < deadline) await page.waitForTimeout(50);
      await page.waitForTimeout(200);
    }
    assert.equal(readFileSync(files[0], 'utf8'), readFileSync(join(work, 'fill_command.csv'), 'utf8'));
    const svg = readFileSync(files[1], 'utf8');
    assert.match(svg, /^<\?xml [^>]*>\s*<svg [^>]*xmlns="http:\/\/www\.w3\.org\/2000\/svg"/);
    assert.match(svg, /<\/svg>\s*$/);
    for (const label of ['drum.P', 'drum.level', 'gas.F']) assert.ok(svg.includes(label), label);
    noErrors(page);
    await page.context().close();
  });
});

describe('documents', () => {
  it('splits a document beside itself and moves one to a window of its own, its unsaved text with it', async () => {
    const page = await open(reference);
    await press(page, 'Control+\\');
    let s = await state(page);
    assert.equal(s.area.groups.length, 2);
    await page
      .getByRole('textbox', { name: /the text/ })
      .nth(1)
      .waitFor({ state: 'attached' });
    assert.equal(await page.getByRole('textbox', { name: /the text/ }).count(), 2);
    const area = editor(page);
    await clickText(page);
    await area.press('Control+End');
    await area.pressSequentially('# moving\n');
    const popup = page.waitForEvent('popup');
    await page.getByRole('button', { name: 'Move to new window' }).first().click();
    const other = await popup;
    await other.waitForFunction(() => {
      const a = (window as unknown as { __reflux?: Probe }).__reflux;
      return !!a && a.serviceState === 'ready' && a.docs.length === 1;
    });
    const moved = await state(other);
    assert.match(moved.docs[0]?.text ?? '', /# moving\n$/);
    assert.notEqual(moved.docs[0]?.text, moved.docs[0]?.saved, 'still unsaved there');
    s = await until(page, 'the document gone', (x) => x.docs.length === 0);
    assert.equal(s.area.groups[0]?.tabs[0]?.kind, 'start');
    noErrors(page);
    await page.context().close();
  });

  it('keeps the settings and panes between sessions, shared by windows', async () => {
    const page = await open(reference);
    await section(page, 'units');
    await page.getByRole('button', { name: 'Field', exact: true }).click();
    await until(page, 'the set', (x) => x.settings.units === 'field' && x.serviceState === 'ready');
    const grip = page.getByRole('separator', { name: "The tree's width" });
    await grip.focus();
    await press(page, 'ArrowRight');
    await press(page, 'ArrowRight');
    await page.reload();
    await until(page, 'the service', (x) => x.serviceState === 'ready');
    const s = await state(page);
    assert.equal(s.settings.units, 'field');
    assert.equal((s.settings as unknown as { panes: { tree: number } }).panes.tree, 248);
    noErrors(page);
    await page.context().close();
  });
});

describe('results', () => {
  /** The command line's own answer: the sidecar is reflux itself. */
  const command = (args: string[]) => execFileSync(serviceExe(), args, { encoding: 'utf8' });
  /** A run's CSV as `reflux … --csv` writes it, for the text given. */
  const commandCsv = (name: string, text: string, args: (file: string, csv: string) => string[]) => {
    const file = join(work, name);
    const csv = join(work, `${name}.csv`);
    writeFileSync(file, text);
    command(args(file, csv));
    return readFileSync(csv, 'utf8');
  };
  /** Rows of cells from tab-separated text, as the clipboard holds them. */
  const cellsOf = (text: string, sep: string) =>
    text
      .replace(/\r?\n$/, '')
      .split(/\r?\n/)
      .map((l) => l.split(sep));
  const clipboard = (page: Page) => page.evaluate(() => navigator.clipboard.readText());
  /** Opens a file whose tree has no units (a fit file) and waits for one of its rows. */
  async function openFile(path: string, id: string): Promise<Page> {
    const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
    await ctx.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: url });
    const page = await ctx.newPage();
    const errors: string[] = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    page.on('console', (m) => {
      if (m.type() === 'error') errors.push(m.text());
    });
    (page as unknown as { errors: string[] }).errors = errors;
    await page.goto(`${url}?open=${encodeURIComponent(path)}`);
    await until(page, 'the service', (s) => s.serviceState === 'ready');
    await opened(page, path);
    // A run's row is under its group: open the group first.
    const group = { study: 'analysis.studies', optimize: 'analysis.optimisations', fit: 'analysis.fits' }[
      id.split('.')[0] ?? ''
    ];
    if (group) {
      // Once it has rows: before the outline it has none, and no state open or closed.
      const g = page.locator(`[role=treeitem][data-id="${group}"][aria-expanded]`);
      await g.waitFor();
      if ((await g.getAttribute('aria-expanded')) === 'false') await g.locator('.chev').click();
    }
    await row(page, id).waitFor();
    return page;
  }
  /** The solve shown is of the text as it is now. */
  const solvedNow = (page: Page) =>
    page.evaluate(() => {
      const a = (
        window as unknown as {
          __reflux: { solved: { version: number; status: string } | null; docs: { version: number }[] };
        }
      ).__reflux;
      return !!a.solved && a.solved.status === 'solved' && a.solved.version === a.docs[0]?.version;
    });

  it('solves at each edit, shows the groups and streams chosen, and copies what reflux solve --csv writes (criterion 7)', async () => {
    const page = await openFile(reference, 'unit.mixer');
    await coloured(page);
    const text = (await state(page)).docs[0]?.text ?? '';
    // Two edits at once: the first one's solve is stopped for the second's.
    const edited = text.replace('outlet_T = "230 K"', 'outlet_T = "240 K"');
    await replaceText(page, text.replace('outlet_T = "230 K"', 'outlet_T = "235 K"'));
    await replaceText(page, edited);
    const end = Date.now() + 30_000;
    while (!(await solvedNow(page))) {
      if (Date.now() > end) assert.fail('Auto-solve never solved the text as it is');
      await page.waitForTimeout(50);
    }
    const table = page.locator('.results table');
    // The feed as given, the cooler's outlet the second edit's.
    const t = (await table.locator('tbody tr').nth(0).innerText()).split('\t');
    assert.deepEqual([t[0], t[1], t[2], t[4]], ['T', 'K', '300.00', '240.00']);
    // A group: its rows under its heading, a phase's absent in a stream with none.
    await page.getByRole('button', { name: 'Vapour', exact: true }).click();
    const rows = await table.locator('tbody tr').allInnerTexts();
    assert.ok(rows.includes('VAPOUR'), 'its heading, in capitals');
    const fraction = rows.find((r) => r.startsWith('fraction'))?.split('\t') ?? [];
    assert.equal(fraction.length, 13, 'name, unit, eleven streams');
    assert.ok(fraction.includes('—'), 'a stream with no vapour');
    // The groups are kept between sessions.
    assert.match(
      (await page.evaluate(() => localStorage.getItem('reflux.settings'))) ?? '',
      /"streamGroups":\["streams","vapour"\]/,
    );
    // Streams chosen: the feed left out.
    await page.getByRole('button', { name: /^Streams: all/ }).click();
    await page.getByRole('group', { name: 'Streams shown' }).getByLabel('feed', { exact: true }).uncheck();
    assert.equal(await table.locator('thead th.num').count(), 10);
    // Copy: the CSV's cells for the streams shown, each the report's own text.
    const want = commandCsv('reference_240.toml', edited, (f, c) => ['solve', f, '--csv', c]);
    await page.getByRole('button', { name: 'Copy', exact: true }).click();
    const cells = cellsOf(await clipboard(page), '\t');
    const csv = cellsOf(want, ',');
    assert.deepEqual(cells, [csv[0], ...csv.slice(1).filter((r) => r[0] !== 'feed')]);
    // Export: the command's file, byte for byte.
    const exported = join(work, 'exported.csv');
    await page.evaluate((p) => {
      (window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [p];
    }, exported);
    await page.getByRole('button', { name: 'Export CSV…' }).click();
    const deadline = Date.now() + 10_000;
    const written = () => (existsSync(exported) ? readFileSync(exported, 'utf8') : '');
    while (written().length < want.length && Date.now() < deadline) await page.waitForTimeout(50);
    assert.equal(readFileSync(exported, 'utf8'), want);
    // Convergence: the recycle's block, its tear by name, pass by pass.
    await page.getByRole('tab', { name: 'Convergence' }).click();
    const passes = page.locator('.results table').first();
    const head = (await passes.locator('thead tr').innerText()).split('\t');
    assert.equal(head[0], 'Pass');
    assert.equal(head.at(-1), 'Largest');
    assert.ok(head.length >= 3, 'a tear named');
    assert.ok((await passes.locator('tbody tr').count()) >= 2);
    await shot(page, 'convergence');
    noErrors(page);
    await page.context().close();
  });

  it('runs a study from its row, each point in the session’s units, its CSV the command’s', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'methanol_study.toml');
    const page = await openFile(path, 'study.temperature');
    await row(page, 'study.temperature').click();
    assert.equal(await page.getByRole('tab', { name: 'Study temperature' }).getAttribute('aria-selected'), 'true');
    assert.match(await page.locator('.run .status').innerText(), /Not run yet/);
    await page.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await page
      .locator('.run .status')
      .filter({ hasText: /points:/ })
      .waitFor({ timeout: 60_000 });
    const status = await page.locator('.run .status').innerText();
    assert.match(status, /^\S*\s*\d+ points: \d+ solved/);
    const points = page.getByRole('table', { name: 'points' });
    assert.ok((await points.locator('tbody tr').count()) > 1);
    await page.getByRole('button', { name: 'Copy', exact: true }).click();
    const want =
      command(['study', path, 'temperature', '--csv', join(work, 'study.csv')]) &&
      readFileSync(join(work, 'study.csv'), 'utf8');
    assert.deepEqual(cellsOf(await clipboard(page), '\t'), cellsOf(want, ','));
    // An edit makes it stale: greyed and said, never hidden.
    await page.getByRole('tab', { name: 'methanol_study.toml' }).click();
    await clickText(page);
    await press(page, 'Control+End');
    await page.keyboard.insertText('\n# an edit\n');
    await page.getByRole('tab', { name: 'Study temperature' }).click();
    await page.locator('.run .status').filter({ hasText: 'stale' }).waitFor();
    assert.ok((await points.locator('tbody tr').count()) > 1, 'still shown');
    // The edit's Auto-solve, done before the screen, so it's one screen.
    await until(page, 'the auto-solve', (s) => s.solved !== null && s.run === null);
    await shot(page, 'study');
    noErrors(page);
    await page.context().close();
  });

  it('runs an optimisation and a fit, each with its tables', async () => {
    const page = await openFile(join(repo, 'testdata', 'flowsheets', 'series.toml'), 'optimize.best');
    await row(page, 'optimize.best').click();
    await page.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await page
      .locator('.run .status')
      .filter({ hasText: /^\S*\s*Optimal after/ })
      .waitFor({ timeout: 60_000 });
    for (const t of ['inputs', 'objective', 'iterations'])
      assert.equal(await page.getByRole('table', { name: t }).count(), 1, t);
    await shot(page, 'optimisation');
    await row(page, 'optimize.impossible').click();
    await page.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await page
      .locator('.run .status')
      .filter({ hasText: /Failed/ })
      .waitFor({ timeout: 60_000 });
    noErrors(page);
    await page.context().close();

    const fit = await openFile(join(repo, 'testdata', 'm8_fit', 'ethane_propane.toml'), 'fit.kij');
    await row(fit, 'fit.kij').click();
    await fit.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await fit
      .locator('.run .status')
      .filter({ hasText: /Fitted on \d+ measurements/ })
      .waitFor({ timeout: 60_000 });
    const params = await fit.getByRole('table', { name: 'parameters' }).locator('tbody tr').allInnerTexts();
    assert.deepEqual(
      params.map((r) => r.split('\t')[0]),
      ['start', 'value', 'standard error', 'lower', 'upper'],
    );
    assert.match(await fit.locator('.section pre').innerText(), /kij/);
    await shot(fit, 'fit');
    noErrors(fit);
    await fit.context().close();
  });

  it('gives water at a state from Tools › Steam table, IAPWS-95 or IF97', async () => {
    const page = await open(reference);
    await page.getByRole('button', { name: 'Tools', exact: true }).click();
    await page.getByRole('menuitem', { name: /^Steam table/ }).click();
    await page.getByRole('button', { name: 'Calculate' }).click();
    const t = page.getByRole('table', { name: "Water's state" });
    await t.waitFor();
    const rows = await t.locator('tr').allInnerTexts();
    assert.deepEqual(rows[0]?.split('\t'), ['Temperature', '723.15', 'K']);
    assert.deepEqual(rows[1]?.split('\t'), ['Pressure', '4.0000×10⁶', 'Pa']);
    await shot(page, 'steam_table');
    // IF97 is another formulation: the same state, another few digits.
    await page.getByLabel('IF97').check();
    await page.getByRole('button', { name: 'Calculate' }).click();
    await page.getByText('IF97', { exact: false }).last().waitFor();
    // A refusal is said, from the command.
    await page.getByRole('textbox', { name: 'Value 1' }).fill('450 bar');
    await page.getByRole('button', { name: 'Calculate' }).click();
    assert.match(await page.locator('.bad[role=alert]').innerText(), /T=450 bar/);
    noErrors(page);
    await page.context().close();
  });
});

describe('plots', () => {
  const command = (args: string[]) => execFileSync(serviceExe(), args, { encoding: 'utf8' });
  /** A command's --json report, parsed. */
  const report = (name: string, args: (json: string) => string[]) => {
    const json = join(work, `${name}.json`);
    command(args(json));
    return JSON.parse(readFileSync(json, 'utf8')) as Record<string, unknown>;
  };
  /** CSV rows, a quoted cell's commas and quotes kept: plotCsv's own quoting. */
  const csvOf = (text: string): string[][] =>
    text
      .replace(/\n$/, '')
      .split('\n')
      .map((line) => {
        const cells: string[] = [];
        let cell = '';
        let quoted = false;
        for (let i = 0; i < line.length; i++) {
          const c = line[i];
          if (quoted && c === '"' && line[i + 1] === '"') {
            cell += '"';
            i++;
          } else if (c === '"') quoted = !quoted;
          else if (c === ',' && !quoted) {
            cells.push(cell);
            cell = '';
          } else cell += c;
        }
        cells.push(cell);
        return cells;
      });
  /** A plot document's export, through the save dialog, once it's written whole. */
  async function exported(page: Page, kind: 'SVG' | 'PNG' | 'CSV', name: string): Promise<Buffer> {
    const file = join(work, name);
    await page.evaluate((p) => {
      (window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [p];
    }, file);
    await page
      .locator('.plotdoc')
      .getByRole('button', { name: `Export ${kind}…` })
      .click();
    const end = Date.now() + 10_000;
    let last = -1;
    for (;;) {
      const size = existsSync(file) ? readFileSync(file).length : -1;
      if (size > 0 && size === last) return readFileSync(file);
      if (Date.now() > end) assert.fail(`${name} was never written`);
      last = size;
      await page.waitForTimeout(100);
    }
  }
  /** The rows of one series, or a mark, from a plot's CSV, as numbers. */
  const rowsOf = (csv: string[][], series: string) =>
    csv.filter((r) => r[0] === series).map((r) => [Number(r[1]), Number(r[2])]);
  const plotRow = (page: Page, name: string | RegExp) =>
    page.getByRole('list', { name: 'Plots' }).getByRole('button', { name, exact: true });
  /** A plot added from New plot…, of the thing named; the list has none until then. */
  async function addPlot(page: Page, kind: string, of: string) {
    await page.getByRole('tab', { name: /^Plots/ }).click();
    await page.getByRole('button', { name: 'New plot…' }).click();
    const dialog = page.getByRole('dialog', { name: 'New plot' });
    await dialog.getByRole('radio', { name: new RegExp(`^${kind}`) }).click();
    await dialog.getByRole('combobox').first().selectOption(of);
    await dialog.getByRole('button', { name: 'Add plot' }).click();
    await dialog.waitFor({ state: 'detached' });
  }
  async function solve(page: Page) {
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved', 60_000);
  }

  it('plots an envelope and a binary diagram as reflux traces them, and exports them (criterion 8)', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'lkp_gas.toml');
    const page = await open(path);
    await page.getByRole('tab', { name: /^Plots/ }).click();
    await page.locator('.results').getByText('No plots yet.').waitFor();
    await addPlot(page, 'Phase envelope', 'gas');
    // Traced when shown, on the stream chosen.
    const status = page.locator('.plotdoc [role=status]');
    await status.filter({ hasText: /critical point/ }).waitFor({ timeout: 60_000 });
    assert.equal(await page.locator('.plotdoc select').first().inputValue(), 'gas');
    const env = report('envelope', (j) => ['envelope', path, '--stream', 'gas', '--json', j]);
    const csv = csvOf((await exported(page, 'CSV', 'envelope.csv')).toString('utf8'));
    assert.deepEqual(csv[0], ['series', 'T [K]', 'P [Pa]']);
    // Every point the command traced, each on one side but a critical point
    // on both, every digit; nothing else.
    const points = (env.points as { t: number; p: number }[]).map((q) => [q.t, q.p]);
    const criticals = ((env.criticals ?? []) as { t: number; p: number }[]).map((q) => [q.t, q.p]);
    const sides = [...rowsOf(csv, 'dew points'), ...rowsOf(csv, 'bubble points')];
    assert.equal(sides.length, points.length + 2 * criticals.length);
    const key = (p: number[]) => p.join(' ');
    const want = new Set([...points, ...criticals].map(key));
    assert.deepEqual(new Set(sides.map(key)), want);
    assert.deepEqual(rowsOf(csv, 'critical point'), criticals);
    assert.ok(criticals.length >= 1, 'a natural gas has its critical point');
    const bar = env.cricondenbar as { t: number; p: number };
    assert.deepEqual(rowsOf(csv, 'cricondenbar'), [[bar.t, bar.p]]);
    // SVG and PNG: the picture, standalone, at twice its size in pixels.
    const svg = (await exported(page, 'SVG', 'envelope.svg')).toString('utf8');
    assert.match(svg, /^<\?xml/);
    assert.match(svg, /<path [^>]*d="M/);
    assert.ok(!svg.includes('class='), 'styles inlined');
    const png = PNG.sync.read(await exported(page, 'PNG', 'envelope.png'));
    const box = await page.locator('.plotdoc figure svg[role=img]').boundingBox();
    assert.equal(png.width, Math.round((box?.width ?? 0) * 2));
    // The crosshair reads a point; a drag zooms; a double-click sees it whole.
    const read = page.locator('.plotdoc figcaption');
    assert.equal(await read.innerText(), 'Drag to zoom');
    const b = box ?? { x: 0, y: 0, width: 0, height: 0 };
    // A point halfway along the first curve, where the page draws it.
    const on = await page.evaluate(() => {
      const path = document.querySelector('.plotdoc figure path.cv') as SVGPathElement;
      const q = path.getPointAtLength(path.getTotalLength() / 2);
      const m = path.getScreenCTM();
      return m ? { x: q.x * m.a + m.e, y: q.y * m.d + m.f } : { x: 0, y: 0 };
    });
    await page.mouse.move(b.x + b.width / 2, b.y + b.height / 2);
    await page.mouse.move(on.x, on.y, { steps: 20 });
    // Near a point: its series and both its values with their units.
    await read.filter({ hasText: / · T [\d.]+ K · P / }).waitFor();
    // A whole one isn't said to have ended anywhere.
    assert.doesNotMatch(await status.innerText(), /ended/);
    await shot(page, 'envelope');
    // (The screen's mouse is parked: back onto the chart to drag.)
    await page.mouse.move(b.x + b.width * 0.3, b.y + b.height * 0.6);
    await page.mouse.down();
    await page.mouse.move(b.x + b.width * 0.6, b.y + b.height * 0.3, { steps: 5 });
    await page.mouse.up();
    await page.mouse.move(0, 0);
    await read.filter({ hasText: /^Zoomed/ }).waitFor();
    await page.mouse.dblclick(b.x + b.width / 2, b.y + b.height / 2);
    await page.mouse.move(0, 0);
    await read.filter({ hasText: /^Drag to zoom$/ }).waitFor();
    noErrors(page);
    await page.context().close();

    // A binary diagram: acetone–methanol's T–x–y at 1 atm and its azeotrope.
    const nrtl = join(repo, 'testdata', 'flowsheets', 'mhv2_nrtl.toml');
    const bin = await open(nrtl);
    await addPlot(bin, 'Binary diagram', 'acetone');
    await bin
      .locator('.plotdoc [role=status]')
      .filter({ hasText: /azeotrope/ })
      .waitFor({ timeout: 60_000 });
    const diagram = report('binary', (j) => [
      'envelope',
      nrtl,
      '--binary',
      'acetone',
      'methanol',
      '--at',
      '1 atm',
      '--json',
      j,
    ]);
    const bcsv = csvOf((await exported(bin, 'CSV', 'binary.csv')).toString('utf8'));
    assert.deepEqual(bcsv[0], ['series', 'x, y of acetone', 'T [K]']);
    const branches = diagram.branches as { from: string; points: { x: number; y: number; t: number }[] }[];
    const two = branches.length > 1;
    for (const br of branches) {
      const from = two ? ` from ${br.from}` : '';
      assert.deepEqual(
        rowsOf(bcsv, `bubble${from}`),
        br.points.map((p) => [p.x, p.t]),
      );
      assert.deepEqual(
        rowsOf(bcsv, `dew${from}`),
        br.points.map((p) => [p.y, p.t]),
      );
    }
    const az = diagram.azeotropes as { x: number; t: number }[];
    assert.equal(az.length, 1);
    assert.deepEqual(rowsOf(bcsv, 'minimum-boiling azeotrope'), [[az[0]?.x, az[0]?.t]]);
    await shot(bin, 'binary');
    noErrors(bin);
    await bin.context().close();
  });

  it("exports a plot in Light whatever the theme shown, unless the theme's is asked for (M15's D13)", async () => {
    const page = await open(join(repo, 'testdata', 'flowsheets', 'lkp_gas.toml'));
    await addPlot(page, 'Phase envelope', 'gas');
    await page
      .locator('.plotdoc [role=status]')
      .filter({ hasText: /critical point/ })
      .waitFor({ timeout: 60_000 });
    await chooseTheme(page, 'dark');
    await page.getByRole('tab', { name: /^Phase envelope/ }).click();
    const ground = (svg: string) => /<rect width="100%" height="100%" fill="([^"]+)"/.exec(svg)?.[1];
    // SVG's own black, on what has no colour of ours, aside.
    const inks = (svg: string) =>
      new Set([...svg.matchAll(/(?:fill|stroke):(rgb\((?!0, 0, 0)[^)]*\))/g)].map((m) => m[1]));
    const light = (await exported(page, 'SVG', 'light.svg')).toString('utf8');
    assert.equal(ground(light), '#ffffff');
    assert.ok(inks(light).has('rgb(22, 24, 27)'), `Light's text: ${[...inks(light)].join(' ')}`);
    assert.ok(!light.includes('data-theme'), 'the theme it wore stays behind');
    const corner = PNG.sync.read(await exported(page, 'PNG', 'light.png')).data;
    assert.deepEqual([corner[0], corner[1], corner[2]], [255, 255, 255]);
    // What's on the screen stays dark throughout.
    const shown = page.locator('.plotdoc figure svg[role=img]');
    assert.equal(await shown.getAttribute('data-theme'), null);
    assert.equal(await page.evaluate(() => document.documentElement.dataset.theme), 'dark');

    await press(page, 'Control+,');
    await page.getByLabel('Export plots in').selectOption({ label: 'The theme shown' });
    await page.getByRole('tab', { name: /^Phase envelope/ }).click();
    const dark = (await exported(page, 'SVG', 'dark.svg')).toString('utf8');
    assert.equal(ground(dark), '#1b1d21');
    assert.ok(![...inks(dark)].some((c) => inks(light).has(c)), 'none of its colours are Light’s');
    noErrors(page);
    await page.context().close();
  });

  it('plots a PFR’s and a column’s profiles from the solve: the preview, the inspector’s link, the document', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'reformer.toml');
    const page = await open(path);
    await solve(page);
    // The preview: the selected unit's own, in the Plots tab.
    await row(page, 'unit.reformer').click();
    await page.getByRole('tab', { name: /^Plots/ }).click();
    await page.locator('.results figure[aria-label="reformer profile"] svg').waitFor();
    // The inspector's link opens it as a document.
    await pane(page).getByRole('button', { name: 'Plot: reformer profile' }).click();
    assert.equal(await page.getByRole('tab', { name: /^reformer profile/ }).getAttribute('aria-selected'), 'true');
    await page.locator('.plotdoc select').selectOption('flows');
    const solved = report('reformer', (j) => ['solve', path, '--json', j]);
    const unit = (solved.units as { name: string; profile?: { length: number; molar_flows: number[] }[] }[]).find(
      (u) => u.name === 'reformer',
    );
    const names = (solved.components as { name: string }[]).map((c) => c.name);
    const csv = csvOf((await exported(page, 'CSV', 'reformer.csv')).toString('utf8'));
    assert.deepEqual(csv[0], ['series', 'length [m]', 'molar flow [mol/s]']);
    names.forEach((n, k) =>
      assert.deepEqual(
        rowsOf(csv, n),
        (unit?.profile ?? []).map((q) => [q.length, q.molar_flows[k]]),
        n,
      ),
    );
    await shot(page, 'pfr_profile');
    noErrors(page);
    await page.context().close();

    const column = join(repo, 'testdata', 'flowsheets', 'depropanizer.toml');
    const col = await open(column);
    await solve(col);
    await addPlot(col, 'Column profile', 'column');
    await col.locator('.plotdoc select').selectOption('x');
    const solvedCol = report('depropanizer', (j) => ['solve', column, '--json', j]);
    const c = (solvedCol.units as { name: string; column?: { stages: { x: number[] }[] } }[]).find(
      (u) => u.name === 'column',
    );
    const xcsv = csvOf((await exported(col, 'CSV', 'column.csv')).toString('utf8'));
    assert.deepEqual(xcsv[0], ['series', 'liquid mole fraction', 'stage']);
    (solvedCol.components as { name: string }[]).forEach((n, k) =>
      assert.deepEqual(
        rowsOf(xcsv, n.name),
        (c?.column?.stages ?? []).map((s, i) => [s.x[k], i + 1]),
        n.name,
      ),
    );
    // An edit makes it stale: greyed and said, never hidden.
    await col.getByRole('tab', { name: 'depropanizer.toml' }).click();
    await clickText(col);
    await press(col, 'Control+End');
    await col.keyboard.insertText('\n# an edit\n');
    await col.getByRole('tab', { name: /^column profile/ }).click();
    await col.locator('.plotdoc [role=status]').filter({ hasText: 'stale' }).waitFor();
    assert.equal(await col.locator('.plotdoc figure.stale').count(), 1);
    noErrors(col);
    await col.context().close();
  });

  it('plots an extractor stage by stage, the component its solvent takes best first', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'extraction.toml');
    const page = await open(path, '', 'diagram');
    await solve(page);
    await row(page, 'unit.washer').click();
    await page.getByRole('tab', { name: /^Plots/ }).click();
    await page.locator('.results figure[aria-label="washer profile"] svg').waitFor();
    // The preview has no room for the axis's whole name.
    const named = await page.locator('.results figure[aria-label="washer profile"] .al').allTextContents();
    assert.deepEqual(
      named.map((n) => n.trim()),
      ['benzene / mole fraction', 'stage'],
    );
    await pane(page).getByRole('button', { name: 'Plot: washer profile' }).click();
    const shows = page.locator('.plotdoc select');
    assert.equal(await shows.inputValue(), 'of benzene');
    interface Stage {
      x: number[];
      y: number[];
      raffinate: number;
      extract: number;
    }
    const solved = report('extraction', (j) => ['solve', path, '--json', j]);
    const unit = (solved.units as { name: string; extractor?: { stages: Stage[] } }[]).find((u) => u.name === 'washer');
    const stages = unit?.extractor?.stages ?? [];
    assert.equal(stages.length, 5);
    const drawn = async (name: string, y: string, raffinate: (s: Stage) => number, extract: (s: Stage) => number) => {
      const csv = csvOf((await exported(page, 'CSV', name)).toString('utf8'));
      assert.deepEqual(csv[0], ['series', 'stage, from the feed’s end', y]);
      assert.deepEqual(
        rowsOf(csv, 'raffinate'),
        stages.map((s, i) => [i + 1, raffinate(s)]),
      );
      assert.deepEqual(
        rowsOf(csv, 'extract'),
        stages.map((s, i) => [i + 1, extract(s)]),
      );
    };
    const at = (solved.components as { name: string }[]).findIndex((c) => c.name === 'benzene');
    await drawn(
      'benzene.csv',
      'benzene / mole fraction',
      (s) => s.x[at] as number,
      (s) => s.y[at] as number,
    );
    // A dot for each stage of each liquid, and the stages counted in whole numbers.
    assert.equal(await page.locator('.plotdoc circle.dot').count(), 10);
    await shot(page, 'extractor_profile');
    await shows.selectOption('flows');
    await drawn(
      'flows.csv',
      'flow [mol/s]',
      (s) => s.raffinate,
      (s) => s.extract,
    );
    noErrors(page);
    await page.context().close();
  });

  it('plots a study’s output against its input, each point the study’s', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'methanol_study.toml');
    const page = await open(path);
    await addPlot(page, 'Study', 'temperature');
    // In the list from then on, and in the tree, till it's taken off it.
    await plotRow(page, 'Study temperature plot').waitFor();
    assert.match(await row(page, 'analysis.plots').innerText(), /Plots\s+1/);
    await page.getByRole('button', { name: 'New plot…' }).click();
    await page
      .getByRole('dialog', { name: 'New plot' })
      .getByRole('radio', { name: /^Phase envelope/ })
      .click();
    await shot(page, 'new_plot');
    await page.getByRole('dialog', { name: 'New plot' }).getByRole('button', { name: 'Add plot' }).click();
    await plotRow(page, 'Phase envelope of syngas').waitFor();
    await page.reload();
    await until(page, 'the service', (x) => x.serviceState === 'ready');
    await page.getByRole('tab', { name: /^Plots/ }).click();
    await plotRow(page, 'Phase envelope of syngas').waitFor();
    await page.getByRole('button', { name: 'Remove Phase envelope of syngas' }).click();
    await plotRow(page, 'Phase envelope of syngas').waitFor({ state: 'detached' });
    await plotRow(page, 'Study temperature plot').click();
    await page.locator('.plotdoc').getByRole('button', { name: 'Run', exact: true }).click();
    await page
      .locator('.plotdoc [role=status]')
      .filter({ hasText: /points:/ })
      .waitFor({ timeout: 60_000 });
    command(['study', path, 'temperature', '--csv', join(work, 'study.csv')]);
    const study = csvOf(readFileSync(join(work, 'study.csv'), 'utf8'));
    const csv = csvOf((await exported(page, 'CSV', 'study_plot.csv')).toString('utf8'));
    // The input against the output chosen, by name: the command's CSV has
    // its point first, then the input; a point with no value left out.
    const head = study[0] ?? [];
    const bare = (h: string | undefined) => (h ?? '').split(' [')[0];
    assert.equal(bare(csv[0]?.[1]), bare(head[1]));
    const yk = head.findIndex((h) => bare(h) === bare(csv[0]?.[2]));
    assert.ok(yk > 1, 'the output plotted is a column of the study');
    const want = study
      .slice(1)
      .map((r) => [Number(r[1]), Number(r[yk])])
      .filter((p) => p.every(Number.isFinite))
      .sort((a, b) => (a[0] ?? 0) - (b[0] ?? 0));
    const got = csv
      .slice(1)
      .map((r) => [Number(r[1]), Number(r[2])])
      .sort((a, b) => (a[0] ?? 0) - (b[0] ?? 0));
    assert.ok(got.length >= 2);
    assert.deepEqual(got, want);
    noErrors(page);
    await page.context().close();
  });
});

// D19 through the application (step 15): ui/parity.json pairs each action
// with its twin on the command line, and service/parity_test.v holds the
// service's answer to the command's, byte for byte, on its files. Here the
// application takes each action from its own controls, on whatever file a
// test has open, and the bridge records what it sends: a run is the table's
// request, the same fields, so the service answers it as parity_test.v holds;
// an edit is the table's operations, the same fields, applied by the service
// as the table's are.
describe('the start page (M15)', () => {
  const flowsheets = join(repo, 'testdata', 'flowsheets');
  const shipped = join(repo, 'examples');
  const index = JSON.parse(readFileSync(join(shipped, 'index.json'), 'utf8')) as {
    file: string;
    title: string;
    level: string;
    about: string;
  }[];
  const cells = (page: Page) => page.locator('.drawings .cell');
  const cellOf = (page: Page, title: string) => cells(page).filter({ has: page.getByText(title, { exact: true }) });
  /** What opens an example, its cell but for the lesson under it. */
  const openerOf = (page: Page, title: string) => cellOf(page, title).locator('.opens');
  const words = async (l: ReturnType<Page['locator']>) => (await l.innerText()).replace(/\s+/g, ' ').trim();
  /** A document once its own solve is done: the last solve said may be another's. */
  async function solvedNow(page: Page, name: string) {
    await page.waitForFunction(
      (n) => {
        const a = (
          window as unknown as {
            __reflux: { busy: boolean; docs: { name: string; solve: { status: string } | null }[] };
          }
        ).__reflux;
        return !a.busy && a.docs.find((d) => d.name === n)?.solve?.status === 'solved';
      },
      name,
      { timeout: 60_000 },
    );
    const d = (await state(page)).docs.find((x) => x.name === name);
    assert.ok(d, `${name} is open`);
    return d;
  }
  const recentPage = async (page: Page) => {
    await page.getByRole('button', { name: 'File' }).click();
    await page.getByRole('menuitem', { name: /^Start page/ }).click();
  };

  it('offers the examples the first time, each opened as a copy (criteria 5 and 7)', async () => {
    const page = await open(undefined, '');
    await page.getByRole('heading', { name: 'Start from an example' }).waitFor();
    assert.equal(await cells(page).count(), 6, 'two whole rows of three');
    await allDrawn(page);
    // The page is painted before its drawings are begun, so they can't hold the window back.
    await page.addInitScript(() => {
      new MutationObserver((_, o) => {
        if (!document.querySelector('.drawings svg.drawing')) return;
        o.disconnect();
        const painted = performance.getEntriesByName('first-contentful-paint').length > 0;
        document.documentElement.dataset.drawn = painted ? 'after the page' : 'before the page';
      }).observe(document, { childList: true, subtree: true });
    });
    await page.reload();
    await allDrawn(page);
    assert.equal(await page.evaluate(() => document.documentElement.dataset.drawn), 'after the page');
    // The logo for the ground it's on, by its colours: Vite writes the file into the page.
    const inks = (svg: string) => [...new Set(svg.match(/#[0-9a-f]{6}\b/gi))].sort();
    const logo = async () => inks(decodeURIComponent((await page.locator('img.logo').getAttribute('src')) ?? ''));
    const inksOn = (ground: string) =>
      inks(readFileSync(join(repo, 'brand', 'logo', 'svg', `reflux-horizontal-on-${ground}.svg`), 'utf8'));
    assert.deepEqual(await logo(), inksOn('light'));
    await chooseTheme(page, 'dark');
    assert.deepEqual(await logo(), inksOn('dark'));
    assert.notDeepEqual(inksOn('dark'), inksOn('light'));
    await chooseTheme(page, 'light');
    assert.equal(
      await words(cells(page).first()),
      'drum1 feed1 gas liquid ' +
        'Your first flash drum Beginner Let the pressure off a liquid, and part of it boils away. Lesson',
    );
    // The phases it was solved in: the feed and the liquid, and the gas.
    const strokes = await cells(page)
      .first()
      .locator('path.stream')
      .evaluateAll((p) => p.map((x) => x.getAttribute('class')?.match(/vapour|liquid|both|none|unknown/)?.[0]).sort());
    assert.deepEqual(strokes, ['liquid', 'liquid', 'vapour']);

    const original = readFileSync(join(shipped, 'first-flash.toml'), 'utf8');
    await openerOf(page, 'Your first flash drum').click();
    let d = await solvedNow(page, 'first-flash.toml');
    assert.deepEqual(
      [d.path, d.text === original, d.saved === original],
      [null, true, true],
      'a copy, nothing unsaved',
    );
    assert.deepEqual((await state(page)).settings.recent, [], 'not a file yet');
    await diagram(page).waitFor();

    // Changed and saved: a new file, by the dialog; what ships is as it was.
    await press(page, 'Control+E');
    await clickText(page);
    await press(page, 'Control+End');
    await page.keyboard.type('# mine\n');
    const mine = join(work, 'mine.toml');
    await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), mine);
    await press(page, 'Control+S');
    await until(page, 'the copy saved', (s) => s.docs[0]?.path !== null && s.docs[0]?.text === s.docs[0]?.saved);
    assert.match(readFileSync(mine, 'utf8'), /# mine\n$/);
    assert.equal(readFileSync(join(shipped, 'first-flash.toml'), 'utf8'), original);
    assert.equal((await state(page)).settings.recent.length, 1);

    // Written on after its first save, the caret where it was: heard, and saved.
    await page.getByRole('textbox', { name: 'mine.toml: the text' }).waitFor({ state: 'attached' });
    await page.keyboard.type('# and more\n');
    await until(page, 'what was typed', (s) => /# mine\n# and more\n$/.test(s.docs[0]?.text ?? ''));
    await press(page, 'Control+S');
    await until(page, 'it saved', (s) => s.docs[0]?.text === s.docs[0]?.saved);
    assert.match(readFileSync(mine, 'utf8'), /# mine\n# and more\n$/);

    // The same one twice: two copies by two names, each closed with no question.
    for (const name of ['fridge.toml', 'fridge-2.toml']) {
      await page.getByRole('button', { name: 'Help' }).click();
      await page.getByRole('menuitem', { name: /^Examples/ }).click();
      await openerOf(page, 'Building a whole fridge').click();
      d = await solvedNow(page, name);
      assert.equal(d.path, null);
    }
    for (const left of [2, 1]) {
      await press(page, 'Control+W');
      await until(page, 'it closed, not asked about', (s) => s.docs.length === left);
    }
    noErrors(page);
    await page.context().close();
  });

  it('opens every example from its page, by level, and each solves (criterion 7)', async () => {
    const page = await open(undefined, '');
    await page.getByRole('button', { name: 'All examples…' }).click();
    await page.getByRole('heading', { name: 'Examples', exact: true }).waitFor();
    assert.deepEqual(await page.locator('h2').allInnerTexts(), ['Beginner', 'Intermediate', 'Advanced', 'Expert']);
    assert.equal(await cells(page).count(), index.length);
    await allDrawn(page);
    await shot(page, 'examples');

    // Its lesson under each that has one, asked of the user's browser, and nothing here opened by it.
    await page.evaluate(() => void ((window as unknown as { __refluxPages: string[] }).__refluxPages = []));
    const asked = () => page.evaluate(() => (window as unknown as { __refluxPages: string[] }).__refluxPages.splice(0));
    const { version } = JSON.parse(readFileSync(join(ui, 'package.json'), 'utf8')) as { version: string };
    for (const e of index) {
      const lesson = cellOf(page, e.title).getByRole('button', { name: `Lesson: ${e.title}`, exact: true });
      const pdf = `examples/lessons/${e.file.replace(/\.toml$/, '.pdf')}`;
      if (!existsSync(join(repo, pdf))) {
        assert.equal(await lesson.count(), 0, `${e.file} has no lesson`);
        continue;
      }
      await lesson.click();
      assert.deepEqual(await asked(), [`https://github.com/RickyKimani/reflux/blob/v${version}/${pdf}`]);
    }
    assert.equal((await state(page)).docs.length, 0, 'no example opened by it');
    // By the keyboard: the lesson is the next stop after its example.
    await openerOf(page, 'Your first flash drum').focus();
    await press(page, 'Tab');
    await press(page, 'Enter');
    assert.match((await asked())[0] ?? '', /\/first-flash\.pdf$/);
    // No browser to open it in: said, with the address to take to one.
    await page.evaluate(() => void ((window as unknown as { __refluxPages: string }).__refluxPages = 'no browser'));
    await page.getByRole('button', { name: 'Lesson: Your first flash drum', exact: true }).click();
    await until(page, 'why it did not open', (s) =>
      s.notes.some((n) => /^Couldn't open the lesson: .*no browser.*https:.*first-flash\.pdf$/.test(n.message)),
    );

    for (const e of index) {
      await page.getByRole('tab', { name: /^Examples/ }).click();
      const cell = openerOf(page, e.title);
      assert.ok((await words(cell)).endsWith(`${e.title} ${e.about}`), e.file);
      const drawn = await cell.locator('svg.drawing > g').count();
      await cell.click();
      const d = await solvedNow(page, e.file);
      assert.equal(d.text, readFileSync(join(shipped, e.file), 'utf8'), e.file);
      await page
        .locator('.canvas [role=option]')
        .nth(drawn - 1)
        .waitFor();
      assert.equal(
        await page.locator('.canvas [role=option]').count(),
        drawn,
        `${e.file}: as many blocks as its drawing`,
      );
      await press(page, 'Control+W');
      await until(page, `${e.file} closed`, (s) => s.docs.length === 0);
    }
    // Six opened at once: each waits for the solve before it, and none is forgotten.
    await page.getByRole('tab', { name: /^Examples/ }).click();
    await page.evaluate(() => {
      const all = document.querySelectorAll<HTMLElement>('.drawings .opens');
      for (const c of [...all].slice(0, 6)) c.click();
    });
    await page.waitForFunction(() => {
      type A = { docs: { solve: { status: string } | null }[] };
      const { docs } = (window as unknown as { __reflux: A }).__reflux;
      return docs.length === 6 && docs.every((d) => d.solve?.status === 'solved');
    });
    noErrors(page);
    await page.context().close();
  });

  it('draws the recent flowsheets with their phases and last results, and finds one that has gone (criterion 5)', async () => {
    const folder = join(work, 'start');
    rmSync(folder, { recursive: true, force: true });
    mkdirSync(folder, { recursive: true });
    const names = [
      'reformer.toml',
      'reference.toml',
      'depropanizer.toml',
      'methanol.toml',
      'two_columns.toml',
      'cat1.toml',
    ];
    for (const n of names) copyFileSync(join(flowsheets, n), join(folder, n));
    copyFileSync(join(repo, 'testdata', 'kinetics', 'xu_froment.toml'), join(folder, 'rates.toml'));
    writeFileSync(join(folder, 'broken.toml'), 'format = 9\n[components\n');
    const all = [...names, 'rates.toml', 'broken.toml'];
    const page = await open(undefined, '');
    for (const n of all.toReversed()) {
      await page.evaluate(
        (f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]),
        join(folder, n),
      );
      await press(page, 'Control+O');
      await until(page, n, (s) => s.docs.some((d) => d.name === n));
      if (n === 'rates.toml' || n === 'broken.toml') continue;
      await press(page, 'F5');
      await solvedNow(page, n);
    }
    // Opened long ago, by the settings, so the dates are the same every day.
    await page.evaluate(
      (then) => {
        const s = JSON.parse(localStorage['reflux.settings']) as { opened: Record<string, number> };
        for (const p of Object.keys(s.opened)) s.opened[p] = then;
        localStorage['reflux.settings'] = JSON.stringify(s);
      },
      new Date(2026, 0, 5, 12).getTime(),
    );
    /** The page once each file has been looked at, its long folders the same on every computer. */
    const looked = async () => {
      await page.waitForFunction(() => !/Reading…/.test(document.body.innerText));
      await page.locator('td.folder').evaluateAll((all) => all.forEach((x) => (x.textContent = 'C:\\flowsheets')));
    };
    await page.goto(url);
    await until(page, 'the service', (s) => s.serviceState === 'ready');
    await looked();
    await allDrawn(page);
    assert.deepEqual(await page.getByRole('heading').allInnerTexts(), ['Recent', 'Examples']);
    assert.match(
      await words(cellOf(page, 'reference.toml')),
      /^reference\.toml 2026-01-05 Peng–Robinson, 5 components, 7 units …[\\/]work[\\/]start$/,
    );
    assert.equal(await cellOf(page, 'reference.toml').getByRole('img', { name: 'Solved', exact: true }).count(), 1);
    // Its streams as the report has them, by name.
    const kinds = await cellOf(page, 'reference.toml')
      .locator('path.stream:not(.over)')
      .evaluateAll((p) => p.map((x) => x.getAttribute('class')?.match(/vapour|liquid|both|none|unknown/)?.[0]));
    const tally = (k: string) => kinds.filter((x) => x === k).length;
    assert.deepEqual([tally('vapour'), tally('liquid'), tally('both'), kinds.length], [2, 5, 4, 11]);
    // Both phases: the liquid's colour in dashes over the vapour's.
    const lines = (q: string) =>
      cellOf(page, 'reference.toml')
        .locator(q)
        .evaluateAll((all) =>
          all.map((x) => [x.getAttribute('d'), getComputedStyle(x).stroke, getComputedStyle(x).strokeDasharray]),
        );
    const [both, over] = [await lines('path.stream.both'), await lines('path.stream.over')];
    const colour = async (q: string) => (await lines(q))[0]?.[1];
    assert.deepEqual(
      both,
      both.map(([d]) => [d, both[0]?.[1], 'none']),
    );
    assert.equal(both[0]?.[1], await colour('path.stream.vapour'));
    const liquid = await colour('path.stream.liquid');
    assert.deepEqual(
      over,
      both.map(([d]) => [d, liquid, '5px, 5px']),
    );
    const older = page.getByRole('table', { name: 'Older files' }).locator('tbody tr');
    assert.deepEqual(
      (await older.allInnerTexts()).map((t) => t.replace(/\s+/g, ' ').trim().replace('C:\\flowsheets ', '')),
      [
        'methanol.toml 2026-01-05 Peng–Robinson 3 1',
        'two_columns.toml 2026-01-05 Peng–Robinson 5 3',
        'cat1.toml 2026-01-05 Peng–Robinson 6 9',
        'rates.toml 2026-01-05 No model 5 0',
        "broken.toml 2026-01-05 It doesn't read as a flowsheet.",
      ],
    );
    assert.deepEqual(
      await older.locator('td:first-child svg').evaluateAll((all) => all.map((x) => x.getAttribute('aria-label'))),
      ['Warning', 'Solved', 'Solved', 'Not solved', 'Not solved'],
    );
    await shot(page, 'start_recent');

    // Changed outside since it was solved: drawn, in plain ink, not solved.
    const reformer = join(folder, 'reformer.toml');
    writeFileSync(reformer, `${readFileSync(reformer, 'utf8')}# changed outside\n`);
    // Two gone while the window was elsewhere: seen when it comes back.
    const moved = join(work, 'moved.toml');
    copyFileSync(join(folder, 'reference.toml'), moved);
    rmSync(join(folder, 'reference.toml'));
    rmSync(join(folder, 'two_columns.toml'));
    await page.evaluate(() => window.dispatchEvent(new Event('focus')));
    await cellOf(page, 'reference.toml').getByText("This file isn't there any more.").waitFor();
    await older.filter({ hasText: "It isn't there any more." }).waitFor();
    await cellOf(page, 'reformer.toml').getByRole('img', { name: 'Not solved', exact: true }).waitFor();
    assert.equal(await cellOf(page, 'reformer.toml').locator('path.stream.unknown').count(), 2);
    await looked();
    await shot(page, 'start_gone');
    // Narrow, as in a split: the table with its gone files inside the page too.
    await page.setViewportSize({ width: 600, height: 900 });
    await page.locator('.start.narrow').waitFor();
    const right = await page.locator('.start.narrow table').evaluate((t) => t.getBoundingClientRect().right);
    assert.ok(right <= 600 - 16, `the older files end at ${right}`);
    assert.equal(await page.locator('.folder:visible').count(), 0, 'their folders on hover alone');
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.locator('.start:not(.narrow)').waitFor();

    // Taken off the list, from the table; found again, in its place with its result.
    await older.filter({ hasText: 'two_columns.toml' }).getByRole('button', { name: 'Remove from list' }).click();
    const fewer = await until(page, 'one fewer', (s) => s.settings.recent.length === 7);
    assert.ok(!fewer.settings.recent.some((p) => /two_columns\.toml$/.test(p)), 'that one');
    await page.evaluate((f) => ((window as unknown as { __refluxDialogs: string[] }).__refluxDialogs = [f]), moved);
    await cellOf(page, 'reference.toml').getByRole('button', { name: 'Find it…' }).click();
    const s = await until(page, 'it open where it is now', (x) => x.docs.some((d) => d.name === 'moved.toml'));
    assert.ok(!s.settings.recent.some((p) => /reference\.toml$/.test(p)), 'the old place forgotten');
    await opened(page, moved, 'diagram');
    await recentPage(page);
    await cellOf(page, 'moved.toml').getByRole('img', { name: 'Solved', exact: true }).waitFor();
    noErrors(page);
    await page.context().close();
  });

  it("keeps the last result of the file's own text, solved and then saved or saved and then solved", async () => {
    const file = join(work, 'kept.toml');
    copyFileSync(reference, file);
    const page = await open(file, '', 'diagram');
    type Kept = { text: string; state: string; phases: Record<string, string> };
    const kept = () =>
      page.evaluate(() => {
        const s = JSON.parse(localStorage['reflux.settings']) as { results: Record<string, Kept> };
        return Object.values(s.results)[0];
      });
    await press(page, 'F5');
    await solvedNow(page, 'kept.toml');
    const first = await kept();
    assert.equal(first?.state, 'solved');
    assert.equal(Object.keys(first.phases).length, 11, 'every stream');
    // So hot that no liquid's left and the solve fails, and not saved: the file's own result stays.
    const at = await page.getByRole('option', { name: 'unit cooler', exact: true }).locator('.hit').boundingBox();
    assert.ok(at);
    await page.mouse.click(at.x + at.width / 2, at.y + at.height / 2);
    const f = page.getByRole('dialog', { name: "cooler's settings", exact: true });
    await f.getByRole('textbox', { name: 'Outlet temperature' }).fill('330');
    await press(page, 'F5');
    await page.waitForFunction(() => {
      type A = {
        busy: boolean;
        solved: { version: number; status: string } | null;
        docs: { version: number; text: string }[];
      };
      const a = (window as unknown as { __reflux: A }).__reflux;
      const d = a.docs[0];
      return !a.busy && /outlet_T = "330 K"/.test(d?.text ?? '') && a.solved?.version === d?.version;
    });
    assert.deepEqual(await kept(), first);
    // Saved: the result is that text's now.
    await press(page, 'Control+S');
    await page.waitForFunction((was) => {
      const s = JSON.parse(localStorage['reflux.settings']) as { results: Record<string, Kept> };
      return Object.values(s.results)[0]?.text !== was;
    }, first.text);
    assert.equal((await kept())?.state, 'failed');
    await recentPage(page);
    await cellOf(page, 'kept.toml').getByRole('img', { name: 'Failed', exact: true }).waitFor();
    noErrors(page);
    await page.context().close();
  });

  it('is worked by the keyboard, each control ringed, and fits a narrow window', async () => {
    const page = await open(undefined, '');
    await allDrawn(page);
    await page.locator('.start').evaluate((s) => {
      s.setAttribute('tabindex', '-1');
      (s as HTMLElement).focus();
    });
    const reached: string[] = [];
    for (let i = 0; i < 18; i++) {
      await press(page, 'Tab');
      const at = await page.evaluate(() => {
        const a = document.activeElement as HTMLElement;
        const o = getComputedStyle(a);
        return {
          in: !!a.closest('.start'),
          text: a.innerText.replace(/\s+/g, ' ').trim(),
          ring: `${o.outlineStyle} ${o.outlineWidth}`,
        };
      });
      if (!at.in) break;
      assert.equal(at.ring, 'solid 2px', at.text);
      reached.push(at.text);
    }
    assert.deepEqual(reached.slice(0, 5), [
      'New flowsheet Ctrl+N',
      'Open… Ctrl+O',
      'Steam table',
      'Unit symbols',
      'Keyboard shortcuts',
    ]);
    assert.equal(reached.length, 18, 'six drawings, each with its lesson, and All examples… after them');
    assert.deepEqual(
      reached.slice(5, 17).map((t) => t === 'Lesson'),
      Array.from({ length: 12 }, (_, i) => i % 2 === 1),
      'a lesson after its drawing',
    );
    assert.equal(reached.at(-1), 'All examples…');
    await openerOf(page, 'Cooling hot water with cold water').focus();
    await press(page, 'Enter');
    await solvedNow(page, 'heat-exchanger.toml');
    await press(page, 'Control+W');

    // Narrow, as in a split: the rail above, one drawing across, nothing past the edge.
    await page.setViewportSize({ width: 600, height: 900 });
    await page.locator('.start.narrow').waitFor();
    const [rail, first, wide] = await page.evaluate(() => {
      const box = (q: string) => (document.querySelector(q) as HTMLElement).getBoundingClientRect();
      return [
        box('.rail').bottom,
        box('.drawings .cell'),
        (document.querySelector('.start') as HTMLElement).scrollWidth,
      ];
    });
    assert.ok(rail <= first.top, 'the rail is above the drawings');
    assert.ok(
      first.width > 500 && first.right <= 600 && wide <= 600,
      `one across, inside: ${JSON.stringify(first)}, ${wide}`,
    );
    noErrors(page);
    await page.context().close();
  });
});

describe('the start page with its scroll bar (M15)', () => {
  it('settles at sizes where four across is taller than three', async () => {
    // A browser of its own: the tests' has its scroll bars hidden. At these
    // widths four drawings fit without one and three with it (the second with the
    // bar's room kept, the first without), and a line that wraps in the narrower
    // cells is what calls for it.
    const own = await chromium.launch({
      channel: process.platform === 'win32' ? 'msedge' : 'chrome',
      ignoreDefaultArgs: ['--hide-scrollbars'],
    });
    try {
      const page = await (await own.newContext({ viewport: { width: 1562, height: 600 } })).newPage();
      await page.goto(url);
      await page.locator('.start .cell').first().waitFor();
      const sizes = [1550, 1562].flatMap((width) =>
        Array.from({ length: 13 }, (_, k) => ({ width, height: 600 + 10 * k })),
      );
      for (const size of sizes) {
        await page.setViewportSize(size);
        const changes = await page.evaluate(
          () =>
            new Promise<number>((ok) => {
              const across = () =>
                (document.querySelector('.start .drawings') as HTMLElement).style.gridTemplateColumns;
              let [changed, last, frames] = [0, across(), 0];
              const look = () => {
                if (across() !== last) changed++;
                last = across();
                if (++frames < 12) requestAnimationFrame(look);
                else ok(changed);
              };
              requestAnimationFrame(look);
            }),
        );
        assert.ok(changes <= 1, `at ${size.width} × ${size.height}: ${changes} changes in 12 frames`);
      }
    } finally {
      await own.close();
    }
  });
});

describe('the themes (M15)', () => {
  const added = ['contrast-light', 'contrast-dark', 'catppuccin-mocha', 'gruvbox-dark'];
  type Drawn = { __refluxWindowTheme?: string | null };
  const drawn = (page: Page) =>
    page.evaluate(() => ({
      theme: document.documentElement.dataset.theme,
      bar: (window as unknown as Drawn).__refluxWindowTheme,
      ground: getComputedStyle(document.body).backgroundColor,
    }));

  it('are each drawn in the main window and the diagram (criterion 6)', async () => {
    const page = await open(reference);
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved');
    await press(page, 'Control+,');
    assert.deepEqual(await page.getByLabel('Theme', { exact: true }).locator('option').allInnerTexts(), [
      'Same as the system',
      'Light',
      'Dark',
      'High contrast light',
      'High contrast dark',
      'Catppuccin Mocha',
      'Gruvbox Dark',
    ]);
    await page.getByRole('tab', { name: /^reference\.toml/ }).click();
    for (const t of added) {
      await chooseTheme(page, t);
      const d = await drawn(page);
      assert.deepEqual([d.theme, d.bar], [t, t === 'contrast-light' ? 'light' : 'dark'], 'its title bar on its ground');
      await coloured(page);
      await hold(page, `main_window_${t}`);
      await press(page, 'Control+E');
      await page.locator('.canvas [role=option]').first().waitFor();
      await hold(page, `diagram_${t}`);
      await press(page, 'Control+E');
    }
    noErrors(page);
    await page.context().close();
  });

  it("follows the system's as it changes, the title bar the system's own", async () => {
    const page = await open(reference);
    const editorDark = () => page.locator('.monaco-editor.vs-dark').count();
    await page.emulateMedia({ colorScheme: 'dark' });
    assert.equal((await drawn(page)).theme, 'light', 'Light stays Light');
    await chooseTheme(page, 'system');
    assert.deepEqual(await drawn(page), { theme: 'dark', bar: null, ground: 'rgb(36, 39, 44)' });
    await page.locator('.monaco-editor.vs-dark').first().waitFor();
    await page.emulateMedia({ colorScheme: 'light' });
    await page.waitForFunction(() => document.documentElement.dataset.theme === 'light');
    assert.equal(await editorDark(), 0);
    // Kept, and right from the first paint after it starts again.
    await page.emulateMedia({ colorScheme: 'dark' });
    await page.reload();
    await until(page, 'the service', (s) => s.serviceState === 'ready');
    assert.equal((await drawn(page)).theme, 'dark');
    noErrors(page);
    await page.context().close();
  });

  it("goes with a contrast theme of the system's: what's chosen still shows", async () => {
    const page = await open(reference, '', 'diagram');
    await page.emulateMedia({ forcedColors: 'active', colorScheme: 'dark' });
    await page.waitForFunction(() => document.documentElement.dataset.theme === 'contrast-dark');
    await row(page, 'unit.cooler').click();
    const grounds = await page.evaluate(() => {
      const p = document.createElement('span');
      p.style.cssText = 'forced-color-adjust:none;background:Highlight;color:HighlightText';
      document.body.append(p);
      const want = [getComputedStyle(p).backgroundColor, getComputedStyle(p).color];
      p.remove();
      const of = (q: string) => {
        const e = document.querySelector(q) as HTMLElement;
        return [getComputedStyle(e).backgroundColor, getComputedStyle(e).color];
      };
      return {
        want,
        chosen: [
          '[data-id="unit.cooler"]',
          '[data-id="unit.cooler"] .text',
          '.strip [aria-selected=true]',
          '[aria-pressed=true]',
        ].map(of),
        other: of('[data-id="unit.drum"]'),
      };
    });
    assert.deepEqual(
      [grounds.chosen[0], grounds.chosen[2], grounds.chosen[3]],
      [grounds.want, grounds.want, grounds.want],
    );
    assert.equal(grounds.chosen[1]?.[1], grounds.want[1], 'and the words on it');
    assert.notDeepEqual(grounds.other, grounds.want);
    // A button pressed that has nothing else to say so.
    await section(page, 'units');
    const pressed = await page
      .getByRole('button', { name: 'SI', exact: true, pressed: true })
      .evaluate((e) => [getComputedStyle(e).backgroundColor, getComputedStyle(e).color]);
    assert.deepEqual(pressed, grounds.want);
    // Turned off and on again by the system with the window open.
    await page.emulateMedia({ forcedColors: 'none' });
    await page.waitForFunction(() => document.documentElement.dataset.theme === 'light');
    await page.emulateMedia({ forcedColors: 'active' });
    await page.waitForFunction(() => document.documentElement.dataset.theme === 'contrast-dark');
    noErrors(page);
    await page.context().close();
  });
});

describe('the parity table through the application (D19)', () => {
  type Sent = { method?: string; params?: Record<string, unknown> };
  type Op = Record<string, unknown> & { op: string };
  type Action = { action: string; method: string; params?: Record<string, unknown>; operations?: Op[]; on: unknown };
  /** A field the application adds that leaves the answer's bits as they are. */
  const neutral: Record<string, string> = {
    textDocument: 'the file, named in the table by its on',
    workers: "a study's or optimisation's points on any number of workers are the same bits (M8's D7)",
  };
  /** The table's actions the application doesn't take, each with why. */
  const notTaken: Record<string, string> = {
    'Run a fit':
      "every fit of a file at once, the command's default: the application runs each by its name, from its row",
    "Plot a stream's phase envelope":
      "the first feed's, the command's default: the application names the stream it plots",
  };
  /** Operations the service takes that the application doesn't make yet. */
  const notMade: Record<string, string> = {
    bends: "a line's run dragged by hand: docs/deferred.md, M14 step 13",
  };
  /** An operation's kind: its op, its fields, and the table or list its first field names. */
  const kind = (o: Op) => {
    const head = { set: o.key, add: o.table, remove: o.key, rename: o.kind, pair: o.list }[o.op];
    const fields = Object.keys(o)
      .filter((k) => k !== 'op' && k !== 'model')
      .sort()
      .join(',');
    return `${o.op}(${fields})${Array.isArray(head) ? head[0] : (head ?? '')}`;
  };
  const fields = (p: Record<string, unknown> | undefined) =>
    Object.keys(p ?? {})
      .filter((k) => !(k in neutral))
      .sort()
      .join(',');

  it("takes each of ui/parity.json's actions from its controls, as the table sends them", () => {
    const table = JSON.parse(readFileSync(join(ui, 'parity.json'), 'utf8')) as { actions: Action[] };
    // Run in parts, this one last: REFLUX_UI_SENT names the parts whose logs it reads too.
    const parts = (process.env.REFLUX_UI_SENT ?? '').split(',').filter(Boolean);
    const sent = [
      ...parts.flatMap((p) => JSON.parse(readFileSync(join(ui, 'e2e', 'out', p, 'sent.json'), 'utf8')) as Sent[]),
      ...(sentLog as Sent[]),
    ];
    writeFileSync(join(out, 'sent.json'), JSON.stringify(sent, null, 1));
    const made = new Set(
      sent.filter((m) => m.method === 'reflux/edit').flatMap((m) => ((m.params?.operations ?? []) as Op[]).map(kind)),
    );
    const missing = table.actions
      .filter((a) => !(a.action in notTaken))
      .filter((a) =>
        a.method === 'reflux/edit'
          ? !(a.operations ?? []).every((o) => o.op in notMade || made.has(kind(o)))
          : !sent.some(
              (m) =>
                m.method === a.method &&
                fields(m.params) === fields(a.params) &&
                // A file's action on a file, the steam table's on none.
                (a.on === 'none') === !m.params?.textDocument,
            ),
      );
    assert.ok(sent.length > 100, `${sent.length} messages recorded`);
    assert.deepEqual(
      missing.map((a) => a.action),
      [],
      'actions the application never took as the table does (out/sent.json has what it sent)',
    );
    // Each excused action and operation is still the table's.
    for (const a of Object.keys(notTaken))
      assert.ok(
        table.actions.some((x) => x.action === a),
        a,
      );
    for (const o of Object.keys(notMade))
      assert.ok(
        table.actions.some((x) => x.operations?.some((y) => y.op === o)),
        o,
      );
  });
});
