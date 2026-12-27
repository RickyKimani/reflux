// "Why distilling gets stuck": how its plot, its flowsheet, its numbers and its
// pictures are made. The steps are done in the application exactly as the
// lesson says; what they build must be examples/boiling-diagram.toml.

import {
  addFeed,
  box,
  celsiusAndBar,
  change,
  close,
  diagram,
  drop,
  dropFeed,
  finished,
  newFlowsheet,
  results,
  section,
  type,
} from '../../../tools/lessons/steps.mjs';

const wine = '{ ethanol = 0.04, water = 0.96 }';
const drum = (line) => change('liquid = "left"\nT = "94 degC"', `liquid = "left"\n${line}`);

export const runs = {
  base: (text) => text,
  again: (text) => drum('T = "84 degC"')(change(wine, '{ ethanol = 0.21, water = 0.79 }')(text)),
  stuck: (text) => drum('duty = "800 kW"')(change(wine, '{ ethanol = 0.87, water = 0.13 }')(text)),
};

const plotted = (a, b, at) => (path) => ['envelope', path, '--binary', a, b, '--at', at];
export const commands = {
  plot: { args: plotted('ethanol', 'water', '1 bar') },
  // Another pair, which never gets stuck.
  methanol: {
    change: () => 'format = 9\n[components]\nnames = ["methanol", "water"]\n[model]\nliquid = "NRTL"\n',
    args: plotted('methanol', 'water', '1 bar'),
  },
};

/** The plot's line of news once it's traced: its points and its azeotropes. */
async function traced(app, says) {
  const status = app.page.locator('.plotdoc [role=status]');
  await status.filter({ hasText: says }).waitFor({ timeout: 20000 });
  await app.still();
}

/** New plot… filled in as the lesson says. */
async function newPlot(app, at, picture) {
  const { page } = app;
  await page.getByRole('tab', { name: /^Plots/ }).click();
  await page.getByRole('button', { name: 'New plot…' }).click();
  const dialog = page.getByRole('dialog', { name: 'New plot' });
  await dialog.getByRole('radio', { name: /^Binary diagram/ }).click();
  await dialog.getByRole('textbox', { name: 'At' }).fill(at);
  await app.still();
  if (picture) await app.picture(picture, { around: dialog, pad: 0 });
  await dialog.getByRole('button', { name: 'Add plot' }).click();
  await dialog.waitFor({ state: 'detached' });
}

async function activity(app) {
  const { page } = app;
  await section(app, 'models').click();
  await page.getByRole('radio', { name: 'Activity coefficients', exact: true }).click();
  const liquid = page.getByRole('combobox', { name: 'Liquid', exact: true });
  await liquid.waitFor();
  if ((await liquid.locator('option:checked').innerText()).trim() !== 'NRTL')
    throw new Error('the liquid isn’t NRTL to begin with');
  await app.still();
}

export async function walk(app, save) {
  const { page } = app;
  await page.setViewportSize({ width: 1400, height: 960 });

  // 1. The compounds and the model.
  await newFlowsheet(app, [
    ['ethanol', 'Ethanol'],
    ['water', 'Water'],
  ]);
  await celsiusAndBar(app);
  await activity(app);

  // 2. The plot.
  await newPlot(app, '1 bar', 'new-plot');
  await traced(app, /1 azeotrope/);
  // A narrower window for its picture, so its words stay big enough to read.
  await page.setViewportSize({ width: 1240, height: 770 });
  await app.still();
  await app.picture('plot', { around: page.locator('.plotdoc figure svg[role=img]').first(), pad: 0 });
  await page.setViewportSize({ width: 1400, height: 960 });
  await app.still();

  // 3. The still.
  await diagram(app);
  const form = await drop(app, 'Flash drum', 'drum1', [0.4, 0.4]);
  await type(app, box(form, 'Vapour outlet'), 'spirit');
  await type(app, box(form, 'Liquid outlet'), 'left');
  await type(app, box(form, 'Temperature'), '94');
  await type(app, box(form, 'Pressure'), '1');
  await close(app, form);

  // 4. The wine.
  const feed = await dropFeed(app, 'drum1');
  await box(feed, 'Name').fill('wine');
  await box(feed, 'Temperature').fill('25');
  await box(feed, 'Pressure').fill('1');
  await box(feed, 'Flow').fill('100');
  await feed.locator('input').nth(4).fill('0.04');
  await feed.locator('input').nth(5).fill('0.96');
  await app.picture('wine', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 5. The answer.
  await finished(app, save);
  await results(app, 'product:spirit', 'water', 'spirit', 6);
  await app.press('Escape');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const boil = async (ethanol, water, set) => {
    await app.press('Escape');
    await app.pick('feed:wine');
    const feed = page.getByRole('dialog', { name: "wine's settings" });
    await feed.waitFor();
    const all = feed.locator('input.num');
    await all.nth(-2).fill(ethanol);
    await all.nth(-1).fill(water);
    await feed.getByRole('button', { name: 'Apply' }).click(); // a feed's × drops what was typed
    await feed.waitFor({ state: 'detached' });
    await app.still();
    if (!(await app.text()).includes(`ethanol = ${ethanol}, `)) throw new Error(`the feed didn't take ${ethanol}`);
    await app.pick('unit:drum1');
    const form = page.getByRole('dialog', { name: "drum1's settings" });
    await form.waitFor();
    await set(form);
    await close(app, form);
    await app.press('F5');
    await app.solved();
  };
  await boil('0.21', '0.79', (form) => type(app, box(form, 'Temperature'), '84'));
  seen.again = await app.csv();
  await boil('0.87', '0.13', async (form) => {
    await form.getByRole('combobox', { name: 'Given by' }).selectOption({ label: 'Heat added' });
    await app.still();
    await type(app, box(form, 'Heat added'), '800');
  });
  seen.stuck = await app.csv();
  // Another pair in a flowsheet of its own: its lines meet at the ends alone.
  await page.getByRole('tab', { name: 'Start', exact: true }).click();
  await newFlowsheet(app, [
    ['methanol', 'Methanol'],
    ['water', 'Water'],
  ]);
  await activity(app);
  await newPlot(app, '1 bar');
  await traced(app, /0 azeotropes/);
  return seen;
}
