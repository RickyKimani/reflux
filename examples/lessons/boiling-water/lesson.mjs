// "Heating water until it boils": how its flowsheet, its numbers and its
// pictures are made. The steps are done in the application exactly as the
// lesson says; what they build must be examples/boiling-water.toml.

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

const duty = 'duty = "40 kW"';

export const runs = {
  base: (text) => text,
  five: change(duty, 'duty = "5 kW"'),
  pressure: change('P = "1 bar"', 'P = "2 bar"'),
  all: change(duty, 'outlet_vapour_fraction = 1'),
  begins: change(duty, 'outlet_vapour_fraction = 0'),
};

/** The chart's line: the outlet's T as more heat goes in. Its corners are by 9.264 and 71.97 kW. */
const kilowatts = [...Array.from({ length: 81 }, (_, i) => i), 9.26, 9.27, 71.97, 71.98].sort((a, b) => a - b);
const study = `
[study.heat]
vary = [{ key = "unit.heater1.duty", values = [${kilowatts.map((k) => `"${k} kW"`).join(', ')}] }]
report = { T = "(boiling.T in degC)" }
`;
export const commands = {
  heat: { change: (text) => text + study, args: (path) => ['study', path] },
  liquid: { args: () => ['water', 'P=1bar', 'x=0'] },
  steam: { args: () => ['water', 'P=1bar', 'x=1'] },
};

export async function walk(app, save) {
  const { page } = app;

  // 1. Water, by its own model.
  await newFlowsheet(app, [['water', 'Water']]);
  await celsiusAndBar(app);
  await waterModel(app);

  // 2. The heater.
  await diagram(app);
  const heater = await drop(app, 'Heater or cooler', 'heater1', [0.4, 0.4]);
  await type(app, heater.getByPlaceholder('name its stream').first(), 'boiling');
  await heater.getByRole('combobox', { name: 'Given by' }).selectOption({ label: 'Heat added' });
  await type(app, box(heater, 'Heat added'), '40');
  const unit = await heater.getByRole('combobox', { name: "Heat added's unit" }).inputValue();
  if (unit !== 'kW') throw new Error(`the heat is in ${unit}`);
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('heater', { around: heater, pad: 0 });
  await app.press('Escape');

  // 3. The cold water.
  const feed = await dropFeed(app, 'heater1');
  await box(feed, 'Name').fill('cold');
  await box(feed, 'Temperature').fill('20');
  await box(feed, 'Pressure').fill('1');
  await box(feed, 'Flow').fill('100');
  await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
  await app.picture('cold', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 4. The answer.
  await finished(app, save);
  await results(app, 'product:boiling', 'Vapour fraction', 'boiling');

  // The steam table, for the check by hand.
  await page
    .getByRole('button', { name: 'Tools', exact: true })
    .or(page.getByRole('menuitem', { name: 'Tools' }))
    .first()
    .click();
  await page.getByRole('menuitem', { name: /Steam table/ }).click();
  await page.getByRole('combobox', { name: 'Property 1' }).selectOption({ label: 'Pressure, P' });
  await box(page, 'Value 1').fill('1 bar');
  await page.getByRole('combobox', { name: 'Property 2' }).selectOption({ label: 'Vapour fraction, x' });
  for (const x of ['0', '1']) {
    await box(page, 'Value 2').fill(x);
    const table = page.getByRole('table', { name: "Water's state" });
    const was = (await table.isVisible()) ? await table.innerText() : '';
    await page.getByRole('button', { name: 'Calculate' }).click();
    await page.waitForFunction(
      (t) => (document.querySelector('table[aria-label="Water\'s state"]')?.innerText ?? t) !== t,
      was,
    );
    await page.evaluate(() => document.activeElement?.blur());
    await app.picture(`steam${x}`, {
      clip: await app.between(page.getByText('Water at a state'), table.getByRole('row', { name: /^Enthalpy/ }), {
        left: 10,
        top: 10,
        right: 10,
      }),
    });
  }
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  await diagram(app);
  const heater = page.getByRole('dialog', { name: "heater1's settings" });
  const open = async () => {
    if (!(await heater.isVisible())) await app.pick('unit:heater1');
    await heater.waitFor();
  };
  const cold = async (bar) => {
    const form = page.getByRole('dialog', { name: "cold's settings" });
    await app.pick('feed:cold');
    await form.waitFor();
    await box(form, 'Pressure').fill(bar);
    await form.getByRole('button', { name: 'Apply' }).click();
    await form.waitFor({ state: 'detached' });
    await app.solved();
  };

  await open();
  await type(app, box(heater, 'Heat added'), '5');
  await app.solved();
  seen.five = await app.csv();

  await open();
  await type(app, box(heater, 'Heat added'), '40');
  await app.press('Escape');
  await cold('2');
  seen.pressure = await app.csv();

  await cold('1');
  await open();
  await heater.getByRole('combobox', { name: 'Given by' }).selectOption({ label: 'Outlet vapour fraction' });
  await type(app, box(heater, 'Outlet vapour fraction'), '1');
  await app.solved();
  seen.all = await app.csv();
  // The lesson says its heat is at the right once it's clicked.
  const heat = async (kW) => {
    const said = await page.locator('aside.inspector').innerText();
    if (!said.includes(kW)) throw new Error(`not ${kW} kW in the heater's results: ${said}`);
  };
  await heat('71.971');
  await open();
  await type(app, box(heater, 'Outlet vapour fraction'), '0');
  await app.solved();
  seen.begins = await app.csv();
  await heat('9.2638');
  return seen;
}
