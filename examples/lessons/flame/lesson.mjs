// "How hot is a flame?": how its flowsheet, its numbers and its pictures are
// made. The steps are done in the application exactly as the lesson says; what
// they build must be examples/flame.toml.

import {
  addFeed,
  box,
  celsiusAndBar,
  change,
  close,
  diagram,
  drop,
  dropFeed,
  eachAlone,
  finished,
  newFlowsheet,
  results,
  section,
  type,
} from '../../../tools/lessons/steps.mjs';

/** Air's own table, so that its temperature is changed and not the fuel's. */
const hotAir = (text) => {
  const [before, after] = text.split('[feed.air]');
  return `${before}[feed.air]${change('T = "25 degC"', 'T = "300 degC"')(after)}`;
};

export const runs = {
  base: (text) => text,
  double: change('flow = "10 kmol/h"', 'flow = "20 kmol/h"'),
  hot: hotAir,
};

/** What reflux must refuse, and what it must say. */
export const refused = {
  short: { change: change('flow = "10 kmol/h"', 'flow = "9 kmol/h"'), says: 'needs more Oxygen' },
};

/** The chart's curve: the flame's temperature as more air goes in. */
const study = `
[study.air]
vary = [{ key = "feed.air.flow", values = ["9.524 kmol/h", ${Array.from({ length: 61 }, (_, i) => `"${(10 + i * 0.5).toFixed(1)} kmol/h"`).join(', ')}] }]
report = { flame = "(flame.T in degC)" }
`;
export const commands = {
  // Each gas alone, for the heat of burning and the heat capacities of the sum by hand.
  gases: {
    change: () => eachAlone(['methane', 'oxygen', 'nitrogen', 'carbon dioxide', 'water'], [24, 25, 26, 2000]),
    args: (path) => ['solve', path],
  },
  air: { change: (text) => text + study, args: (path) => ['study', path] },
  // The same gases at equilibrium, with the two that carbon dioxide and steam split into: how much
  // cooler a flame is when burning isn't complete. The reactor's temperature is found so that no heat is added.
  equilibrium: {
    change: () => `format = 9
[components]
names = ["methane", "oxygen", "nitrogen", "carbon dioxide", "water", "carbon monoxide", "hydrogen"]
[model]
equation = "PR"
[feed.fuel]
T = "25 degC"
P = "1 bar"
flow = "1 kmol/h"
mole_fractions = { methane = 1 }
[feed.air]
T = "25 degC"
P = "1 bar"
flow = "10 kmol/h"
mole_fractions = { oxygen = 0.21, nitrogen = 0.79 }
[unit.mixer1]
type = "mixer"
in = ["fuel", "air"]
out = "mixed"
[unit.reactor1]
type = "gibbs_reactor"
in = "mixed"
out = "flame"
T = "1900 degC"
[spec.adiabatic]
vary = "unit.reactor1.T"
between = ["1700 degC", "2100 degC"]
until = "reactor1.duty = 0 W"
`,
    args: (path) => ['solve', path],
  },
};

const gases = ['methane', 'oxygen', 'nitrogen', 'carbon dioxide', 'water'];

export async function walk(app, save) {
  const { page } = app;
  const blur = () => page.evaluate(() => document.activeElement?.blur());

  // Taller, so that the reactor's form is seen whole.
  await page.setViewportSize({ width: 1500, height: 960 });

  // 1. What burns, what it burns in, and what it makes.
  await newFlowsheet(
    app,
    gases.map((g) => [g, g[0].toUpperCase() + g.slice(1)]),
  );
  await celsiusAndBar(app);

  // 2. The reaction.
  await section(app, 'reactions').click();
  await page.getByRole('button', { name: 'Conversion', exact: true }).first().click();
  await page.getByRole('heading', { name: 'New conversion reaction' }).waitFor();
  for (const [gas, n] of [
    ['methane', '-1'],
    ['oxygen', '-2'],
    ['carbon dioxide', '1'],
    ['water', '2'],
  ])
    await page.getByRole('textbox', { name: `${gas}'s coefficient` }).fill(n);
  await page.locator('.verdict', { hasText: /Balanced$/ }).waitFor();
  await blur();
  await app.picture('reaction', {
    clip: await app.between(
      page.getByRole('heading', { name: 'New conversion reaction' }),
      page.locator('dl.quantities'),
      {
        left: 10,
        top: 6,
        right: -454, // the page is wider than its words
        bottom: 6,
      },
    ),
  });
  await page.getByRole('button', { name: 'Add', exact: true }).click();
  await page.getByRole('heading', { name: 'r1' }).waitFor();
  await app.still();

  // 3. The mixer.
  await diagram(app);
  let form = await drop(app, 'Mixer', 'mixer1', [0.4, 0.4]);
  await close(app, form);

  // 4. The burner.
  form = await drop(app, 'Conversion reactor', 'reactor1', [0.65, 0.4]);
  await form
    .getByRole('combobox', { name: /^Inlet/ })
    .first()
    .selectOption({ label: "mixer1's outlet" });
  await app.still();
  await type(app, form.getByPlaceholder('name its stream').first(), 'flame');
  await form.getByRole('combobox', { name: 'Add a reaction' }).selectOption({ label: 'r1' });
  await app.still();
  await type(app, form.getByRole('textbox', { name: 'Conversion' }), '1');
  await form.getByRole('combobox', { name: 'Heat', exact: true }).selectOption({ label: 'Adiabatic' });
  await app.still();
  await blur();
  await app.picture('reactor', { around: form, pad: 0 });
  await close(app, form);

  // 5. Methane and air.
  for (const [name, flow, fractions] of [
    ['fuel', '1', { 4: '1' }],
    ['air', '10', { 5: '0.21', 6: '0.79' }],
  ]) {
    const feed = await dropFeed(app, 'mixer1');
    await box(feed, 'Name').fill(name);
    await box(feed, 'Temperature').fill('25');
    await box(feed, 'Pressure').fill('1');
    await box(feed, 'Flow').fill(flow);
    for (const [i, x] of Object.entries(fractions)) await feed.locator('input').nth(Number(i)).fill(x);
    await app.picture(name, { around: feed, pad: 0 });
    await addFeed(app, feed);
  }

  // 6. The answer.
  await finished(app, save);
  await results(app, 'product:flame', 'Pressure', 'flame');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const air = async (T, flow) => {
    await app.press('Escape');
    await app.pick('feed:air');
    const form = page.getByRole('dialog', { name: "air's settings" });
    await form.waitFor();
    await box(form, 'Temperature').fill(T);
    await box(form, 'Flow').fill(flow);
    await form.getByRole('button', { name: 'Apply' }).click();
    await form.waitFor({ state: 'detached' });
  };
  await air('25', '20');
  await app.solved();
  seen.double = await app.csv();
  await air('300', '10');
  await app.solved();
  seen.hot = await app.csv();
  // Too little air: the reactor says so, in the results when it's clicked.
  await air('25', '9');
  await app.still();
  await app.press('Escape');
  await app.pick('unit:reactor1');
  const pane = page.locator('aside.inspector');
  await pane.getByText(/needs more Oxygen/i).waitFor();
  return seen;
}
