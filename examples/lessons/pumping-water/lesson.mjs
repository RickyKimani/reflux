// "Pumping water up to a tank": how its flowsheet, its numbers and its pictures
// are made. The steps are done in the application exactly as the lesson says;
// what they build must be examples/pumping-water.toml.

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

const rise = 'delta_P = "2 bar"';

export const runs = {
  base: (text) => text,
  half: change('efficiency = 0.7', 'efficiency = 0.5'),
  twice: change(rise, 'delta_P = "4 bar"'),
  motor: change(rise, 'delta_P = "2.52 bar"'),
  // A perfect pump, for the sums and the chart.
  perfect: change('efficiency = 0.7', 'efficiency = 1'),
};

/** The chart's curve: the pump's power as its efficiency grows. */
const study = `
[study.efficiency]
vary = [{ key = "unit.pump1.efficiency", values = [${Array.from({ length: 36 }, (_, i) => (0.3 + i * 0.02).toFixed(2)).join(', ')}] }]
report = { power = "pump1.work" }
`;
export const commands = {
  efficiency: { change: (text) => text + study, args: (path) => ['study', path] },
  water: { args: () => ['water', 'T=20degC', 'P=1bar'] },
  // The same on Peng–Robinson, for how much its density is off.
  pr: { change: change('equation = "IAPWS-95"', 'equation = "PR"'), args: (path) => ['solve', path] },
};

export async function walk(app, save) {
  const { page } = app;

  // 1. Water, by its own model.
  await newFlowsheet(app, [['water', 'Water']]);
  await celsiusAndBar(app);
  await waterModel(app);

  // 2. The pump.
  await diagram(app);
  const pump = await drop(app, 'Pump', 'pump1', [0.4, 0.4]);
  await type(app, pump.getByPlaceholder('name its stream').first(), 'pumped');
  await pump.getByRole('combobox', { name: 'Given by' }).selectOption({ label: 'Pressure rise' });
  await type(app, box(pump, 'Pressure rise'), '2');
  await type(app, box(pump, 'Efficiency'), '0.7');
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('pump', { around: pump, pad: 0 });
  await app.press('Escape');

  // 3. The water supply.
  const feed = await dropFeed(app, 'pump1');
  await box(feed, 'Name').fill('supply');
  await box(feed, 'Temperature').fill('20');
  await box(feed, 'Pressure').fill('1');
  await box(feed, 'Flow').fill('10000');
  await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
  await app.picture('supply', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 4. The answer: the pump's power, then the water's temperature.
  await finished(app, save);
  await results(app, 'unit:pump1', /0\.795/, 'power', 6);
  await app.press('Escape');
  await results(app, 'product:pumped', 'Pressure', 'pumped');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const pump = page.getByRole('dialog', { name: "pump1's settings" });
  for (const [name, bar, efficiency, kW] of [
    ['half', '2', '0.5', '1.1131'],
    ['twice', '4', '0.7', '1.5902'],
    ['motor', '2.52', '0.7', '1.0018'],
    ['perfect', '2', '1', '0.55655'],
  ]) {
    if (!(await pump.isVisible())) await app.pick('unit:pump1');
    await pump.waitFor();
    await type(app, box(pump, 'Pressure rise'), bar);
    await type(app, box(pump, 'Efficiency'), efficiency);
    await app.solved();
    seen[name] = await app.csv();
    // The lesson reads the power in the results at the right.
    const said = await page.locator('aside.inspector').innerText();
    if (!said.includes(kW)) throw new Error(`not ${kW} kW in the pump's results: ${said}`);
  }
  return seen;
}
