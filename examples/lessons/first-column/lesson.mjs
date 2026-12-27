// "Your first distillation column": how its flowsheet, its numbers and its
// pictures are made. The steps are done in the application exactly as the
// lesson says; what they build must be examples/first-column.toml.

import {
  addFeed,
  box,
  celsiusAndBar,
  change,
  close,
  diagram,
  drop,
  flowsheet,
  layOut,
  newFlowsheet,
  results,
  type,
} from '../../../tools/lessons/steps.mjs';

export const runs = {
  base: (text) => text,
  less: change('reflux_ratio = 2', 'reflux_ratio = 1'),
  more: change('reflux_ratio = 2', 'reflux_ratio = 4'),
  high: change('feed = 10', 'feed = 5'),
};

export const commands = {
  // The first lesson's drum, which this column is held against.
  drum: { change: () => flowsheet('first-flash'), args: (path) => ['solve', path] },
};

export async function walk(app, save) {
  const { page } = app;
  await page.setViewportSize({ width: 1400, height: 960 });

  // 1. The mixture.
  await newFlowsheet(app, [
    ['propane', 'Propane'],
    ['n-butane', 'N-butane'],
  ]);
  await celsiusAndBar(app);

  // 2. The column.
  await diagram(app);
  const form = await drop(app, 'Column', 'column1', [0.35, 0.3]);
  const choose = async (name, label) => {
    await form.getByRole('combobox', { name, exact: true }).selectOption({ label });
    await app.still();
  };
  await type(app, box(form, "Feed's stage"), '10');
  await type(app, box(form, 'Distillate'), 'top');
  await type(app, box(form, 'Bottoms'), 'bottom');
  await type(app, box(form, 'Stages'), '20');
  await choose('Condenser', 'Total');
  await choose('Reboiler', 'Partial');
  await type(app, box(form, 'Top pressure'), '10');

  // 3. Its two specifications.
  const number = (n) => form.locator('input.num').nth(n);
  const before = await form.locator('input.num').count();
  await choose('Specification 1', 'Reflux ratio');
  await type(app, number(before), '2');
  await choose('Specification 2', 'Distillate flow');
  await type(app, number(before + 1), '50');
  await page.evaluate(() => document.activeElement?.blur());
  // Down to its specifications: what's folded away below them isn't needed.
  const whole = await form.boundingBox();
  const folded = await form.getByRole('button', { name: 'Pressures and reflux' }).boundingBox();
  await app.picture('column', { clip: { ...whole, height: folded.y - 4 - whole.y } });
  await close(app, form);

  // 4. The feed.
  const inlet = page.getByRole('button', { name: /^column1's feed.*open$/ }).first();
  const palette = page.getByRole('button', { name: 'Feed', exact: true });
  await palette.scrollIntoViewIfNeeded(); // the columns are at the palette's end
  await app.drag(await app.middle(palette), await app.middle(inlet));
  const feed = page.getByRole('dialog', { name: 'New feed' });
  await feed.waitFor();
  if (!(await feed.innerText()).includes("to column1's feed")) throw new Error("the feed isn't on the column");
  await box(feed, 'Temperature').fill('25');
  await box(feed, 'Pressure').fill('10');
  await box(feed, 'Flow').fill('100');
  await feed.locator('input').nth(4).fill('0.5');
  await feed.locator('input').nth(5).fill('0.5');
  await app.picture('feed', { around: feed, pad: 0 });
  await addFeed(app, feed);

  // 5. The answer.
  await app.solved();
  await layOut(app);
  await save(await app.text());
  const sheet = await page.locator('.canvas').first().boundingBox();
  await page.mouse.click(sheet.x + sheet.width - 12, sheet.y + sheet.height - 12);
  await app.picture('drawing', { around: page.locator('.canvas [role=option]'), pad: 22 });
  await app.picture('window');
  await results(app, 'product:top', 'n-butane', 'top', 6);
  await results(app, 'unit:column1', 'Reboiler', 'unit', 6);
  await app.press('Escape');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const seen = {};
  const set = async (field, value) => {
    await app.press('Escape');
    await app.pick('unit:column1');
    const form = page.getByRole('dialog', { name: "column1's settings" });
    await form.waitFor();
    await type(app, field(form), value);
    await close(app, form);
    await app.press('F5');
    await app.solved();
  };
  const reflux = (form) => form.locator('input.num').nth(-2);
  const stage = (form) => box(form, "Feed's stage");
  await set(reflux, '1');
  seen.less = await app.csv();
  await set(reflux, '4');
  seen.more = await app.csv();
  await set(reflux, '2');
  await set(stage, '5');
  seen.high = await app.csv();
  return seen;
}
