// "Sending it round again": how its flowsheet, its numbers and its pictures are
// made. The steps are done in the application exactly as the lesson says; what
// they build must be examples/ammonia-loop.toml.

import {
  addFeed,
  box,
  celsiusAndBar,
  change,
  close,
  diagram,
  drop,
  dropFeed,
  newFlowsheet,
  results,
  section,
  type,
} from '../../../tools/lessons/steps.mjs';

const letOut = (share) => change('fractions = [0.95, 0.05]', `fractions = [${+(1 - share).toFixed(4)}, ${share}]`);

export const runs = {
  base: (text) => text,
  once: letOut(1),
  tenth: letOut(0.1),
  slow: change('conversion = 0.25', 'conversion = 0.15'),
};

/** The chart's curve: the ammonia made as more of the gas is let out. */
const shares = [0.01, 0.02, 0.03, 0.04, 0.07, 0.15, 0.2, 0.25, 0.3, 0.35, 0.45, 0.55, 0.65, 0.75, 0.85];
export const commands = Object.fromEntries(
  shares.map((x) => [`out${Math.round(x * 100)}`, { change: letOut(x), args: (path) => ['solve', path] }]),
);

export async function walk(app, save) {
  const { page } = app;
  const blur = () => page.evaluate(() => document.activeElement?.blur());
  const picture = async (name, form) => {
    await blur();
    await app.picture(name, { around: form, pad: 0 });
  };
  await page.setViewportSize({ width: 1700, height: 960 });

  // 1. The gases.
  await newFlowsheet(app, [
    ['nitrogen', 'Nitrogen'],
    ['hydrogen', 'Hydrogen'],
    ['ammonia', 'Ammonia'],
  ]);
  await celsiusAndBar(app);

  // 2. The reaction.
  await section(app, 'reactions').click();
  await page.getByRole('button', { name: 'Conversion', exact: true }).first().click();
  await page.getByRole('heading', { name: 'New conversion reaction' }).waitFor();
  for (const [gas, n] of [
    ['nitrogen', '-1'],
    ['hydrogen', '-3'],
    ['ammonia', '2'],
  ])
    await page.getByRole('textbox', { name: `${gas}'s coefficient` }).fill(n);
  await page.locator('.verdict', { hasText: /Balanced$/ }).waitFor();
  await blur();
  const heading = page.getByRole('heading', { name: 'New conversion reaction' });
  const wide = (await heading.boundingBox()).width;
  await app.picture('reaction', {
    clip: await app.between(heading, page.locator('dl.quantities'), {
      left: 10,
      top: 6,
      right: 390 - wide, // the page is wider than its words
      bottom: 6,
    }),
  });
  await page.getByRole('button', { name: 'Add', exact: true }).click();
  await page.getByRole('heading', { name: 'r1' }).waitFor();
  await app.still();

  // 3. The mixer and the reactor.
  await diagram(app);
  let form = await drop(app, 'Mixer', 'mixer1', [0.2, 0.5]);
  await close(app, form);
  form = await drop(app, 'Conversion reactor', 'reactor1', [0.36, 0.49]);
  await form
    .getByRole('combobox', { name: /^Inlet/ })
    .first()
    .selectOption({ label: "mixer1's outlet" });
  await app.still();
  await form.getByRole('combobox', { name: 'Add a reaction' }).selectOption({ label: 'r1' });
  await app.still();
  await type(app, form.getByRole('textbox', { name: 'Conversion' }), '0.25');
  await form.getByRole('combobox', { name: 'Heat', exact: true }).selectOption({ label: 'Outlet temperature' });
  await app.still();
  await type(app, form.locator('input.num').first(), '450');
  await picture('reactor', form);
  await close(app, form);

  // 4. The drum.
  form = await drop(app, 'Flash drum', 'drum1', [0.52, 0.49]);
  await form
    .getByRole('combobox', { name: /^Inlet/ })
    .first()
    .selectOption({ label: "reactor1's outlet" });
  await app.still();
  await type(app, form.getByPlaceholder('name its stream').last(), 'product');
  await type(app, form.locator('input.num').first(), '0');
  await picture('drum', form);
  await close(app, form);

  // 5. The splitter.
  form = await drop(app, 'Splitter', 'splitter1', [0.64, 0.28]);
  await form
    .getByRole('combobox', { name: /^Inlet/ })
    .first()
    .selectOption({ label: "drum1's vapour outlet" });
  await app.still();
  await type(app, form.getByPlaceholder('name its stream').last(), 'purge');
  await type(app, form.locator('input.num').last(), '0.05');
  await picture('splitter', form);
  await close(app, form);

  // 6. The loop closed: the splitter's other outlet into the mixer.
  await app.pick('unit:mixer1');
  form = page.getByRole('dialog', { name: "mixer1's settings" });
  await form.waitFor();
  const inlet = form.getByRole('combobox', { name: /^Inlet/ }).first();
  await inlet.selectOption({ label: "splitter1's outlet 1" });
  await app.still();
  await picture('mixer', form);
  await close(app, form);

  // 7. The feed.
  const feed = await dropFeed(app, 'mixer1');
  await box(feed, 'Name').fill('fresh');
  await box(feed, 'Temperature').fill('25');
  await box(feed, 'Pressure').fill('200');
  await box(feed, 'Flow').fill('100');
  await feed.locator('input').nth(4).fill('0.25');
  await feed.locator('input').nth(5).fill('0.75');
  await addFeed(app, feed);

  // 8. The answer.
  // No Lay out: it breaks the loop at the reactor's outlet, not at the recycle.
  // The two products are dragged beside the units they leave instead.
  const place = (id) => app.middle(page.locator(`.canvas [data-id="${id}"] .hit`));
  for (const [product, unit, dx, dy] of [
    ['purge', 'splitter1', 130, 8],
    ['product', 'drum1', 250, 110],
  ]) {
    const beside = await place(`unit:${unit}`);
    await app.drag(await place(`product:${product}`), { x: beside.x + dx, y: beside.y + dy });
    await app.still();
  }
  await app.press('F5');
  await app.solved();
  await save(await app.text());
  const sheet = await page.locator('.canvas').first().boundingBox();
  await page.mouse.click(sheet.x + sheet.width - 12, sheet.y + sheet.height - 12);
  await app.picture('drawing', { around: page.locator('.canvas [role=option]'), pad: 22 });
  await app.picture('window');
  await results(app, 'product:product', 'Molar flow', 'product');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const open = async (unit) => {
    await app.press('Escape');
    await app.pick(`unit:${unit}`);
    const form = page.getByRole('dialog', { name: `${unit}'s settings` });
    await form.waitFor();
    return form;
  };
  for (const [name, share] of [
    ['tenth', '0.1'],
    ['once', '1'],
    ['', '0.05'],
  ]) {
    const form = await open('splitter1');
    await type(app, form.locator('input.num').last(), share);
    await close(app, form);
    await app.press('F5');
    await app.solved();
    if (name) seen[name] = await app.csv();
  }
  const form = await open('reactor1');
  await type(app, form.getByRole('textbox', { name: 'Conversion' }), '0.15');
  await close(app, form);
  await app.press('F5');
  await app.solved();
  seen.slow = await app.csv();
  return seen;
}
