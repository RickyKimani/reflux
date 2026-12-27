// "How a fridge gets cold": how its flowsheet, its numbers and its pictures are
// made. The steps are done in the application exactly as the lesson says; what
// they build must be examples/cold-valve.toml.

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
} from '../../../tools/lessons/steps.mjs';

const warm = (T) => change('T = "30 degC"', `T = "${T} degC"`);

export const runs = {
  base: (text) => text,
  one: change('outlet_P = "2.5 bar"', 'outlet_P = "1 bar"'),
  twenty: warm(20),
  gas: warm(60),
};

/** The chart's curve: where propane boils, at each pressure, on the lesson's model. */
const boils = `
[study.boils]
vary = [{ key = "feed.liquid.P", values = [${Array.from({ length: 55 }, (_, i) => `"${(0.5 + i * 0.25).toFixed(2)} bar"`).join(', ')}] }]
report = { boils = "(liquid.T in degC)" }
`;
export const commands = {
  boils: {
    change: (text) =>
      change('outlet_P = "2.5 bar"', 'outlet_P = "0.4 bar"')(change('T = "30 degC"', 'vapour_fraction = 0')(text)) +
      boils,
    args: (path) => ['study', path],
  },
};

export async function walk(app, save) {
  const { page } = app;

  // 1. Propane, on the model reflux starts with.
  await newFlowsheet(app, [['propane', 'Propane']]);
  await celsiusAndBar(app);

  // 2. The valve.
  await diagram(app);
  const form = await drop(app, 'Valve', 'valve1', [0.45, 0.4]);
  await type(app, form.getByPlaceholder('name its stream').first(), 'cold');
  await type(app, box(form, 'Outlet pressure'), '2.5');
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('valve', { around: form, pad: 0 });
  await app.press('Escape');

  // 3. The propane.
  const feed = await dropFeed(app, 'valve1');
  await box(feed, 'Name').fill('liquid');
  await box(feed, 'Temperature').fill('30');
  await box(feed, 'Pressure').fill('12');
  await box(feed, 'Flow').fill('100');
  await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
  await app.picture('liquid', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 4. The answer.
  await finished(app, save);
  await results(app, 'product:cold', 'Vapour fraction', 'cold');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const valve = page.getByRole('dialog', { name: "valve1's settings" });
  const to = async (bar) => {
    await app.press('Escape');
    if (!(await valve.isVisible())) await app.pick('unit:valve1');
    await valve.waitFor();
    await type(app, box(valve, 'Outlet pressure'), bar);
  };
  /** The propane that goes in, at another temperature. */
  const feed = async (T) => {
    await app.press('Escape');
    await app.pick('feed:liquid');
    const form = page.getByRole('dialog', { name: "liquid's settings" });
    await form.waitFor();
    await box(form, 'Temperature').fill(T);
    await form.getByRole('button', { name: 'Apply' }).click();
    await form.waitFor({ state: 'detached' });
  };
  const solved = async (name) => {
    await app.solved();
    seen[name] = await app.csv();
  };
  await to('1');
  await solved('one');
  await to('2.5');
  await feed('20');
  await solved('twenty');
  await feed('60');
  await solved('gas');
  return seen;
}
