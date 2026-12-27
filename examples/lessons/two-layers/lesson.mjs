// "Let two liquids settle": how its flowsheet, its numbers and its pictures are
// made. The steps are done in the application exactly as the lesson says; what
// they build must be examples/two-layers.toml.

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

const feed = (water, butanol) =>
  change('{ water = 0.8, 1-Butanol = 0.2 }', `{ water = ${water}, 1-Butanol = ${butanol} }`);

export const runs = {
  base: (text) => text,
  more: feed('0.9', '0.1'),
  less: feed('0.4', '0.6'),
  nrtl: change('liquid = "UNIFAC-LLE"', 'liquid = "NRTL"'),
  pr: change('liquid = "UNIFAC-LLE"', 'equation = "PR"'),
  // For the chart: the decanter at other temperatures.
  ...Object.fromEntries(
    [10, 20, 40, 50].map((t) => [
      `t${t}`,
      change('heavy = "bottom"\nT = "30 degC"', `heavy = "bottom"\nT = "${t} degC"`),
    ]),
  ),
};

export async function walk(app, save) {
  const { page } = app;
  await page.setViewportSize({ width: 1400, height: 960 }); // the Models page needs the width

  // 1. The compounds.
  await newFlowsheet(app, [
    ['water', 'Water'],
    ['1-butanol', '1-Butanol'],
  ]);
  await celsiusAndBar(app);

  // 2. The model.
  await section(app, 'models').click();
  await page.getByRole('radio', { name: 'Activity coefficients', exact: true }).click();
  const liquid = page.getByRole('combobox', { name: 'Liquid', exact: true });
  await liquid.waitFor();
  await liquid.selectOption({ label: 'UNIFAC (LLE)' });
  await app.still();
  await app.picture('model', {
    clip: await app.between(
      page.getByRole('radiogroup', { name: 'Family' }),
      page.getByRole('combobox', { name: 'Vapour', exact: true }),
      {
        left: 14,
        top: 14,
        right: 14,
        bottom: 34,
      },
    ),
  });

  // 3. The decanter.
  await diagram(app);
  const form = await drop(app, 'Decanter', 'decanter1', [0.35, 0.4]);
  await type(app, box(form, 'Vapour outlet'), 'gas');
  await type(app, box(form, 'Light liquid outlet'), 'top');
  await type(app, box(form, 'Heavy liquid outlet'), 'bottom');
  await type(app, box(form, 'Temperature'), '30');
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('decanter', { around: form, pad: 0 });
  await close(app, form);

  // 4. The feed.
  const inlet = await dropFeed(app, 'decanter1');
  await box(inlet, 'Temperature').fill('30');
  await box(inlet, 'Pressure').fill('1');
  await box(inlet, 'Flow').fill('100');
  await inlet.locator('input').nth(4).fill('0.8');
  await inlet.locator('input').nth(5).fill('0.2');
  await app.picture('feed', { around: inlet, pad: 0 });
  await addFeed(app, inlet);

  // 5. The answer.
  await finished(app, save);
  await results(app, 'product:top', '1-butanol', 'top', 6);
  await results(app, 'product:bottom', '1-butanol', 'bottom', 6);
  await app.press('Escape');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const mix = async (water, butanol) => {
    await app.press('Escape');
    await app.pick('feed:feed1');
    const form = page.getByRole('dialog', { name: "feed1's settings" });
    await form.waitFor();
    const all = form.locator('input.num');
    await all.nth(-2).fill(water);
    await all.nth(-1).fill(butanol);
    await form.getByRole('button', { name: 'Apply' }).click();
    await form.waitFor({ state: 'detached' });
    await app.still();
    if (!(await app.text()).includes(`water = ${water}, `)) throw new Error(`the feed didn't take ${water}`);
    await app.press('F5');
    await app.solved();
  };
  await mix('0.9', '0.1');
  seen.more = await app.csv();
  await mix('0.4', '0.6');
  seen.less = await app.csv();
  await mix('0.8', '0.2');
  await page.getByRole('tab', { name: 'Simulation' }).click();
  await section(app, 'models').click();
  await page.getByRole('combobox', { name: 'Liquid', exact: true }).selectOption({ label: 'NRTL' });
  await app.still();
  await app.press('F5');
  await app.solved();
  seen.nrtl = await app.csv();
  await page.getByRole('radio', { name: 'Equation of state', exact: true }).click();
  await app.still();
  await app.press('F5');
  await app.solved();
  seen.pr = await app.csv();
  return seen;
}
