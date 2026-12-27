// "Design your own column": how its flowsheet, its numbers and its pictures are
// made. The steps are done in the application exactly as the lesson says; what
// they build must be examples/column-design.toml. Its last step opens the first
// column and gives it the design.

import {
  addFeed,
  box,
  celsiusAndBar,
  change,
  close,
  diagram,
  drop,
  flowsheet,
  layOut,
  newFlowsheet,
  results,
  type,
} from '../../../tools/lessons/steps.mjs';

/** The first column's flowsheet, which the last step opens from Help › Examples. */
const column = flowsheet('first-column');

const factor = (x) => change('reflux_factor = 1.3', `reflux_factor = ${x}`);
/** The first column with the design in it, the feed on a stage. */
const full = (stage) => () =>
  [
    change('stages = 20', 'stages = 22'),
    change('feed = 10', `feed = ${stage}`),
    change('reflux_ratio = 2', 'reflux_ratio = 1.45'),
  ].reduce((text, one) => one(text), column);

export const runs = {
  base: (text) => text,
  purer: change('recoveries = [0.99, 0.01]', 'recoveries = [0.999, 0.001]'),
  double: factor(2),
  full: full(13),
  moved: full(11),
};

/** What reflux must refuse, and what it must say. */
export const refused = { least: { change: factor(1), says: 'must be above 1' } };

/** The chart's curve: the stages at each multiple of the least reflux. */
export const factors = [1.03, 1.05, 1.1, 1.2, 1.5, 1.75, 2.5, 3, 4, 5];
export const commands = Object.fromEntries(
  factors.map((x) => [`by${Math.round(x * 100)}`, { change: factor(x), args: (path) => ['solve', path] }]),
);

export async function walk(app, save) {
  const { page } = app;
  await page.setViewportSize({ width: 1400, height: 960 });

  // 1. The mixture.
  await newFlowsheet(app, [
    ['propane', 'Propane'],
    ['n-butane', 'N-butane'],
  ]);
  await celsiusAndBar(app);

  // 2. The shortcut column.
  await diagram(app);
  const form = await drop(app, 'Shortcut column', 'shortcut1', [0.35, 0.3]);
  const choose = async (name, label) => {
    await form.getByRole('combobox', { name, exact: true }).selectOption({ label });
    await app.still();
  };
  await type(app, box(form, 'Distillate'), 'top');
  await type(app, box(form, 'Bottoms'), 'bottom');
  await choose('Light key', 'propane');
  await choose('Heavy key', 'n-butane');
  await type(app, box(form, 'Of it, to the distillate').first(), '0.99');
  await type(app, box(form, 'Of it, to the distillate').last(), '0.01');
  await type(app, box(form, 'Reflux over the least'), '1.3');
  await choose('Condenser', 'Total');
  await type(app, box(form, 'Pressure'), '10');
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('shortcut', { around: form, pad: 0 });
  await close(app, form);

  // 3. The feed, the first column's.
  const inlet = page.getByRole('button', { name: /^shortcut1's feed.*open$/ }).first();
  const palette = page.getByRole('button', { name: 'Feed', exact: true });
  await palette.scrollIntoViewIfNeeded(); // the columns are at the palette's end
  await app.drag(await app.middle(palette), await app.middle(inlet));
  const feed = page.getByRole('dialog', { name: 'New feed' });
  await feed.waitFor();
  if (!(await feed.innerText()).includes("to shortcut1's feed")) throw new Error("the feed isn't on the column");
  await box(feed, 'Temperature').fill('25');
  await box(feed, 'Pressure').fill('10');
  await box(feed, 'Flow').fill('100');
  await feed.locator('input').nth(4).fill('0.5');
  await feed.locator('input').nth(5).fill('0.5');
  await addFeed(app, feed);

  // 4. The design.
  await app.solved();
  await layOut(app);
  await save(await app.text());
  const sheet = await page.locator('.canvas').first().boundingBox();
  await page.mouse.click(sheet.x + sheet.width - 12, sheet.y + sheet.height - 12);
  await app.picture('drawing', { around: page.locator('.canvas [role=option]'), pad: 22 });
  await app.pick('unit:shortcut1');
  await app.picture('window');
  await results(app, 'unit:shortcut1', /^Bottom temperature/, 'results', 6);
  await app.press('Escape');
}

/** "Things to try", and the last step's column, done in the same window. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const set = async (field, value) => {
    await app.press('Escape');
    await app.pick('unit:shortcut1');
    const form = page.getByRole('dialog', { name: "shortcut1's settings" });
    await form.waitFor();
    for (const [f, v] of [field].flat().map((f, i) => [f, [value].flat()[i]])) await type(app, f(form), v);
    await close(app, form);
  };
  const light = (form) => box(form, 'Of it, to the distillate').first();
  const heavy = (form) => box(form, 'Of it, to the distillate').last();
  const over = (form) => box(form, 'Reflux over the least');
  await set([light, heavy], ['0.999', '0.001']);
  await app.solved();
  seen.purer = await app.csv();
  await set([light, heavy, over], ['0.99', '0.01', '2']);
  await app.solved();
  seen.double = await app.csv();
  await set(over, '1');
  await page.waitForTimeout(1500);
  const said = await page.evaluate(() => window.__reflux.solved?.message ?? '');
  if (!said.includes('must be above 1')) throw new Error(`the least reflux itself wasn't refused: ${said}`);
  await set(over, '1.3');
  await app.solved();

  // The last step: the first column opened from its page, with the design typed in.
  await page.getByRole('button', { name: 'Help' }).click();
  await page.getByRole('menuitem', { name: /^Examples/ }).click();
  await page.getByRole('button', { name: /^Your first distillation column/ }).click();
  await page.locator('.canvas [data-id="unit:column1"]').waitFor();
  await app.still();
  const solved = async () => {
    await page.waitForFunction(() => {
      const a = window.__reflux;
      const d = a.docs.at(-1);
      return a.solved?.uri === d.uri && a.solved.version === d.version && a.solved.status === 'solved' && !a.busy;
    });
    await app.still();
  };
  await app.pick('unit:column1');
  const form = page.getByRole('dialog', { name: "column1's settings" });
  await form.waitFor();
  await type(app, box(form, 'Stages'), '22');
  await type(app, box(form, "Feed's stage"), '13');
  await type(app, form.getByLabel('Its value', { exact: true }).first(), '1.45');
  await app.press('F5');
  await solved();
  seen.full = await app.csv();
  await type(app, box(form, "Feed's stage"), '11');
  await app.press('F5');
  await solved();
  seen.moved = await app.csv();
  return seen;
}
