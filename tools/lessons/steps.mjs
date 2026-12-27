// What most lessons share: a change to the flowsheet's text, and steps done in
// the window as a hand does them.

import { readFileSync } from 'node:fs';
import { join as path } from 'node:path';
import { repo } from './app.mjs';

/** A shipped flowsheet's text, with the same line ends however git wrote it. */
export const flowsheet = (name) =>
  readFileSync(path(repo, 'examples', `${name}.toml`), 'utf8').replaceAll('\r\n', '\n');

/** One thing in a flowsheet's text changed, which must be there once. */
export const change = (from, to) => (text) => {
  if (text.split(from).length !== 2) throw new Error(`${from} isn't in the file once`);
  return text.replace(from, () => to);
};

/**
 * A flowsheet of gases alone, each at each temperature (°C) as the stream
 * "GAS at T", at next to no pressure: what a pure ideal gas's enthalpy and
 * entropy are, for a sum by hand.
 */
export const eachAlone = (gases, temperatures) => {
  const feeds = gases.flatMap((gas) => temperatures.map((t) => [`"${gas} at ${t}"`, gas, t]));
  return `format = 9
[components]
names = [${gases.map((g) => `"${g}"`).join(', ')}]
[model]
equation = "PR"
${feeds.map(([name, gas, t]) => `[feed.${name}]\nT = "${t} degC"\nP = "1 Pa"\nflow = "1 mol/s"\nmole_fractions = { "${gas}" = 1 }\n`).join('')}[unit.mixer1]
type = "mixer"
in = [${feeds.map(([name]) => name).join(', ')}]
out = "all"
`;
};

export const box = (scope, name) => scope.getByRole('textbox', { name, exact: true });

/**
 * Text into a field, and out of it, as Tab does, then until the file has it: a
 * form closed on a change still waiting its turn drops it. A form that isn't of
 * the file yet, as a new feed's, changes nothing, so the wait is a short one.
 */
export async function type(app, field, text) {
  const before = await app.text();
  const was = await field.inputValue();
  await field.fill(text);
  await field.press('Tab');
  if (was !== text) {
    await app.page
      .waitForFunction((t) => window.__reflux.docs[0]?.text !== t, before, { timeout: 2000 })
      .catch(() => {});
  }
  await app.still();
}

/** A new flowsheet with these compounds, each [what's typed, its name in the list]. */
export async function newFlowsheet(app, compounds) {
  const { page } = app;
  await page.getByText('New flowsheet').first().click();
  const find = page.getByRole('textbox', { name: 'Find a compound' });
  await find.waitFor();
  for (const [typed, listed] of compounds) {
    await find.fill(typed);
    // The first search reads every compound's file, which a busy machine takes its time over.
    await page.getByRole('checkbox', { name: `Add ${listed}`, exact: true }).click({ timeout: 90_000 });
    await page.getByRole('checkbox', { name: `Remove ${listed}` }).waitFor();
  }
  await find.fill('');
}

/** The simulation's section: components, models, reactions or units. */
export const section = (app, name) => app.page.locator(`[data-section="${name}"]`);

/** Units of measure, SI with °C and bar. */
export async function celsiusAndBar(app) {
  await section(app, 'units').click();
  await app.page
    .getByRole('button', { name: /°C, bar/ })
    .first()
    .click();
}

/** Water's own model, IAPWS-95, in place of Peng–Robinson. */
export async function waterModel(app) {
  await section(app, 'models').click();
  await app.page.getByRole('radio', { name: 'Water', exact: true }).click();
  await app.page.getByRole('combobox', { name: 'Formulation' }).waitFor();
  await app.still();
}

/** A unit's form closed with its own button, which keeps what was just typed; Esc drops it. */
export async function close(app, form) {
  await form.getByRole('button', { name: /close/i }).first().click();
  await form.waitFor({ state: 'detached' });
  await app.still();
}

/** The drawing, once it's of the file as it is: a unit dropped before that isn't taken. */
export async function diagram(app) {
  await app.page.getByRole('treeitem', { name: /^Diagram/ }).click();
  await app.page.locator('[aria-busy="false"] .canvas, .canvas[aria-busy="false"]').first().waitFor();
  await app.still();
}

/** A unit dragged from the palette to a place in the drawing, as shares of it. Its form is given back. */
export async function drop(app, unit, name, [x, y]) {
  const { page } = app;
  const from = page.getByRole('button', { name: unit, exact: true });
  await from.waitFor();
  await from.scrollIntoViewIfNeeded(); // the reactors are further down the palette
  const canvas = await page.locator('.canvas').first().boundingBox();
  await app.drag(await app.middle(from), { x: canvas.x + canvas.width * x, y: canvas.y + canvas.height * y });
  const form = page.getByRole('dialog', { name: `${name}'s settings` });
  await form.waitFor();
  return form;
}

/** The inlet of a unit just dropped, joined to another unit's open outlet, "pump1's outlet". */
export async function join(app, form, outlet) {
  await form
    .getByRole('combobox', { name: /^Inlet/ })
    .first()
    .selectOption({ label: outlet });
  await app.still();
  const stream = `${outlet.split("'")[0]}_out1`;
  if ((await app.text()).split(`"${stream}"`).length !== 3) throw new Error(`${outlet} wasn't joined`);
}

/** Feed dragged onto a unit's first open inlet, or its hot or cold one. Its form is given back. */
export async function dropFeed(app, unit, side = '') {
  const { page } = app;
  const from = page.getByRole('button', { name: 'Feed', exact: true });
  await from.scrollIntoViewIfNeeded(); // at the palette's top, which a reactor scrolled away
  await app.drag(
    await app.middle(from),
    await app.middle(
      page.getByRole('button', { name: new RegExp(`^${unit}'s ${side && `${side}_`}in.*open$`) }).first(),
    ),
  );
  const form = page.getByRole('dialog', { name: 'New feed' });
  await form.waitFor();
  const inlet = `${unit}'s ${side && `${side} `}inlet`;
  if (!(await form.innerText()).includes(`to ${inlet}`)) throw new Error(`the feed isn't on ${inlet}`);
  return form;
}

/** Add feed, and the drawing with it in: until then its inlet still looks open. */
export async function addFeed(app, form) {
  const name = await box(form, 'Name').inputValue();
  await form.getByRole('button', { name: 'Add feed' }).click();
  await form.waitFor({ state: 'detached' });
  await app.page.locator(`.canvas [data-id="feed:${name}"]`).waitFor();
  await app.still();
}

/** Lay out, until everything has its new place: the drawing moves a moment after the click. */
export async function layOut(app) {
  const before = await app.text();
  await app.page.getByRole('button', { name: 'Lay out' }).click();
  await app.page.waitForFunction((text) => window.__reflux.docs[0]?.text !== text, before);
  await app.solved();
}

/** Laid out and solved, with nothing selected: the drawing's picture, and the window's. */
export async function finished(app, save) {
  const { page } = app;
  await app.solved();
  await layOut(app);
  await save(await app.text());
  const sheet = await page.locator('.canvas').first().boundingBox();
  await page.mouse.click(sheet.x + sheet.width - 12, sheet.y + 12);
  await app.picture('drawing', { around: page.locator('.canvas [role=option]'), pad: 22 });
  await app.picture('window');
}

/** What the right of the window says of a stream, down to a row with these words. */
export async function results(app, id, last, name, pad = 0) {
  await app.pick(id);
  const pane = app.page.locator('aside.inspector');
  const top = await pane.boundingBox();
  // The bottom of the row the words are in: of its value too, which may be taller.
  const bottom = await pane
    .getByText(last)
    .first()
    .evaluate((e) => {
      const all = [e, ...(e.closest('tr') ?? e.parentElement).children].map((x) => x.getBoundingClientRect());
      return Math.max(...all.filter((r) => r.top < all[0].bottom).map((r) => r.bottom));
    });
  await app.picture(name, { clip: { ...top, height: bottom + pad - top.y } });
}
