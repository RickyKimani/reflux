// "Make hydrogen out of steam": how its flowsheet, its numbers and its pictures
// are made. The steps are done in the application exactly as the lesson says;
// what they build must be examples/hydrogen.toml.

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

const reactor = (line) => change('out = "shifted"\nT = "350 degC"', `out = "shifted"\n${line}`);
const half = '{ "carbon monoxide" = 0.5, water = 0.5 }';

export const runs = {
  base: (text) => text,
  cool: reactor('T = "200 degC"'),
  steam: change(half, '{ "carbon monoxide" = 0.25, water = 0.75 }'),
  alone: reactor('adiabatic = true'),
};

/** The chart's curve: how much of the carbon monoxide is used up, at each temperature. */
const study = `
[study.heat]
vary = [{ key = "unit.reactor1.T", values = [${Array.from({ length: 61 }, (_, i) => `"${150 + i * 12.5} degC"`).join(', ')}] }]
report = { left = "shifted.n[CO]" }
`;
export const commands = {
  // Each gas alone, for the heat of the reaction and its K at 25 °C.
  gases: {
    change: () => eachAlone(['carbon monoxide', 'water', 'carbon dioxide', 'hydrogen'], [25]),
    args: (path) => ['solve', path],
  },
  heat: { change: (text) => text + study, args: (path) => ['study', path] },
};

const gases = ['carbon monoxide', 'water', 'carbon dioxide', 'hydrogen'];

export async function walk(app, save) {
  const { page } = app;
  const blur = () => page.evaluate(() => document.activeElement?.blur());
  await page.setViewportSize({ width: 1400, height: 960 });

  // 1. The gases.
  await newFlowsheet(
    app,
    gases.map((g) => [g, g[0].toUpperCase() + g.slice(1)]),
  );
  await celsiusAndBar(app);

  // 2. The reaction.
  await section(app, 'reactions').click();
  await page.getByRole('button', { name: 'Equilibrium', exact: true }).first().click();
  const heading = page.getByRole('heading', { name: 'New equilibrium reaction' });
  await heading.waitFor();
  for (const [i, n] of ['-1', '-1', '1', '1'].entries())
    await page.getByRole('textbox', { name: `${gases[i]}'s coefficient` }).fill(n);
  await page.locator('.verdict', { hasText: /Balanced$/ }).waitFor();
  await blur();
  await app.picture('reaction', {
    clip: await app.between(heading, page.locator('dl.quantities'), {
      left: 10,
      top: 6,
      right: -350, // the page is wider than its words
      bottom: 6,
    }),
  });
  await page.getByRole('button', { name: 'Add', exact: true }).click();
  await page.getByRole('heading', { name: 'r1' }).waitFor();
  await app.still();

  // 3. The reactor.
  await diagram(app);
  const form = await drop(app, 'Equilibrium reactor', 'reactor1', [0.45, 0.4]);
  await type(app, form.getByPlaceholder('name its stream').first(), 'shifted');
  if (!(await form.getByRole('checkbox').first().isChecked())) throw new Error("r1 isn't ticked to begin with");
  await form.getByRole('combobox', { name: 'Heat', exact: true }).selectOption({ label: 'Outlet temperature' });
  await app.still();
  await type(app, box(form, 'Outlet temperature'), '350');
  await blur();
  await app.picture('reactor', { around: form, pad: 0 });
  await close(app, form);

  // 4. Carbon monoxide and steam.
  const feed = await dropFeed(app, 'reactor1');
  await box(feed, 'Name').fill('gas');
  await box(feed, 'Temperature').fill('350');
  await box(feed, 'Pressure').fill('1');
  await box(feed, 'Flow').fill('100');
  await feed.locator('input').nth(4).fill('0.5');
  await feed.locator('input').nth(5).fill('0.5');
  await app.picture('gas', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 5. The answer.
  await finished(app, save);
  await results(app, 'product:shifted', 'hydrogen', 'shifted', 6);
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const set = async (f) => {
    await app.press('Escape');
    await app.pick('unit:reactor1');
    const form = page.getByRole('dialog', { name: "reactor1's settings" });
    await form.waitFor();
    await f(form);
    await close(app, form);
    await app.press('F5');
    await app.solved();
    return app.csv();
  };
  const feed = async (co, steam) => {
    await app.press('Escape');
    await app.pick('feed:gas');
    const form = page.getByRole('dialog', { name: "gas's settings" });
    await form.waitFor();
    await form.locator('input.num').nth(-4).fill(co);
    await form.locator('input.num').nth(-3).fill(steam);
    await form.getByRole('button', { name: 'Apply' }).click();
    await form.waitFor({ state: 'detached' });
    await app.still();
    if (!(await app.text()).includes(`"carbon monoxide" = ${co}, water = ${steam}`))
      throw new Error(`the feed didn't take ${co}`);
    await app.press('F5');
    await app.solved();
    return app.csv();
  };
  seen.cool = await set((form) => type(app, box(form, 'Outlet temperature'), '200'));
  await set((form) => type(app, box(form, 'Outlet temperature'), '350'));
  seen.steam = await feed('0.25', '0.75');
  await feed('0.5', '0.5');
  seen.alone = await set(async (form) => {
    await form.getByRole('combobox', { name: 'Heat', exact: true }).selectOption({ label: 'Adiabatic' });
    await app.still();
  });
  return seen;
}
