// "Your first flash drum": how its flowsheet, its numbers and its pictures are
// made. The steps are done in the application exactly as the lesson says, with
// a picture at each. What they build must be examples/first-flash.toml.

/** The drum's settings changed, as "Try this" asks. */
const drum = (from, to) => (text) => {
  const i = text.indexOf('[unit.drum1]');
  const j = text.indexOf(from, i);
  if (i < 0 || j < 0) throw new Error(`the drum has no ${from}`);
  return text.slice(0, j) + to + text.slice(j + from.length);
};

/** What's solved for the lesson, each run's report in results/NAME.json. */
import { layOut } from '../../../tools/lessons/steps.mjs';

export const runs = {
  base: (text) => text,
  high: drum('P = "5 bar"', 'P = "7 bar"'),
  low: drum('P = "5 bar"', 'P = "3 bar"'),
  adiabatic: drum('T = "25 degC"', 'duty = "0 W"'),
};

/** Other commands on the file, each one's --json in results/NAME.json. */
export const commands = {
  pxy: { args: (path) => ['envelope', path, '--binary', 'propane', 'n-butane', '--at', '298.15 K'] },
};

export async function walk(app, save) {
  const { page } = app;
  const box = (scope, name) => scope.getByRole('textbox', { name, exact: true });
  const type = async (field, text) => {
    await field.fill(text);
    await field.press('Tab');
    await app.still();
  };

  // 1. The components.
  await page.getByText('New flowsheet').first().click();
  const find = page.getByRole('textbox', { name: 'Find a compound' });
  await find.waitFor();
  for (const [typed, listed] of [
    ['propane', 'Propane'],
    ['n-butane', 'N-butane'],
  ]) {
    await find.fill(typed);
    await page.getByRole('checkbox', { name: `Add ${listed}`, exact: true }).click();
    await page.getByRole('checkbox', { name: `Remove ${typed}` }).waitFor();
  }
  await find.fill('');

  // 2. The units.
  await page.locator('[data-section="units"]').click();
  await page
    .getByRole('button', { name: /°C, bar/ })
    .first()
    .click();
  await page.locator('[data-section="components"]').click();
  await page.getByRole('columnheader', { name: /Pc\s*bar/ }).waitFor();
  await app.picture('components', {
    clip: await app.between(page.locator('[data-section="components"]'), page.locator('tr', { hasText: '106-97-8' }), {
      left: 0,
      top: 8,
      right: 0,
      bottom: 88,
    }),
  });

  // 3. The drum.
  await page.getByRole('treeitem', { name: /^Diagram/ }).click();
  await page.getByRole('textbox', { name: 'Find a unit' }).fill('flash');
  const drum = page.getByRole('button', { name: 'Flash drum', exact: true });
  await drum.waitFor();
  const canvas = await page.locator('.canvas').first().boundingBox();
  await app.drag(await app.middle(drum), { x: canvas.x + canvas.width * 0.3, y: canvas.y + canvas.height * 0.45 });
  const form = page.getByRole('dialog', { name: "drum1's settings" });
  await form.waitFor();
  const outlets = form.getByPlaceholder('name its stream');
  await type(outlets.nth(0), 'gas');
  await type(outlets.nth(1), 'liquid');
  await type(box(form, 'Temperature'), '25');
  await type(box(form, 'Pressure'), '5');
  await app.picture('drum', { around: form, pad: 0 });
  await app.press('Escape');
  await page.getByRole('textbox', { name: 'Find a unit' }).fill('');

  // 4. The feed.
  await app.drag(
    await app.middle(page.getByRole('button', { name: 'Feed', exact: true })),
    await app.middle(page.getByRole('button', { name: /^drum1's in.*open$/ })),
  );
  const feed = page.getByRole('dialog', { name: 'New feed' });
  await feed.waitFor();
  const boxes = feed.locator('input');
  for (const [i, text] of [
    [1, '25'],
    [2, '10'],
    [3, '100'],
    [4, '0.5'],
    [5, '0.5'],
  ])
    await boxes.nth(i).fill(text);
  await app.picture('feed', { around: feed, pad: 0 });
  await feed.getByRole('button', { name: 'Add feed' }).click();
  await feed.waitFor({ state: 'detached' });

  // 5. The answer: Auto-solve, on from the start, has it before F5 is pressed.
  await app.solved();
  await layOut(app);
  await save(await app.text());
  const sheet = await page.locator('.canvas').first().boundingBox();
  await page.mouse.click(sheet.x + sheet.width - 12, sheet.y + 12); // nothing selected
  await app.picture('drawing', { around: page.locator('.canvas [role=option]'), pad: 22 });
  await app.picture('window');
  for (const name of ['gas', 'liquid']) {
    await app.pick(`product:${name}`);
    const results = page.locator('aside.inspector');
    const [top, last] = [await results.boundingBox(), await results.getByText('n-butane').boundingBox()];
    await app.picture(name, { clip: { ...top, height: last.y + last.height + 7 - top.y } });
  }
  return { form, box, type };
}

/** "Try this", done in the same window: what the application then says. */
export async function tries(app, { form, box, type }) {
  const { page } = app;
  const seen = {};
  const open = async () => {
    if (!(await form.isVisible())) await app.pick('unit:drum1');
    await form.waitFor();
  };
  // The lesson says the drum's heat is at the right once it's clicked.
  await open();
  const said = await page.locator('aside.inspector').innerText();
  if (!said.includes('196.91')) throw new Error(`no heat in the drum's results: ${said}`);
  for (const [name, bar] of [
    ['high', '7'],
    ['low', '3'],
  ]) {
    await open();
    await type(box(form, 'Pressure'), bar);
    await app.solved();
    seen[name] = await app.csv();
  }
  await open();
  await type(box(form, 'Pressure'), '5');
  await form.getByRole('combobox', { name: 'Given by' }).selectOption({ label: 'Heat added' });
  await type(box(form, 'Heat added'), '0');
  await app.solved();
  seen.adiabatic = await app.csv();
  return seen;
}
