// "Building a whole fridge": how its flowsheet, its numbers and its pictures
// are made. The steps are done in the application exactly as the lesson says;
// what they build must be examples/fridge.toml.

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
  type,
} from '../../../tools/lessons/steps.mjs';

const cooler = change('outlet_T = "30 degC"', 'outlet_T = "40 degC"');

export const runs = {
  base: (text) => text,
  fridge: change('outlet_P = "2.5 bar"', 'outlet_P = "4.5 bar"'),
  perfect: change('efficiency = 0.75', 'efficiency = 1'),
  hot: cooler,
};

/** The chart's two lines: propane's enthalpy as a boiling liquid, and once it's all gas. */
const edge = (fraction) => () => `format = 9
[components]
names = ["propane"]
[model]
equation = "PR"
[feed.edge]
vapour_fraction = ${fraction}
P = "12 bar"
flow = "100 kg/h"
mole_fractions = { propane = 1 }
[unit.valve1]
type = "valve"
in = "edge"
out = "out"
outlet_P = "0.4 bar"
[study.edge]
vary = [{ key = "feed.edge.P", values = [${Array.from({ length: 53 }, (_, i) => `"${(1 + i * 0.25).toFixed(2)} bar"`).join(', ')}] }]
report = { h = "edge.h", T = "(edge.T in degC)" }
`;
export const commands = {
  liquid: { change: edge(0), args: (path) => ['study', path] },
  vapour: { change: edge(1), args: (path) => ['study', path] },
  // A hot kitchen's fridge: the propane squeezed further, so that it can still turn to liquid at 40 °C.
  squeezed: {
    change: (text) =>
      change(
        'outlet_P = "12 bar"',
        'outlet_P = "15 bar"',
      )(change('\nP = "12 bar"', '\nP = "15 bar"')(change('\nT = "30 degC"', '\nT = "40 degC"')(cooler(text)))),
    args: (path) => ['solve', path],
  },
};

/** The inlet of a unit just dropped, joined to another unit's open outlet. */
async function join(app, form, outlet) {
  await form
    .getByRole('combobox', { name: /^Inlet/ })
    .first()
    .selectOption({ label: outlet });
  await app.still();
  const stream = `${outlet.split("'")[0]}_out1`;
  if ((await app.text()).split(`"${stream}"`).length !== 3) throw new Error(`${outlet} wasn't joined`);
}

export async function walk(app, save) {
  const { page } = app;
  const shown = async (name, form) => {
    await page.evaluate(() => document.activeElement?.blur());
    await app.picture(name, { around: form, pad: 0 });
    await app.press('Escape');
  };
  // Four units side by side need a wider drawing than the window the other lessons use.
  await page.setViewportSize({ width: 1500, height: 760 });

  // 1. Propane, on the model reflux starts with.
  await newFlowsheet(app, [['propane', 'Propane']]);
  await celsiusAndBar(app);

  // 2. The valve.
  await diagram(app);
  let form = await drop(app, 'Valve', 'valve1', [0.28, 0.4]);
  await type(app, box(form, 'Outlet pressure'), '2.5');
  await shown('valve', form);

  // 3. The cold space.
  form = await drop(app, 'Heater or cooler', 'heater1', [0.44, 0.4]);
  await join(app, form, "valve1's outlet");
  await form.getByRole('combobox', { name: 'Given by' }).selectOption({ label: 'Outlet vapour fraction' });
  await type(app, box(form, 'Outlet vapour fraction'), '1');
  await shown('cold', form);

  // 4. The compressor.
  form = await drop(app, 'Compressor', 'compressor1', [0.6, 0.4]);
  await join(app, form, "heater1's outlet");
  await type(app, box(form, 'Outlet pressure'), '12');
  await type(app, box(form, 'Efficiency'), '0.75');
  await shown('compressor', form);

  // 5. The cooler.
  form = await drop(app, 'Heater or cooler', 'heater2', [0.76, 0.4]);
  await join(app, form, "compressor1's outlet");
  await type(app, form.getByPlaceholder('name its stream').first(), 'back');
  await type(app, box(form, 'Outlet temperature'), '30');
  await shown('cooler', form);

  // 6. The propane.
  const feed = await dropFeed(app, 'valve1');
  await box(feed, 'Name').fill('liquid');
  await box(feed, 'Temperature').fill('30');
  await box(feed, 'Pressure').fill('12');
  await box(feed, 'Flow').fill('100');
  await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
  await app.picture('liquid', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 7. The answer.
  await finished(app, save);
  const pane = page.locator('aside.inspector');
  const table = page.locator('table').filter({ hasText: 'vapour fraction' }).first();
  const row = (name) => table.locator('tr').filter({ hasText: name }).first();
  const energies = await app.between(
    pane.getByText('Energy of the flowsheet'),
    pane.locator('tr', { hasText: 'heater2' }),
    {
      top: -6,
      bottom: 1,
    },
  );
  const { x, width } = await pane.boundingBox();
  await app.picture('energy', { clip: { ...energies, x: x + 1, width: width - 1 } });
  await app.picture('streams', {
    clip: await app.between(table.locator('tr').first(), row('vapour fraction'), { bottom: 1 }),
  });
  // The drawing is wider than its part of the window: its picture in a wider one.
  await page.setViewportSize({ width: 1800, height: 760 });
  await app.still();
  await app.picture('drawing', { around: page.locator('.canvas [role=option]'), pad: 22 });
  await page.setViewportSize({ width: 1500, height: 760 });
  await app.still();
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const set = async (unit, name, value) => {
    const form = page.getByRole('dialog', { name: `${unit}'s settings` });
    if (!(await form.isVisible())) {
      await app.press('Escape');
      await app.pick(`unit:${unit}`);
    }
    await form.waitFor();
    await type(app, box(form, name), value);
  };
  /** The lesson reads the heat and the power in the results at the right. */
  const solved = async (name, ...kW) => {
    await app.solved();
    seen[name] = await app.csv();
    const said = await page.locator('aside.inspector').innerText();
    for (const p of kW) if (!said.includes(p)) throw new Error(`not ${p} kW in the results: ${said}`);
  };
  await set('valve1', 'Outlet pressure', '4.5');
  await solved('fridge', '8.1649', '1.6948');
  await set('valve1', 'Outlet pressure', '2.5');
  await set('compressor1', 'Efficiency', '1');
  await solved('perfect', '7.5721', '2.0402');
  await set('compressor1', 'Efficiency', '0.75');
  await set('heater2', 'Outlet temperature', '40');
  await solved('hot', '2.7203');
  return seen;
}
