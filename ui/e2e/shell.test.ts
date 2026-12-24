// The real application: the built Tauri shell with its sidecar, driven end to
// end (D15) by driver.ts, on Windows and Linux. It checks what the browser
// tests can't: that shell.ts's Tauri half starts the service on the data root
// it names, reads files, names the window, zooms it, and survives a killed
// service.
// REFLUX_APP_EXE names the application (driver.ts); skipped when it isn't
// built.

import assert from 'node:assert/strict';
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { after, before, it } from 'node:test';
import { launch, skip, stopServing, ui, wait, windows, type Driver } from './driver.ts';

const reference = join(ui, '..', 'testdata', 'flowsheets', 'reference.toml');

interface Probe {
  shell: { kind: string };
  serviceState: string;
  docs: { text: string; version: number; checked: number }[];
  solved: { status: string; message: string; version: number } | null;
  solve(): Promise<void>;
  settings: { autoSolve: boolean };
  run: { passes: number } | null;
  service: { kill(): Promise<void> };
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

before(async () => {
  if (!skip) d = await launch();
});

after(async () => {
  await d?.close();
  await stopServing();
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
        void a.solve();
        while (a.run && a.run.passes < 1) await tick();
        if (!a.run) return '';
        await a.service.kill();
        while (a.run) await tick();
        return a.solved?.status === 'solved' ? '' : (a.solved?.message ?? 'no solve');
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
