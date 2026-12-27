// The real application: the built Tauri shell with its sidecar, driven end to
// end (D15) by driver.ts, on Windows and Linux. It checks what the browser
// tests can't: that shell.ts's Tauri half starts the service on the data root
// it names, reads and saves files, names the window, zooms it, and survives a
// killed service.
// REFLUX_APP_EXE names the application (driver.ts); skipped when it isn't
// built.

import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { chmodSync, copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, it } from 'node:test';
import { launch, skip, stopServing, ui, wait, windows, type Driver } from './driver.ts';

const reference = join(ui, '..', 'testdata', 'flowsheets', 'reference.toml');

interface Probe {
  shell: { kind: string };
  serviceState: string;
  docs: { uri: string; path: string | null; text: string; saved: string; version: number; checked: number }[];
  solved: { status: string; message: string; version: number } | null;
  solve(): Promise<void>;
  settings: { autoSolve: boolean };
  run: { passes: number } | null;
  service: { kill(): Promise<void>; restart(): Promise<void> };
  setZoom(zoom: number): void;
}
let d: Driver;
const probe = <T>(fn: (a: Probe) => T | Promise<T>) => d.evaluate<T>(`(${fn.toString()})(window.__reflux)`);
const until = async (what: string, ok: () => Promise<boolean>, ms = 30_000) => {
  const end = Date.now() + ms;
  while (!(await ok())) {
    if (Date.now() > end) {
      const state = await probe((a) => ({
        service: a.serviceState,
        run: a.run,
        solved: a.solved && { status: a.solved.status, message: a.solved.message, version: a.solved.version },
        doc: a.docs[0] && { version: a.docs[0].version, checked: a.docs[0].checked },
        autoSolve: a.settings.autoSolve,
      }));
      assert.fail(`timed out waiting for ${what}: ${JSON.stringify(state)}`);
    }
    await wait(50);
  }
};

/** Holds the flowsheet the test saves, apart from the repository's. */
const work = skip ? '' : mkdtempSync(join(tmpdir(), 'reflux-shell-'));

before(async () => {
  if (!skip) d = await launch();
});

after(async () => {
  await d?.close();
  await stopServing();
  if (work) rmSync(work, { recursive: true, force: true });
});

it(
  'starts its sidecar, opens and solves a file, and survives a killed service',
  { skip, timeout: 180_000 },
  async () => {
    await until('the service', async () => (await probe((a) => a.serviceState)) === 'ready');
    assert.equal(await probe((a) => a.shell.kind), 'tauri');
    await d.evaluate(`window.__reflux.openPath(${JSON.stringify(reference)})`);
    await until('the file', async () => (await probe((a) => a.docs.length)) === 1);
    assert.match(await probe((a) => a.docs[0]?.text ?? ''), /^# M4's reference flowsheet/);
    await d.press('F5');
    await until('the solve', async () => (await probe((a) => a.solved?.status)) === 'solved');
    mkdirSync(join(ui, 'e2e', 'out'), { recursive: true });
    await d.screenshot(join(ui, 'e2e', 'out', windows ? 'shell.png' : 'shell_linux.png'));

    // The interface's zoom is the web view's own, which only a real window
    // has: 1.25 times larger leaves the page 1.25 times fewer pixels.
    const width = () => d.evaluate<number>('window.innerWidth');
    const own = await width();
    await probe((a) => a.setZoom(1.25));
    await until('the zoom', async () => Math.abs((await width()) - own / 1.25) <= 2, 5_000);
    await probe((a) => a.setZoom(1));
    await until('its own size again', async () => (await width()) === own, 5_000);

    // Criterion 9 in the real shell: the sidecar killed mid-solve. Auto-solve
    // off (it skips a file whose last solve took over a second, as a cold
    // first solve can), so the solve started here is the only one and its
    // failure stays to be read; that solve started, the service killed at its
    // first pass and the failure read inside the page, since a round trip from
    // here can land after the 160 ms solve has ended. On a fast machine the
    // solve can still end first, unseen or before the kill: then again.
    const auto = await probe((a) => a.settings.autoSolve);
    await probe((a) => void (a.settings.autoSolve = false));
    await d.evaluate(
      `window.__reflux.edited(window.__reflux.docs[0].uri, window.__reflux.docs[0].text.replace('outlet_T = "230 K"', 'outlet_T = "250 K"'))`,
    );
    await until(
      'the edit checked',
      async () => (await probe((a) => a.run === null && a.docs[0]?.checked === a.docs[0]?.version)) === true,
    );
    let failure = '';
    for (let i = 0; i < 20 && !failure; i++) {
      await until('the service again', async () => (await probe((a) => a.serviceState)) === 'ready');
      failure = await probe(async (a) => {
        const tick = () => new Promise((r) => setTimeout(r, 0));
        // Its run isn't there at once: what's being typed is written first.
        let ended = false;
        void a.solve().finally(() => (ended = true));
        while (!ended && (a.run?.passes ?? 0) < 1) await tick();
        if (ended) return '';
        await a.service.kill();
        while (!ended) await tick();
        if (a.solved?.status !== 'solved') return a.solved?.message ?? 'no solve';
        // The solve ended first. Started again as Run › Restart the service does,
        // which forgets the crash: one that stops four times in 30 s isn't
        // started again, and these are the test's own doing.
        void a.service.restart();
        return '';
      });
    }
    assert.match(failure, /^The service stopped/);
    await until('a new service', async () => (await probe((a) => a.serviceState)) === 'ready');
    await d.press('F5');
    await until('the solve again', async () => (await probe((a) => a.solved?.status)) === 'solved');
    assert.match(await probe((a) => a.docs[0]?.text ?? ''), /outlet_T = "250 K"/);
    await d.evaluate(`void (window.__reflux.settings.autoSolve = ${auto})`);
  },
);

// The title bar is the system's to draw, so only a real window has one to
// ask, and only its capabilities say whether the page may set it. Then the
// system's own look must be back: a window told light or dark tells its page
// the same, and "Same as the system" would go by that.
it("gives the title bar the theme's ground, and the system's own back (M15)", { skip, timeout: 60_000 }, async () => {
  const bar = () => d.evaluate<string>(`window.__TAURI_INTERNALS__.invoke('plugin:window|theme', { label: 'main' })`);
  const drawn = () => d.evaluate<string>('document.documentElement.dataset.theme');
  const choose = (theme: string) => d.evaluate(`window.__reflux.setTheme(${JSON.stringify(theme)})`);
  await choose('system');
  await until('the system', async () => (await bar()) === (await drawn()));
  const own = await bar();
  for (const [theme, ground] of [
    ['gruvbox-dark', 'dark'],
    ['contrast-light', 'light'],
    ['catppuccin-mocha', 'dark'],
    ['light', 'light'],
  ] as const) {
    await choose(theme);
    await until(`${theme}'s title bar`, async () => (await bar()) === ground, 5_000);
    assert.equal(await drawn(), theme);
    await choose('system');
    await until(`the system's own after ${theme}`, async () => (await bar()) === own && (await drawn()) === own, 5_000);
  }
});

// What M15 added, in the page as it's built and under the application's own
// security policy, neither of which the browser tests have.
it('draws and opens its examples, and runs a study from its document (M15)', { skip, timeout: 120_000 }, async () => {
  const command = (id: string) =>
    d.evaluate(`void window.__reflux.runCommand(window.__reflux.command(${JSON.stringify(id)}))`);
  const shown = (what: string, expression: string, ms?: number) =>
    until(what, () => d.evaluate<boolean>(`!!(${expression})`), ms);
  await command('file.start');
  await shown('the start page', `document.querySelector('.start img.logo')?.naturalWidth > 0`);
  await command('help.examples');
  const shipped = readdirSync(join(ui, '..', 'examples')).filter((f) => f.endsWith('.toml')).length;
  await shown('every example drawn', `document.querySelectorAll('.drawings svg.drawing').length === ${shipped}`);
  await d.screenshot(join(ui, 'e2e', 'out', windows ? 'shell_examples.png' : 'shell_linux_examples.png'));
  // A page of any other site's can't be opened, whatever asks: capabilities/default.json has reflux's lessons alone.
  const refusal = await d.evaluate<string>(
    `window.__TAURI_INTERNALS__.invoke('plugin:opener|open_url', { url: 'https://example.com/' }).then(() => 'opened', String)`,
  );
  assert.match(refusal, /not allowed/i);
  await d.evaluate(
    `[...document.querySelectorAll('.drawings .opens')].find((c) => c.innerText.includes('Your first flash drum')).click()`,
  );
  const example = `window.__reflux.docs.find((x) => x.name === 'first-flash.toml')`;
  await shown('the example solved', `${example}?.solve?.status === 'solved'`);
  assert.equal(await d.evaluate(`${example}.path`), null, 'a copy, under no name yet');

  const study = join(ui, '..', 'testdata', 'flowsheets', 'methanol_study.toml');
  await d.evaluate(`window.__reflux.openPath(${JSON.stringify(study)})`);
  // A group with nothing in it has no aria-expanded, as the example's is until this file is in front.
  const studies = `document.querySelector('[role=treeitem][data-id="analysis.studies"][aria-expanded]')`;
  await shown('the studies', studies);
  await d.evaluate(
    `${studies}.getAttribute('aria-expanded') === 'true' || void ${studies}.querySelector('.chev').click()`,
  );
  await shown('its row', `document.querySelector('[data-id="study.temperature"]')`);
  await d.evaluate(`document.querySelector('[data-id="study.temperature"]').click()`);
  await shown('its setup', `document.querySelector('.setup [data-at="vary.0"]')`);
  assert.equal(await d.evaluate(`document.querySelectorAll('.run table tbody tr').length`), 0);
  await d.evaluate(`[...document.querySelectorAll('.run button')].find((b) => b.innerText.trim() === 'Run').click()`);
  // Four temperatures: a header and four rows.
  await shown('its points', `document.querySelectorAll('.run table tbody tr').length >= 4`, 60_000);
});

it(
  'saves a file by another taking its name, whole, and refuses a read-only one',
  { skip, timeout: 60_000 },
  async () => {
    const file = join(work, 'saved.toml');
    copyFileSync(reference, file);
    const ino = () => statSync(file, { bigint: true }).ino;
    const before = ino();
    // Windows' permissions given to the file itself, as a shared one's are: here
    // anyone may read it. The file that takes its name must have them too.
    const icacls = (...a: string[]) => execFileSync('icacls', [file, ...a], { encoding: 'utf8' });
    if (windows) icacls('/grant', '*S-1-1-0:(R)');
    const rights = windows ? icacls() : '';
    await d.evaluate(`window.__reflux.openPath(${JSON.stringify(file)})`);
    // The document's own row, by its name: the reference flowsheet is open too.
    const doc = `window.__reflux.docs.find((x) => x.path?.endsWith('saved.toml'))`;
    await until('the file to save', async () => d.evaluate<boolean>(`${doc} !== undefined`));
    const type = (line: string) =>
      d.evaluate(`window.__reflux.edited(${doc}.uri, ${doc}.text + ${JSON.stringify(line)})`);
    await type('# saved by the application\n');
    await d.press('Control+S');
    await until('the save', async () => d.evaluate<boolean>(`${doc}.text === ${doc}.saved`));
    const text = await d.evaluate<string>(`${doc}.text`);
    assert.match(text, /# saved by the application\n$/);
    assert.equal(readFileSync(file, 'utf8'), text);
    assert.notEqual(ino(), before, 'another file under its name, not the old one written over');
    if (windows) assert.equal(icacls(), rights, 'its own permissions kept');
    assert.deepEqual(readdirSync(work), ['saved.toml'], 'and nothing left beside it');
    // The disk is asked by the application's own Rust, which says if it can't be.
    const flushed = (path: string) =>
      d.evaluate<boolean>(
        `window.__TAURI_INTERNALS__.invoke('flush', { path: ${JSON.stringify(path)} }).then(() => true, () => false)`,
      );
    assert.equal(await flushed(file), true);
    assert.equal(await flushed(join(work, 'none.toml')), false);

    // A new file, and a picture's bytes, as an export writes them.
    const picture = join(work, 'plot.png');
    await d.evaluate(`window.__reflux.shell.writeBytes(${JSON.stringify(picture)}, new Uint8Array([137, 80, 0, 255]))`);
    assert.deepEqual([...readFileSync(picture)], [137, 80, 0, 255]);

    chmodSync(file, 0o444);
    await type('# refused\n');
    await d.press('Control+S');
    await until('the refusal', async () =>
      d.evaluate<boolean>(`window.__reflux.notes.some((n) => n.message.includes("can't be written"))`),
    );
    assert.equal(readFileSync(file, 'utf8'), text);
    assert.deepEqual(readdirSync(work).sort(), ['plot.png', 'saved.toml']);
    chmodSync(file, 0o644);
  },
);
