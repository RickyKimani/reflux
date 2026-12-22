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

const ui = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const repo = resolve(ui, '..');
const out = join(ui, 'e2e', 'out');
const work = join(out, 'work');
const screens = join(ui, 'e2e', 'screens');
const reference = join(repo, 'testdata', 'flowsheets', 'reference.toml');

let server: ViteDevServer;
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
    recent: string[];
    unitSets: { name: string; units: Record<string, string> }[];
    panes: { tree: number; inspector: number; results: number; resultsVisible: boolean };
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
 * switched to its text unless the diagram is asked for.
 */
async function open(path?: string, query = '', view: 'text' | 'diagram' = 'text'): Promise<Page> {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
  const page = await ctx.newPage();
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => {
    if (m.type() === 'error') errors.push(m.text());
  });
  (page as unknown as { errors: string[] }).errors = errors;
  await page.goto(`${url}?${path ? `open=${encodeURIComponent(path)}` : query}`);
  await until(page, 'the service', (s) => s.serviceState === 'ready');
  if (path) await opened(page, path, view);
  return page;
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
const row = (page: Page, id: string) => page.locator(`[role=treeitem][data-id="${id}"]`);
// A section of the pinned Simulation tab: its tab, then the section's button.
const section = async (page: Page, name: 'components' | 'models' | 'reactions' | 'units') => {
  await page.getByRole('tab', { name: /^Simulation/ }).click();
  await page.locator(`[data-section="${name}"]`).click();
};
const unitRows = (page: Page) => page.locator('[role=treeitem][data-id^="unit."]');
/**
 * Until the service's tokens colour the text: a quantity's unit inside its
 * string is theirs alone (the grammar leaves a string one colour), so a
 * screen isn't taken half coloured.
 */
async function coloured(page: Page) {
  await page.waitForFunction(
    () => {
      const p = document.createElement('span');
      p.style.color = 'var(--code-unit)';
      document.body.append(p);
      const unit = getComputedStyle(p).color;
      p.remove();
      return [...document.querySelectorAll('.monaco-editor .view-line span span')].some(
        (s) => getComputedStyle(s).color === unit,
      );
    },
    undefined,
    { timeout: 20_000 },
  );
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

/** A screenshot, held to its golden on Windows, where the fonts are the bundled ones. */
async function shot(page: Page, name: string) {
  await page.evaluate(() => document.fonts.ready);
  // Never mid-run: Auto-solve starts a little after an edit's diagnostics, so
  // the window is still for a while before it's taken.
  const busy = () => page.evaluate(() => (window as unknown as { __reflux: { busy: boolean } }).__reflux.busy);
  for (let still = 0; still < 3;) {
    still = (await busy()) ? 0 : still + 1;
    await page.waitForTimeout(100);
  }
  // The numbers that differ between runs: a solve's and a run's times, set
  // to one value so the screen can be held to its golden.
  await page.evaluate(() => {
    const a = (
      window as unknown as { __reflux: { solved: { ms: number } | null; outcomes: Record<string, { ms: number }> } }
    ).__reflux;
    if (a.solved) a.solved.ms = 250;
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
  if (process.platform !== 'win32' || !existsSync(golden)) return;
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
    server: { port: 0, strictPort: false },
  });
  await server.listen();
  const address = server.httpServer?.address();
  assert.ok(address && typeof address === 'object');
  url = `http://127.0.0.1:${address.port}/`;
  browser = await chromium.launch({ channel: process.platform === 'win32' ? 'msedge' : 'chrome', headless: true });
});

after(async () => {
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
      assert.match(await row(page, `unit.${name}`).innerText(), new RegExp(`${name}\\s+${type}`));
    }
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
    await row(page, 'unit.drum').click();
    const inspector = await page.getByRole('complementary', { name: 'Inspector' }).innerText();
    assert.match(inspector, /drum\s+flash_drum/);
    assert.match(inspector, /reference\.toml › Flowsheet › Units › drum/);
    assert.match(inspector, /vapour\s+:34/);
    // A unit's values are fields, each a `set` edit (step 14).
    assert.equal(
      await page
        .getByRole('complementary', { name: 'Inspector' })
        .getByRole('textbox', { name: 'vapour' })
        .inputValue(),
      'gas',
    );
    await shot(page, 'main_window');
    await page.getByRole('button', { name: 'Light' }).click();
    await until(page, 'the dark theme', (s) => s.settings.theme === 'dark');
    // Monaco styles the service's tokens again in the new theme, after it.
    await coloured(page);
    await shot(page, 'main_window_dark');
    noErrors(page);
    await page.context().close();
  });

  it('opens every row of the tree, each to its place', async () => {
    const page = await open(reference);
    // The basis is the Simulation tab's, not the tree's.
    assert.equal(await page.locator('[role=treeitem][data-id^="basis"]').count(), 0);
    for (const id of ['flowsheet.units', 'flowsheet.feeds']) {
      const r = row(page, id);
      if ((await r.getAttribute('aria-expanded')) === 'false') await r.getByRole('button').click();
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
    await page.getByRole('tab', { name: /Messages/ }).click();
    assert.match(
      await page.locator('.results').innerText(),
      /Error\s+no unit Q \(did you mean K, R\?\)\s+cooler\s+reference\.toml:29/,
    );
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
    await box.fill('dark');
    const options = await page.getByRole('dialog').getByRole('option').allInnerTexts();
    assert.ok(
      options.every((o) => /command$/.test(o.trim())),
      `only commands: ${options}`,
    );
    await press(page, 'Enter');
    await until(page, 'the dark theme', (x) => x.settings.theme === 'dark');
    assert.equal(await page.evaluate(() => document.documentElement.dataset.theme), 'dark');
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
    assert.match((await state(page)).notes.at(-1)?.message ?? '', /^reflux 0\.10\.0/);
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
    await press(page, 'F5');
    await until(
      page,
      'a pass of the solve',
      (s) => s.run !== null && (s.run as { passes: number }).passes >= 1,
      20_000,
    );
    await page.evaluate(() =>
      (window as unknown as { __reflux: { service: { kill(): Promise<void> } } }).__reflux.service.kill(),
    );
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
    await page.getByRole('combobox', { name: 'Units' }).selectOption('engineering');
    // One restart at a time: the select is disabled, and a set asked meanwhile is refused.
    assert.equal(await page.getByRole('combobox', { name: 'Units' }).isDisabled(), true);
    await page.evaluate(() =>
      (window as unknown as { __reflux: { setUnits(u: string): Promise<void> } }).__reflux.setUnits('field'),
    );
    await until(page, 'the service', (s) => s.settings.units === 'engineering' && s.serviceState === 'ready');
    assert.equal(await page.getByRole('combobox', { name: 'Units' }).isDisabled(), false);
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved');
    const t = (await page.locator('.results table tbody tr').first().innerText()).split('\t');
    assert.deepEqual(t.slice(0, 3), ['T', '°C', '26.850']);
    noErrors(page);
    await page.context().close();
  });

  it("takes a set of one's own, kept between sessions, and removes it", async () => {
    const page = await open(reference);
    await page.getByRole('button', { name: 'SI', exact: true }).last().click();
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
    assert.equal(await page.locator('.status').getByRole('button', { name: 'My units' }).count(), 1);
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
    assert.equal(await page.title(), 'flowsheet.toml — reflux');
    assert.equal(s.settings.recent[0]?.toLowerCase(), file.toLowerCase());

    // The start page: the flowsheet's panes aside, the file summarised.
    await page.getByRole('button', { name: 'File' }).click();
    await page.getByRole('menuitem', { name: /^Start page/ }).click();
    const recent = page.getByRole('table', { name: 'Recent flowsheets' }).locator('tbody tr').first();
    await recent.getByText('Peng–Robinson').waitFor();
    assert.match(
      (await recent.innerText()).replace(/\s+/g, ' ').trim(),
      /^flowsheet\.toml .+ today, \d\d:\d\d Peng–Robinson 5 1 7$/,
    );
    assert.equal(await page.getByRole('tree').count(), 0, 'no tree');
    assert.equal(await page.getByRole('button', { name: /^Solve/ }).count(), 0, 'no Solve');
    assert.equal(await page.locator('.results').count(), 0, 'no results');
    assert.equal(await page.locator('#unit-set').count(), 0, 'no unit set');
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
    assert.match(s.docs[0]?.text ?? '', /^# .*\nformat = 9\n\n\[components\]\nnames = \[\]\n/);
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
    noErrors(page);
    await page.context().close();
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
    await page.locator('p.ok', { hasText: /^Balanced: ΔH°₂₉₈ 205\.80 kJ\/mol, ΔG°₂₉₈ 141\.92 kJ\/mol/ }).waitFor();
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

    // The equation edited in its table: CO for CO₂, more water and hydrogen.
    await page.locator('.form').evaluate((el) => (el.scrollTop = 0));
    await page.locator('.form').getByRole('button', { name: 'Edit', exact: true }).click();
    const coefficient = (name: string) => page.getByRole('textbox', { name: `${name}'s coefficient` });
    assert.equal(await coefficient('methane').inputValue(), '-1');
    await coefficient('water').fill('-2');
    await coefficient('hydrogen').fill('4');
    await coefficient('carbon monoxide').fill('');
    await coefficient('carbon dioxide').fill('1');
    await page.locator('p.ok', { hasText: /^Balanced: ΔH°₂₉₈ 164\.64 kJ\/mol/ }).waitFor();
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
    await page.locator('p.ok', { hasText: /^Balanced/ }).waitFor();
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

describe('the diagram', () => {
  /** A unit's block on the diagram. */
  const block = (page: Page, name: string) => page.getByRole('option', { name: `unit ${name}`, exact: true });
  /** Its symbol's box, where a click or drag takes it: the block's group holds its name beside it too. */
  const body = (page: Page, name: string) => block(page, name).locator('.hit');
  /** The middle of an element, px in the page. */
  const middle = async (page: Page, l: ReturnType<Page['locator']>) => {
    const b = await l.boundingBox();
    assert.ok(b);
    return { x: b.x + b.width / 2, y: b.y + b.height / 2 };
  };
  /** A block clicked in its box's middle, as by hand (its symbol over the box takes the click). */
  const clickBlock = async (page: Page, name: string) => {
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

  it('opens a flowsheet in its diagram, solved and coloured by state, light and dark (criterion 6)', async () => {
    const page = await open(reference, '', 'diagram');
    assert.equal(await page.getByRole('textbox', { name: /the text/ }).count(), 0, 'the text not shown');
    assert.equal(await page.locator('.canvas [role=option]').count(), 7 + 1 + 3, 'seven units, a feed, three products');
    await press(page, 'F5');
    await until(page, 'the solve', (x) => x.solved?.status === 'solved');
    await clickBlock(page, 'drum');
    await until(page, 'the drum selected', (x) => x.selected?.id === 'unit.drum');
    assert.match(await page.getByRole('complementary', { name: 'Inspector' }).innerText(), /drum\s+flash_drum/);
    await shot(page, 'diagram');
    await page.getByRole('button', { name: 'Light' }).click();
    await until(page, 'the dark theme', (x) => x.settings.theme === 'dark');
    await shot(page, 'diagram_dark');
    // The other view and back, by its key: one document, two views.
    await press(page, 'Control+E');
    await editor(page).waitFor({ state: 'attached' });
    await press(page, 'Control+E');
    await diagram(page).waitFor();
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
    await name.fill('flash2');
    await name.press('Enter');
    t = (await until(page, 'the rename', (x) => /\[unit\.flash2\]/.test(x.docs[0]?.text ?? ''))).docs[0]?.text;
    assert.doesNotMatch(t ?? '', /\[unit\.second\]/);
    await undoAll(page, original);

    // A heater from the palette onto the stream between cooler and drum, by
    // pointer events as in Tauri's window (whose file drops take HTML5's
    // drag and drop on Windows): dragged, then armed by a click and clicked.
    const cooler = await middle(page, body(page, 'cooler'));
    const drum = await middle(page, body(page, 'drum'));
    const cold = { x: (cooler.x + drum.x) / 2, y: cooler.y };
    const heater = await middle(
      page,
      page.getByRole('toolbar', { name: 'Units' }).getByRole('button', { name: 'Heater', exact: true }),
    );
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

    // A value from the inspector: one `set` edit.
    await clickBlock(page, 'cooler');
    const outletT = page.getByRole('complementary', { name: 'Inspector' }).getByRole('textbox', { name: 'outlet_T' });
    await outletT.fill('250 K');
    await outletT.press('Enter');
    await until(page, 'the set', (x) => /outlet_T = "250 K"/.test(x.docs[0]?.text ?? ''));
    await undoAll(page, original);

    assert.equal(readFileSync(file, 'utf8'), original, 'nothing saved');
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
    assert.equal((await page.locator('svg.pfd').count()) >= 19, true, 'the 19 types');
    // The sheet the height of the window: no flowsheet, so no results to show.
    await press(page, 'Control+J');
    await until(page, 'the bottom pane hidden', (x) => x.settings.panes.resultsVisible === false);
    await shot(page, 'symbols');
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
    await page.getByRole('combobox', { name: 'Units' }).selectOption('field');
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
      if ((await g.getAttribute('aria-expanded')) === 'false') await g.getByRole('button').click();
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
    assert.match(await page.locator('.run [role=status]').innerText(), /Not run yet/);
    await page.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await page
      .locator('.run [role=status]')
      .filter({ hasText: /points:/ })
      .waitFor({ timeout: 60_000 });
    const status = await page.locator('.run [role=status]').innerText();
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
    await page.locator('.run [role=status]').filter({ hasText: 'stale' }).waitFor();
    assert.ok((await points.locator('tbody tr').count()) > 1, 'still shown');
    await shot(page, 'study');
    noErrors(page);
    await page.context().close();
  });

  it('runs an optimisation and a fit, each with its tables', async () => {
    const page = await openFile(join(repo, 'testdata', 'flowsheets', 'series.toml'), 'optimize.best');
    await row(page, 'optimize.best').click();
    await page.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await page
      .locator('.run [role=status]')
      .filter({ hasText: /^\S*\s*Optimal after/ })
      .waitFor({ timeout: 60_000 });
    for (const t of ['inputs', 'objective', 'iterations'])
      assert.equal(await page.getByRole('table', { name: t }).count(), 1, t);
    await row(page, 'optimize.impossible').click();
    await page.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await page
      .locator('.run [role=status]')
      .filter({ hasText: /Failed/ })
      .waitFor({ timeout: 60_000 });
    noErrors(page);
    await page.context().close();

    const fit = await openFile(join(repo, 'testdata', 'm8_fit', 'ethane_propane.toml'), 'fit.kij');
    await row(fit, 'fit.kij').click();
    await fit.locator('.run').getByRole('button', { name: 'Run', exact: true }).click();
    await fit
      .locator('.run [role=status]')
      .filter({ hasText: /Fitted on \d+ measurements/ })
      .waitFor({ timeout: 60_000 });
    const params = await fit.getByRole('table', { name: 'parameters' }).locator('tbody tr').allInnerTexts();
    assert.deepEqual(
      params.map((r) => r.split('\t')[0]),
      ['start', 'value', 'standard error', 'lower', 'upper'],
    );
    assert.match(await fit.locator('.section pre').innerText(), /kij/);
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
    page.getByRole('list', { name: 'Plots' }).getByRole('button', { name });
  async function solve(page: Page) {
    await press(page, 'F5');
    await until(page, 'the solve', (s) => s.solved?.status === 'solved', 60_000);
  }

  it('plots an envelope and a binary diagram as reflux traces them, and exports them (criterion 8)', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'lkp_gas.toml');
    const page = await open(path);
    await page.getByRole('tab', { name: /^Plots/ }).click();
    await plotRow(page, 'Phase envelope').click();
    // Traced when shown, on the first feed.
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
    await bin.getByRole('tab', { name: /^Plots/ }).click();
    await plotRow(bin, 'Binary diagram').click();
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

  it('plots a PFR’s and a column’s profiles from the solve: the preview, the inspector’s link, the document', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'reformer.toml');
    const page = await open(path);
    await solve(page);
    // The preview: the selected unit's own, in the Plots tab.
    await row(page, 'unit.reformer').click();
    await page.getByRole('tab', { name: /^Plots/ }).click();
    await page.locator('.results figure[aria-label="reformer profile"] svg').waitFor();
    // The inspector's link opens it as a document.
    await page.locator('.inspector').getByRole('button', { name: 'reformer profile' }).click();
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
    await col.getByRole('tab', { name: /^Plots/ }).click();
    await plotRow(col, 'column profile').click();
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

  it('plots a study’s output against its input, each point the study’s', async () => {
    const path = join(repo, 'testdata', 'flowsheets', 'methanol_study.toml');
    const page = await open(path);
    await page.getByRole('tab', { name: /^Plots/ }).click();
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
