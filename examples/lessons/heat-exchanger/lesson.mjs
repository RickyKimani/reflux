// "Cooling hot water with cold water": how its flowsheet, its numbers and its
// pictures are made. The steps are done in the application exactly as the
// lesson says; what they build must be examples/heat-exchanger.toml.

import {
  addFeed,
  box,
  celsiusAndBar,
  change,
  diagram,
  drop,
  dropFeed,
  finished,
  newFlowsheet,
  results,
  type,
  waterModel,
} from '../../../tools/lessons/steps.mjs';

const outlet = 'hot_outlet_T = "40 degC"';

export const runs = {
  base: (text) => text,
  near: change(outlet, 'hot_outlet_T = "22 degC"'),
  same: change(outlet, 'hot_outlet_T = "44 degC"\nflow = "co"'),
};

/** What reflux must refuse, and what it must say. */
export const refused = {
  colder: { change: change(outlet, 'hot_outlet_T = "15 degC"'), says: 'what would cool it' },
  cocurrent: { change: change(outlet, 'hot_outlet_T = "40 degC"\nflow = "co"'), says: 'temperatures cross' },
};

export const commands = {
  // Water halfway between 90 and 40 °C, for the sums by hand.
  water: { args: () => ['water', 'T=65degC', 'P=1bar'] },
};

export async function walk(app, save) {
  const { page } = app;

  // 1. Water, by its own model.
  await newFlowsheet(app, [['water', 'Water']]);
  await celsiusAndBar(app);
  await waterModel(app);

  // 2. The heat exchanger.
  await diagram(app);
  const form = await drop(app, 'Heat exchanger', 'exchanger1', [0.4, 0.4]);
  const names = form.getByPlaceholder('name its stream');
  if ((await names.count()) !== 2) throw new Error(`${await names.count()} outlets to name`);
  await type(app, names.nth(0), 'cooled');
  await type(app, form.getByRole('textbox', { name: /^Cold outlet/ }).first(), 'warmed');
  await type(app, box(form, 'Hot outlet temperature'), '40');
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('exchanger', { around: form, pad: 0 });
  await app.press('Escape');

  // 3. The waste water and the fresh.
  for (const [name, side, T, flow] of [
    ['waste', 'hot', '90', '1000'],
    ['fresh', 'cold', '20', '2000'],
  ]) {
    const feed = await dropFeed(app, 'exchanger1', side);
    await box(feed, 'Name').fill(name);
    await box(feed, 'Temperature').fill(T);
    await box(feed, 'Pressure').fill('1');
    await box(feed, 'Flow').fill(flow);
    await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
    await app.picture(name, { around: feed, pad: 0 });
    await addFeed(app, feed);
  }

  // 4. The answer.
  await finished(app, save);
  await results(app, 'unit:exchanger1', /^P,/, 'answer');
  // The lesson says reflux draws the temperatures too.
  await page.getByText('Plot: exchanger1 profile').click();
  const plot = page.locator('svg').filter({ hasText: 'duty / kW' }).first();
  await plot.waitFor();
  await diagram(app);
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const form = page.getByRole('dialog', { name: "exchanger1's settings" });
  const open = async () => {
    if (!(await form.isVisible())) await app.pick('unit:exchanger1');
    await form.waitFor();
  };
  /** Refused: the window says why. */
  const refusal = (words) => page.locator('aside.inspector').getByText(words).first().waitFor();
  await open();
  await type(app, box(form, 'Hot outlet temperature'), '22');
  await app.solved();
  seen.near = await app.csv();

  await open();
  await type(app, box(form, 'Hot outlet temperature'), '15');
  await refusal(/asked for at 15 degC.* what would cool it comes in at 20 degC/);

  await open();
  await type(app, box(form, 'Hot outlet temperature'), '40');
  await app.solved();
  await open();
  await form.getByRole('combobox', { name: 'Flow', exact: true }).selectOption({ label: 'Cocurrent' });
  await refusal(/temperatures cross.* the hot side at 40 degC/);
  await open();
  await type(app, box(form, 'Hot outlet temperature'), '44');
  await app.solved();
  seen.same = await app.csv();
  return seen;
}
