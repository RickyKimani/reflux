// Criterion 13 (M14 step 17): the built application's speed against step 0's
// targets, and beside DWSIM's application on the reference flowsheet
// (testdata/m14_dwsim_app.json). Windows only, where DWSIM was timed, on the
// release build (`pnpm tauri build`; REFLUX_APP_EXE names another), driven by
// driver.ts. Starts are timed three times after one not counted, as DWSIM's
// were. REFLUX_UI_BENCH=1 writes testdata/m14_bench.json, for
// `v run tools/benchmarks.vsh`; e2e/out/speed.json always.
//
// Each time is taken on the page's clock, to the end of the main thread's work
// on the frame that draws what's waited for (a task posted from that frame's
// animation callback); the compositor's part after is left out. Auto-solve is
// off, so each solve is the test's own and a keystroke's diagnostics aren't
// slowed by a solve beside them. The window must be in view: a hidden one
// draws no frames.

import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { cpus, release, version } from 'node:os';
import { join } from 'node:path';
import { after, it } from 'node:test';
import { exe, launch, skip as noApp, stopServing, ui, wait, windows, type Driver } from './driver.ts';

const repo = join(ui, '..');
const out = join(ui, 'e2e', 'out');
const reference = join(repo, 'testdata', 'flowsheets', 'reference.toml');
const skip = noApp || (!windows && 'timed on Windows, beside DWSIM');

/** Step 0's targets (the plan's step 0 write-up). */
const target = { windowS: 2, openMs: 300, keystrokeMs: 150, tableMs: 100, fps: 60 };

/** The reference flowsheet n times over, each copy's units and streams named with its number. */
function copies(n: number): string {
  const text = readFileSync(reference, 'utf8');
  const at = text.indexOf('[feed.feed]');
  const body = text.slice(at);
  const parts = [text.slice(0, at)];
  for (let k = 0; k < n; k++)
    parts.push(
      body
        .replace(/^\[(feed|unit)\.([^\]]+)\]/gm, `[$1.$2${k}]`)
        .replace(
          /^((?:in|out|vapour|liquid) = )(.*)$/gm,
          (_, key: string, v: string) => key + v.replace(/"([^"]+)"/g, `"$1${k}"`),
        ),
    );
  return parts.join('\n');
}

/**
 * In the page: a promise of the time (performance.now()) the main thread is
 * done with the first frame at which `cond` holds, checked at each frame.
 */
const drawn = (cond: string, ms = 120_000) => `new Promise((ok, no) => {
  const end = performance.now() + ${ms};
  const f = () => {
    let held = false;
    try { held = !!(${cond}); } catch {}
    if (held) return setTimeout(() => ok(performance.now()), 0);
    if (performance.now() > end) return no(new Error('timed out: ' + ${JSON.stringify(cond)}));
    requestAnimationFrame(f);
  };
  requestAnimationFrame(f);
})`;

const median = (xs: number[]) => {
  const s = [...xs].sort((a, b) => a - b);
  const at = (i: number) => s[i] ?? NaN;
  return s.length % 2 ? at((s.length - 1) / 2) : (at(s.length / 2 - 1) + at(s.length / 2)) / 2;
};
const round = (x: number, places: number) => Math.round(x * 10 ** places) / 10 ** places;

const result: Record<string, unknown> = {};
let d: Driver | undefined;

after(async () => {
  await d?.close();
  await stopServing();
  if (skip) return;
  mkdirSync(out, { recursive: true });
  const text = `${JSON.stringify(result, null, 1)}\n`;
  writeFileSync(join(out, 'speed.json'), text);
  if (process.env.REFLUX_UI_BENCH === '1') writeFileSync(join(repo, 'testdata', 'm14_bench.json'), text);
});

/** The application started, its service ready, Auto-solve off and the results pane shown. */
async function start(): Promise<{ d: Driver; windowS: number; readyS: number }> {
  const s = await launch();
  d = s;
  await s.evaluate(drawn(`performance.getEntriesByName('reflux service ready').length > 0`));
  // The first contentful paint can come after the service's first answer
  // (step 17's probe: 60 to 290 ms after it, its text waiting on the fonts):
  // waited for, not read at once.
  await s.evaluate(drawn(`performance.getEntriesByName('first-contentful-paint').length > 0`));
  // Then settled, as a window is by the time a file is chosen in it: the
  // editor loaded and the layout warmed, both begun once it's drawn.
  await s.evaluate(drawn(`!!window.__reflux.host && performance.getEntriesByName('reflux layout warm').length > 0`));
  const t = await s.evaluate<{ origin: number; fcp: number; ready: number }>(`({
    origin: performance.timeOrigin,
    fcp: performance.getEntriesByType('paint').find((e) => e.name === 'first-contentful-paint')?.startTime ?? NaN,
    ready: performance.getEntriesByName('reflux service ready')[0].startTime,
  })`);
  await s.evaluate(`(() => {
    const a = window.__reflux;
    a.settings.autoSolve = false;
    a.settings.panes.resultsVisible = true;
  })()`);
  return { d: s, windowS: (t.origin + t.fcp - s.started) / 1000, readyS: (t.origin + t.ready - s.started) / 1000 };
}

/** A flowsheet opened, to its diagram drawn and its diagnostics heard: ms. */
const open = (s: Driver, path: string) =>
  s.evaluate<number>(`(async () => {
    const a = window.__reflux;
    const t0 = performance.now();
    void a.openPath(${JSON.stringify(path)});
    const t = await ${drawn(`a.docs.some((d) => d.checked > 0 && d.checked === d.version) && document.querySelector('.canvas g.node')`)};
    return t - t0;
  })()`);

/**
 * The open flowsheet solved with its cooler's outlet at T, by the solve F5
 * runs: the solve's round trip (ms), and the time beyond it to the stream
 * table drawn with the cooler's outlet at T.
 */
const solve = (s: Driver, T: number) =>
  s.evaluate<{ ms: number; beyond: number; status: string }>(`(async () => {
    const a = window.__reflux;
    const d = a.docs[0];
    a.edited(d.uri, d.text.replace(/outlet_T = "\\d+ K"/, 'outlet_T = "${T} K"'));
    a.results = 'streams';
    const t0 = performance.now();
    void a.solve();
    const t = await ${drawn(`a.solved && a.solved.version === d.version && [...document.querySelectorAll('table[aria-label=Streams] td')].some((td) => td.textContent === '${T}.00')`)};
    return { ms: a.solved.ms, beyond: t - (t0 + a.solved.ms), status: a.solved.status };
  })()`);

it('starts, opens and solves the reference flowsheet within its targets', { skip }, async () => {
  const runs: { windowS: number; readyS: number; openMs: number; solves: { ms: number; beyond: number }[] }[] = [];
  let ua = '';
  for (let k = 0; k < 4; k++) {
    const { d: s, windowS, readyS } = await start();
    if (!ua) ua = await s.evaluate<string>('navigator.userAgent');
    const openMs = await open(s, reference);
    const solves: { ms: number; beyond: number }[] = [];
    for (const T of [240, 250, 230]) {
      const r = await solve(s, T);
      assert.equal(r.status, 'solved');
      solves.push({ ms: r.ms, beyond: r.beyond });
    }
    await s.close();
    d = undefined;
    // The first start after a build or a boot isn't counted, as DWSIM's wasn't.
    if (k > 0) runs.push({ windowS, readyS, openMs, solves });
  }
  Object.assign(result, {
    source: {
      measured: new Date().toISOString().slice(0, 10),
      app: exe.replace(/\\/g, '/').replace(/^.*\/ui\//, 'ui/'),
      webview: /Edg\/([\d.]+)/.exec(ua)?.[1] ?? ua,
      how: 'ui/e2e/speed.test.ts on the release build (pnpm tauri build; its sidecar gcc -prod), REFLUX_UI_BENCH=1. Starts: from the process spawned to its first contentful paint (the window) and to the service first answering (the start page ready), each on the page clock against the wall clock at the spawn. Open: openPath on the reference flowsheet, in a window settled (its editor loaded and its layout warmed, both begun once it has drawn), to its diagram drawn and its diagnostics heard. Solves: the outlet_T of the cooler set to 240, 250 and 230 K in turn, each solved as F5 solves it; its round trip from the application, and beyond it to the stream table drawn with the new T. Each time to the end of the main thread\u2019s work on the frame that draws it. Auto-solve off, the laptop on mains power, Balanced.',
    },
    machine: { cpu: cpus()[0]?.model.trim() ?? '', logical_cpus: cpus().length, os: `${version()} ${release()}` },
    start_to_window_s: runs.map((r) => round(r.windowS, 3)),
    start_to_ready_s: runs.map((r) => round(r.readyS, 3)),
    open_to_diagram_ms: runs.map((r) => round(r.openMs, 1)),
    first_solve_ms: runs.map((r) => round(r.solves[0]?.ms ?? NaN, 1)),
    solve_again_ms: runs.flatMap((r) => r.solves.slice(1).map((x) => round(x.ms, 1))),
    solve_to_table_ms: runs.flatMap((r) => r.solves.map((x) => round(x.beyond, 1))),
  });
  assert.ok(
    median(runs.map((r) => r.windowS)) <= target.windowS,
    `start to window ${JSON.stringify(result.start_to_window_s)} s`,
  );
  assert.ok(median(runs.map((r) => r.openMs)) <= target.openMs, `open ${JSON.stringify(result.open_to_diagram_ms)} ms`);
  const beyond = runs.flatMap((r) => r.solves.map((x) => x.beyond));
  assert.ok(Math.max(...beyond) <= target.tableMs, `solve to table ${JSON.stringify(result.solve_to_table_ms)} ms`);
});

it('answers a keystroke on a 1,050-unit flowsheet with its diagnostics within 150 ms', { skip }, async () => {
  mkdirSync(join(out, 'work'), { recursive: true });
  const big = join(out, 'work', 'speed_1050.toml');
  writeFileSync(big, copies(150));
  const { d: s } = await start();
  const openMs = await open(s, big);
  await s.press('Control+E');
  const page = s.page;
  assert.ok(page);
  await page.locator('.monaco-editor .view-lines').first().waitFor();
  await page.locator('.monaco-editor .view-lines').first().click();
  await page.keyboard.press('Control+Home');
  await page.keyboard.press('End');
  const times: number[] = [];
  for (let k = 0; k < 12; k++) {
    await s.evaluate(`(() => {
      const a = window.__reflux;
      const d = a.docs[0];
      const v0 = d.version;
      window.__speed = { key: null, done: null };
      addEventListener('keydown', () => (window.__speed.key = performance.now()), { capture: true, once: true });
      ${drawn('d.version > v0 && d.checked === d.version')}.then((t) => (window.__speed.done = t));
    })()`);
    await page.keyboard.type(k % 2 ? 'x' : 'y');
    let r: { key: number | null; done: number | null } = { key: null, done: null };
    for (let i = 0; i < 400 && r.done === null; i++) {
      await wait(25);
      r = await s.evaluate('window.__speed');
    }
    assert.ok(r.key !== null && r.done !== null, 'the keystroke heard and its diagnostics drawn');
    times.push(r.done - r.key);
    await wait(250);
  }
  // The first two keystrokes warm Monaco's tokenizer on the file: kept, as typed.
  Object.assign(result, {
    big: {
      units: 1050,
      bytes: Buffer.byteLength(readFileSync(big, 'utf8')),
      open_to_diagram_ms: round(openMs, 1),
      keystroke_to_diagnostics_ms: times.map((t) => round(t, 1)),
    },
  });
  await s.close();
  d = undefined;
  assert.ok(median(times) <= target.keystrokeMs, `keystrokes ${JSON.stringify(times.map((t) => round(t, 1)))} ms`);
});

it('draws a 105-unit diagram at 60 frames a second while it pans, zooms and moves a unit', { skip }, async () => {
  mkdirSync(join(out, 'work'), { recursive: true });
  const file = join(out, 'work', 'speed_105.toml');
  writeFileSync(file, copies(15));
  const { d: s } = await start();
  await open(s, file);
  const page = s.page;
  assert.ok(page);
  const canvas = page.locator('.canvas').first();
  const box = await canvas.boundingBox();
  assert.ok(box);
  const cx = box.x + box.width / 2;
  const cy = box.y + box.height / 2;

  /** Frames a second, and the longest frame (ms), while `act` runs for about 3 s. */
  const frames = async (act: (t: number) => Promise<void>) => {
    await s.evaluate(`(() => {
      window.__frames = [];
      window.__framesOn = true;
      const f = (t) => { window.__frames.push(t); if (window.__framesOn) requestAnimationFrame(f); };
      requestAnimationFrame(f);
    })()`);
    const end = Date.now() + 3000;
    while (Date.now() < end) await act(3000 - (end - Date.now()));
    const ts = await s.evaluate<number[]>('(window.__framesOn = false, window.__frames)');
    const gaps = ts.slice(1).map((t, i) => t - (ts[i] ?? t));
    return {
      fps: round(((ts.length - 1) / ((ts.at(-1) ?? NaN) - (ts[0] ?? NaN))) * 1000, 1),
      worst_ms: round(Math.max(...gaps), 1),
    };
  };
  const circle = (t: number, r: number) => [cx + r * Math.cos(t / 300), cy + r * Math.sin(t / 300)] as const;

  await page.mouse.move(...circle(0, 120));
  await page.mouse.down({ button: 'middle' });
  const pan = await frames((t) => page.mouse.move(...circle(t, 120)));
  await page.mouse.up({ button: 'middle' });

  await page.mouse.move(cx, cy);
  const zoom = await frames((t) => page.mouse.wheel(0, Math.sin(t / 250) * 40));

  // A unit in view moved about in a circle and let go where it began.
  const unit = page.locator('.canvas g.node rect.hit').nth(3);
  const ub = await unit.boundingBox();
  assert.ok(ub);
  const ux = ub.x + ub.width / 2;
  const uy = ub.y + ub.height / 2;
  await page.mouse.move(ux, uy);
  await page.mouse.down();
  const move = await frames((t) => page.mouse.move(ux + 60 * Math.sin(t / 300), uy + 60 * (1 - Math.cos(t / 300))));
  await page.mouse.move(ux, uy);
  await page.mouse.up();

  Object.assign(result, { frame_rate: { units: 105, pan, zoom, move } });
  await s.close();
  d = undefined;
  // 60 a second is the display's: a frame's budget of 16.7 ms, held as 55.
  for (const [what, r] of Object.entries({ pan, zoom, move }))
    assert.ok(r.fps >= target.fps - 5, `${what}: ${r.fps} frames a second, the longest ${r.worst_ms} ms`);
});
