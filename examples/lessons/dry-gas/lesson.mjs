// "Keep a gas pipe dry": how its flowsheet, its plots, its numbers and its
// pictures are made. The steps are done in the application exactly as the
// lesson says; what they build must be examples/dry-gas.toml.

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

const drum = (t, p) => change('T = "-20 degC"\nP = "50 bar"', `T = "${t} degC"\nP = "${p} bar"`);

export const runs = {
  base: (text) => text,
  high: drum(-5, 95),
  middle: drum(-5, 50),
  low: drum(-5, 10),
};

const plotted = (stream) => (path) => ['envelope', path, '--stream', stream];
export const commands = {
  gas: { args: plotted('gas') },
  dry: { args: plotted('dry') },
  other: { change: change('equation = "LKP"', 'equation = "PR"'), args: plotted('gas') },
};

/** The plot open, of this stream, once it's traced. */
async function traced(app, stream) {
  const { page } = app;
  await page
    .locator('.plotdoc [role=status]')
    .filter({ hasText: /points, 1 critical point/ })
    .waitFor({ timeout: 20000 });
  await app.still();
  const shown = await page
    .locator('.plotdoc')
    .getByRole('combobox', { name: 'Stream' })
    .locator('option:checked')
    .innerText();
  if (shown.trim() !== stream) throw new Error(`the plot is of ${shown}`);
}

export async function walk(app, save) {
  const { page } = app;
  await page.setViewportSize({ width: 1400, height: 960 });

  // 1. The compounds and the model.
  await newFlowsheet(app, [
    ['methane', 'Methane'],
    ['ethane', 'Ethane'],
    ['pentane', 'N-pentane'],
  ]);
  await celsiusAndBar(app);
  await section(app, 'models').click();
  await page.getByRole('combobox', { name: 'Equation' }).selectOption({ label: 'Lee–Kesler–Plöcker' });
  await app.still();

  // 2. The chilled drum.
  await diagram(app);
  const form = await drop(app, 'Flash drum', 'drum1', [0.4, 0.4]);
  await type(app, box(form, 'Vapour outlet'), 'dry');
  await type(app, box(form, 'Liquid outlet'), 'drips');
  await type(app, box(form, 'Temperature'), '-20');
  await type(app, box(form, 'Pressure'), '50');
  await close(app, form);

  // 3. The gas.
  const feed = await dropFeed(app, 'drum1');
  await box(feed, 'Name').fill('gas');
  await box(feed, 'Temperature').fill('10');
  await box(feed, 'Pressure').fill('100');
  await box(feed, 'Flow').fill('1000');
  for (const [i, x] of ['0.94085', '0.04468', '0.01447'].entries())
    await feed
      .locator('input')
      .nth(4 + i)
      .fill(x);
  await app.picture('gas', { around: feed, pad: 0 });
  await addFeed(app, feed);
  await finished(app, save);
  await results(app, 'product:drips', 'n-pentane', 'drips', 6);
  await app.press('Escape');

  // 4. The gas's plot.
  await page.getByRole('tab', { name: /^Plots/ }).click();
  await page.getByRole('button', { name: 'New plot…' }).click();
  const dialog = page.getByRole('dialog', { name: 'New plot' });
  if ((await dialog.getByRole('radio', { checked: true }).innerText()).indexOf('Phase envelope') !== 0)
    throw new Error('not an envelope to begin with');
  await dialog.getByRole('combobox', { name: 'Stream' }).selectOption('gas');
  await dialog.getByRole('button', { name: 'Add plot' }).click();
  await traced(app, 'gas');
  // A narrower window for its picture, so its words stay big enough to read.
  await page.setViewportSize({ width: 1240, height: 770 });
  await app.still();
  await app.picture('plot', { around: page.locator('.plotdoc figure svg[role=img]').first(), pad: 0 });
  await page.setViewportSize({ width: 1400, height: 960 });
  await app.still();

  // 5. The dry gas's, in the same place.
  await page.locator('.plotdoc').getByRole('combobox', { name: 'Stream' }).selectOption('dry');
  await page.waitForTimeout(400);
  await traced(app, 'dry');
  await app.picture('dry');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  await page.getByRole('treeitem', { name: /^Diagram/ }).click();
  await app.still();
  const pipe = async (t, p) => {
    await app.press('Escape');
    await app.pick('unit:drum1');
    const form = page.getByRole('dialog', { name: "drum1's settings" });
    await form.waitFor();
    await type(app, box(form, 'Temperature'), t);
    await type(app, box(form, 'Pressure'), p);
    await close(app, form);
    await app.press('F5');
    await app.solved();
    return app.csv();
  };
  seen.high = await pipe('-5', '95');
  seen.middle = await pipe('-5', '50');
  seen.low = await pipe('-5', '10');
  await app.pick('product:drips');
  await app.picture('no-drips');
  // The other model, on the plot of the gas.
  await page.getByRole('tab', { name: 'Simulation', exact: true }).click();
  await section(app, 'models').click();
  await page.getByRole('combobox', { name: 'Equation' }).selectOption({ label: 'Peng–Robinson' });
  await app.still();
  return seen;
}
