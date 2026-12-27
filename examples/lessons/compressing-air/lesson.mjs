// "Compressing air": how its flowsheet, its numbers and its pictures are made.
// The steps are done in the application exactly as the lesson says; what they
// build must be examples/compressing-air.toml.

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

const perfect = change('efficiency = 0.75', 'efficiency = 1');

export const runs = {
  base: (text) => text,
  perfect,
  summer: change('T = "20 degC"', 'T = "40 degC"'),
  eight: change('outlet_P = "4 bar"', 'outlet_P = "8 bar"'),
};

/** The chart's curves: how hot the air leaves as the outlet pressure grows. */
const study = `
[study.pressure]
vary = [{ key = "unit.compressor1.outlet_P", values = [${Array.from({ length: 36 }, (_, i) => `"${(1.25 + i * 0.25).toFixed(2)} bar"`).join(', ')}] }]
report = { hot = "(compressed.T in degC)" }
`;
const air = `
[feed.air]
T = "20 degC"
P = "1 bar"
flow = "100 kg/h"`;
export const commands = {
  pressure: { change: (text) => text + study, args: (path) => ['study', path] },
  'pressure-perfect': { change: (text) => perfect(text) + study, args: (path) => ['study', path] },
  // To 8 bar in two steps of the same ratio, cooled to 20 °C between them.
  stages: {
    change: () => `format = 9
[components]
names = ["nitrogen", "oxygen"]
[model]
equation = "PR"${air}
mole_fractions = { nitrogen = 0.79, oxygen = 0.21 }
[unit.first]
type = "compressor"
in = "air"
out = "warm"
outlet_P = "2.8284 bar"
efficiency = 0.75
[unit.cooler]
type = "heater"
in = "warm"
out = "cool"
outlet_T = "20 degC"
[unit.second]
type = "compressor"
in = "cool"
out = "compressed"
outlet_P = "8 bar"
efficiency = 0.75
`,
    args: (path) => ['solve', path],
  },
  // Air with its argon, which the lesson counts as nitrogen.
  argon: {
    change: (text) =>
      change(
        'names = ["nitrogen", "oxygen"]',
        'names = ["nitrogen", "oxygen", "argon"]',
      )(change('{ nitrogen = 0.79, oxygen = 0.21 }', '{ nitrogen = 0.781, oxygen = 0.2095, argon = 0.0095 }')(text)),
    args: (path) => ['solve', path],
  },
  // The same weight of water, raised as far by a pump as good as the compressor.
  pump: {
    change: () => `format = 9
[components]
names = ["water"]
[model]
equation = "IAPWS-95"${air}
mole_fractions = { water = 1 }
[unit.pump1]
type = "pump"
in = "air"
out = "pumped"
outlet_P = "4 bar"
efficiency = 0.75
`,
    args: (path) => ['solve', path],
  },
};

export async function walk(app, save) {
  const { page } = app;

  // 1. Air's two gases, on the model reflux starts with.
  await newFlowsheet(app, [
    ['nitrogen', 'Nitrogen'],
    ['oxygen', 'Oxygen'],
  ]);
  await celsiusAndBar(app);

  // 2. The compressor.
  await diagram(app);
  const form = await drop(app, 'Compressor', 'compressor1', [0.4, 0.4]);
  await type(app, form.getByPlaceholder('name its stream').first(), 'compressed');
  await type(app, box(form, 'Outlet pressure'), '4');
  await type(app, box(form, 'Efficiency'), '0.75');
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('compressor', { around: form, pad: 0 });
  await app.press('Escape');

  // 3. The air.
  const feed = await dropFeed(app, 'compressor1');
  await box(feed, 'Name').fill('air');
  await box(feed, 'Temperature').fill('20');
  await box(feed, 'Pressure').fill('1');
  await box(feed, 'Flow').fill('100');
  await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
  const boxes = feed.locator('input');
  await boxes.nth(4).fill('0.79');
  await boxes.nth(5).fill('0.21');
  await app.picture('air', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 4. The answer: the compressor's power, then the air that leaves.
  await finished(app, save);
  await results(app, 'unit:compressor1', /5\.316/, 'power', 6);
  await app.press('Escape');
  await results(app, 'product:compressed', 'Pressure', 'compressed');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const form = page.getByRole('dialog', { name: "compressor1's settings" });
  const set = async (name, value) => {
    if (!(await form.isVisible())) await app.pick('unit:compressor1');
    await form.waitFor();
    await type(app, box(form, name), value);
  };
  /** The lesson reads the power in the results at the right. */
  const solved = async (name, kW) => {
    await app.solved();
    seen[name] = await app.csv();
    if (!(await form.isVisible())) await app.pick('unit:compressor1');
    const said = await page.locator('aside.inspector').innerText();
    if (!said.includes(kW)) throw new Error(`not ${kW} kW in the compressor's results: ${said}`);
  };
  /** The air that comes in, at another temperature. */
  const warm = async (T) => {
    await app.press('Escape');
    await app.pick('feed:air');
    const feed = page.getByRole('dialog', { name: "air's settings" });
    await feed.waitFor();
    await box(feed, 'Temperature').fill(T);
    await feed.getByRole('button', { name: 'Apply' }).click();
    await feed.waitFor({ state: 'detached' });
  };
  await set('Efficiency', '1');
  await solved('perfect', '3.98');

  await set('Efficiency', '0.75');
  await warm('40');
  await solved('summer', '5.67');

  await warm('20');
  await set('Outlet pressure', '8');
  await solved('eight', '8.86');
  return seen;
}
