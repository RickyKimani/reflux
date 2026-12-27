// "A steam power cycle": how its flowsheet, its numbers and its pictures are
// made. The steps are done in the application exactly as the lesson says; what
// they build must be examples/steam-power.toml.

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
  join,
  newFlowsheet,
  type,
  waterModel,
} from '../../../tools/lessons/steps.mjs';

export const runs = {
  base: (text) => text,
  vent: change('outlet_P = "0.1 bar"', 'outlet_P = "1 bar"'),
  hotter: change('outlet_T = "500 degC"', 'outlet_T = "600 degC"'),
  perfect: change('efficiency = 0.85', 'efficiency = 1'),
};

// The chart: water's entropy as a boiling liquid and as dry steam, and along
// the boiler at 60 bar, each a feed of one flowsheet that only mixes them.
const temperatures = [0.01, ...Array.from({ length: 18 }, (_, i) => 20 * (i + 1)), 370, 373, 373.9];
const states = {
  ...Object.fromEntries(temperatures.map((t, i) => [`l${i}`, `T = "${t} degC"\nvapour_fraction = 0`])),
  ...Object.fromEntries(temperatures.map((t, i) => [`g${i}`, `T = "${t} degC"\nvapour_fraction = 1`])),
  ...Object.fromEntries([50, 100, 150, 200, 250, 270].map((t, i) => [`b${i}`, `T = "${t} degC"\nP = "60 bar"`])),
  b6: 'P = "60 bar"\nvapour_fraction = 0',
  b7: 'P = "60 bar"\nvapour_fraction = 1',
  ...Object.fromEntries([280, 300, 350, 400, 450, 500].map((t, i) => [`b${i + 8}`, `T = "${t} degC"\nP = "60 bar"`])),
};
const chart = () => `format = 9
[components]
names = ["water"]
[model]
equation = "IAPWS-95"
${Object.entries(states)
  .map(([name, state]) => `[feed.${name}]\n${state}\nflow = "1 mol/s"\nmole_fractions = { water = 1 }\n`)
  .join('')}[unit.mixer1]
type = "mixer"
in = [${Object.keys(states)
  .map((n) => `"${n}"`)
  .join(', ')}]
out = "all"
`;
export const commands = {
  chart: { change: chart, args: (path) => ['solve', path] },
  // The steam table's numbers for the sums by hand, by IF97.
  hot: { args: () => ['water', 'T=500degC', 'P=60bar', '--if97'] },
  liquid: { args: () => ['water', 'P=0.1bar', 'x=0', '--if97'] },
  vapour: { args: () => ['water', 'P=0.1bar', 'x=1', '--if97'] },
};

export async function walk(app, save) {
  const { page } = app;
  const shown = async (name, form) => {
    await page.evaluate(() => document.activeElement?.blur());
    await app.picture(name, { around: form, pad: 0 });
    await close(app, form);
  };
  // Four units side by side need a wider drawing than the window the other lessons use.
  await page.setViewportSize({ width: 1500, height: 760 });

  // 1. Water, on its own model.
  await newFlowsheet(app, [['water', 'Water']]);
  await celsiusAndBar(app);
  await waterModel(app);

  // 2. The pump.
  await diagram(app);
  let form = await drop(app, 'Pump', 'pump1', [0.28, 0.4]);
  await type(app, box(form, 'Outlet pressure'), '60');
  await type(app, box(form, 'Efficiency'), '0.75');
  await shown('pump', form);

  // 3. The boiler.
  form = await drop(app, 'Heater or cooler', 'heater1', [0.44, 0.4]);
  await join(app, form, "pump1's outlet");
  await type(app, box(form, 'Outlet temperature'), '500');
  await shown('boiler', form);

  // 4. The turbine.
  form = await drop(app, 'Expander, turbine', 'expander1', [0.6, 0.4]);
  await join(app, form, "heater1's outlet");
  await type(app, box(form, 'Outlet pressure'), '0.1');
  await type(app, box(form, 'Efficiency'), '0.85');
  await shown('turbine', form);

  // 5. The condenser.
  form = await drop(app, 'Heater or cooler', 'heater2', [0.76, 0.4]);
  await join(app, form, "expander1's outlet");
  await type(app, form.getByPlaceholder('name its stream').first(), 'back');
  await type(app, box(form, 'Outlet temperature'), '45');
  await shown('condenser', form);

  // 6. The water.
  const feed = await dropFeed(app, 'pump1');
  await box(feed, 'Name').fill('condensate');
  await box(feed, 'Temperature').fill('45');
  await box(feed, 'Pressure').fill('0.1');
  await box(feed, 'Flow').fill('10000');
  await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
  await app.picture('condensate', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 7. The answer.
  await finished(app, save);
  const pane = page.locator('aside.inspector');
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
  const table = page.locator('table').filter({ hasText: 'vapour fraction' }).first();
  await app.picture('streams', {
    clip: await app.between(
      table.locator('tr').first(),
      table.locator('tr').filter({ hasText: 'vapour fraction' }).first(),
      { bottom: 1 },
    ),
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
  const solved = async (name) => {
    await app.press('F5');
    await app.solved();
    seen[name] = await app.csv();
  };
  await set('expander1', 'Outlet pressure', '1');
  await solved('vent');
  await set('expander1', 'Outlet pressure', '0.1');
  await set('heater1', 'Outlet temperature', '600');
  await solved('hotter');
  await set('heater1', 'Outlet temperature', '500');
  await set('expander1', 'Efficiency', '1');
  await solved('perfect');
  return seen;
}
