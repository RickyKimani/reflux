// "Compressing air in two steps": how its flowsheet, its numbers and its
// pictures are made. The steps are done in the application exactly as the
// lesson says; what they build must be examples/two-steps.toml.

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

const middle = (bar) => change('outlet_P = "2.83 bar"', `outlet_P = "${bar} bar"`);

export const runs = {
  base: (text) => text,
  four: middle(4),
  forty: change('outlet_T = "20 degC"', 'outlet_T = "40 degC"'),
  double: middle(2),
};

/** The chart's curve: both compressors' power as the pressure between them changes. */
const study = `
[study.middle]
vary = [{ key = "unit.compressor1.outlet_P", values = [${Array.from({ length: 34 }, (_, i) => `"${(1.2 + i * 0.2).toFixed(1)} bar"`).join(', ')}] }]
report = { both = "compressor1.work + compressor2.work" }
`;

/** The same air through other units: each [type, name, setting], one after the other. */
const line =
  (...units) =>
  () => `format = 9
[components]
names = ["nitrogen", "oxygen"]
[model]
equation = "PR"
[feed.air]
T = "20 degC"
P = "1 bar"
flow = "100 kg/h"
mole_fractions = { nitrogen = 0.79, oxygen = 0.21 }
${units
  .map(
    ([kind, name, setting], i) => `[unit.${name}]
type = "${kind}"
in = "${i ? units[i - 1][1] + '_out' : 'air'}"
out = "${name}_out"
${setting}
`,
  )
  .join('')}`;
const squeeze = (name, bar, efficiency = 0.75) => [
  'compressor',
  name,
  `outlet_P = "${bar} bar"\nefficiency = ${efficiency}`,
];
const cool = (name) => ['heater', name, 'outlet_T = "20 degC"'];
const solve = (path) => ['solve', path];
export const commands = {
  middle: { change: (text) => text + study, args: (path) => ['study', path] },
  one: { change: line(squeeze('compressor1', 8)), args: solve },
  perfect: { change: line(squeeze('compressor1', 2.83, 1)), args: solve },
  three: {
    change: line(
      squeeze('compressor1', 2),
      cool('cooler1'),
      squeeze('compressor2', 4),
      cool('cooler2'),
      squeeze('compressor3', 8),
    ),
    args: solve,
  },
};

/** The inlet of a unit just dropped, joined to another unit's open outlet. */
async function join(app, form, outlet) {
  await form
    .getByRole('combobox', { name: /^Inlet/ })
    .first()
    .selectOption({ label: outlet });
  await app.still();
  const text = await app.text();
  if (text.split('_out1"').length < 3) throw new Error(`${outlet} wasn't joined`);
}

export async function walk(app, save) {
  const { page } = app;
  const blur = () => page.evaluate(() => document.activeElement?.blur());

  // 1. Air, as in "Compressing air".
  await newFlowsheet(app, [
    ['nitrogen', 'Nitrogen'],
    ['oxygen', 'Oxygen'],
  ]);
  await celsiusAndBar(app);

  // 2. The first compressor.
  await diagram(app);
  let form = await drop(app, 'Compressor', 'compressor1', [0.25, 0.4]);
  await type(app, box(form, 'Outlet pressure'), '2.83');
  await type(app, box(form, 'Efficiency'), '0.75');
  await blur();
  await app.picture('first', { around: form, pad: 0 });
  await app.press('Escape');

  // 3. The cooler.
  form = await drop(app, 'Heater or cooler', 'heater1', [0.45, 0.4]);
  await join(app, form, "compressor1's outlet");
  await type(app, box(form, 'Outlet temperature'), '20');
  await blur();
  await app.picture('cooler', { around: form, pad: 0 });
  await app.press('Escape');

  // 4. The second compressor.
  form = await drop(app, 'Compressor', 'compressor2', [0.65, 0.4]);
  await join(app, form, "heater1's outlet");
  await type(app, form.getByPlaceholder('name its stream').first(), 'compressed');
  await type(app, box(form, 'Outlet pressure'), '8');
  await type(app, box(form, 'Efficiency'), '0.75');
  await blur();
  await app.picture('second', { around: form, pad: 0 });
  await app.press('Escape');

  // 5. The air.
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

  // 6. The answer.
  await finished(app, save);
  const pane = page.locator('aside.inspector');
  const table = page.locator('table').filter({ hasText: 'vapour fraction' }).first();
  const row = (name) => table.locator('tr').filter({ hasText: name }).first();
  const energies = await app.between(
    pane.getByText('Energy of the flowsheet'),
    pane.locator('tr', { hasText: 'compressor2' }),
    {
      top: -6,
      bottom: 1,
    },
  );
  const { x, width } = await pane.boundingBox();
  await app.picture('energy', { clip: { ...energies, x: x + 1, width: width - 1 } });
  await app.picture('streams', {
    clip: await app.between(table.locator('tr').first(), row(/^\s*P\s*bar/), { bottom: 1 }),
  });
  // The drawing is wider than its part of the window: its picture in a wider one.
  await page.setViewportSize({ width: 1500, height: 760 });
  await app.still();
  await app.picture('drawing', { around: page.locator('.canvas [role=option]'), pad: 22 });
  await page.setViewportSize({ width: 1200, height: 760 });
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
  /** The lesson reads the powers in the results at the right. */
  const solved = async (name, ...kW) => {
    await app.solved();
    seen[name] = await app.csv();
    const said = await page.locator('aside.inspector').innerText();
    for (const p of kW) if (!said.includes(p)) throw new Error(`not ${p} kW in the results: ${said}`);
  };
  await set('compressor1', 'Outlet pressure', '4');
  await solved('four', '5.3163', '2.3945');
  await set('compressor1', 'Outlet pressure', '2.83');
  await set('heater1', 'Outlet temperature', '40');
  await solved('forty', '3.7871', '4.0406');
  await set('heater1', 'Outlet temperature', '20');
  await set('compressor1', 'Outlet pressure', '2');
  await solved('double', '2.3968');
  return seen;
}
