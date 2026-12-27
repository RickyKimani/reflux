// "Mixing hot and cold water": how its flowsheet, its numbers and its pictures
// are made. The steps are done in the application exactly as the lesson says;
// what they build must be examples/mixing-water.toml.

import {
  addFeed,
  box,
  celsiusAndBar,
  diagram,
  drop,
  dropFeed,
  finished,
  newFlowsheet,
  results,
  section,
  type,
  waterModel,
} from '../../../tools/lessons/steps.mjs';

/** The hot feed's settings changed, as "Things to try" asks. */
const hot = (changes) => (text) => {
  const i = text.indexOf('[feed.hot]');
  const end = text.indexOf('\n[', i + 1);
  let feed = text.slice(i, end);
  for (const [from, to] of changes) {
    if (i < 0 || !feed.includes(from)) throw new Error(`the hot feed has no ${from}`);
    feed = feed.replace(from, () => to);
  }
  return text.slice(0, i) + feed + text.slice(end);
};

export const runs = {
  base: (text) => text,
  equal: hot([['"100 kg/h"', '"200 kg/h"']]),
  forty: hot([['"100 kg/h"', '"125 kg/h"']]),
  steam: hot([
    ['"100 kg/h"', '"10 kg/h"'],
    ['"80 degC"', '"110 degC"'],
  ]),
};

/** The chart's line: the warm stream's T as the hot water's flow grows. */
const study = `
[study.share]
vary = [{ key = "feed.hot.flow", values = [${[0.001, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.999]
  .map((s) => `"${((200 * s) / (1 - s)).toFixed(6)} kg/h"`)
  .join(', ')}] }]
report = { share = "hot.F / (hot.F + cold.F)", T = "(warm.T in degC)" }
`;
export const commands = {
  share: { change: (text) => text + study, args: (path) => ['study', path] },
  // Water's own properties, for why the sums differ and what steam gives up.
  ...Object.fromEntries(
    [15, 40, 45, 80, 110].map((t) => [`water${t}`, { args: () => ['water', `T=${t}degC`, 'P=1bar'] }]),
  ),
};

export async function walk(app, save) {
  const { page } = app;

  // 1. Water, by its own model.
  await newFlowsheet(app, [['water', 'Water']]);
  await celsiusAndBar(app);
  await waterModel(app);
  // Wider for this one page, whose choices need the room.
  await page.setViewportSize({ width: 1500, height: 760 });
  await page.mouse.move(700, 700); // off the choices
  const formulation = page.getByRole('combobox', { name: 'Formulation' });
  await app.picture('model', {
    clip: await app.between(section(app, 'components'), page.getByRole('radio', { name: 'Water', exact: true }), {
      top: -1,
      right: 70,
      bottom: 118,
    }),
  });
  if (!(await formulation.isVisible())) throw new Error('no formulation');
  await page.setViewportSize({ width: 1200, height: 760 });
  await app.still();

  // 2. The mixer.
  await diagram(app);
  const mixer = await drop(app, 'Mixer', 'mixer1', [0.4, 0.4]);
  await type(app, mixer.getByPlaceholder('name its stream').first(), 'warm');
  await page.evaluate(() => document.activeElement?.blur());
  await app.picture('mixer', { around: mixer, pad: 0 });
  await app.press('Escape');

  // 3. The two feeds.
  for (const [name, T, flow] of [
    ['hot', '80', '100'],
    ['cold', '15', '200'],
  ]) {
    const feed = await dropFeed(app, 'mixer1');
    await box(feed, 'Name').fill(name);
    await box(feed, 'Temperature').fill(T);
    await box(feed, 'Pressure').fill('1');
    await box(feed, 'Flow').fill(flow);
    await feed.getByRole('combobox', { name: "Flow's unit" }).selectOption({ label: 'kg/h' });
    await app.picture(name, { around: feed, pad: 0 });
    await addFeed(app, feed);
  }

  // 4. The answer.
  await finished(app, save);
  await results(app, 'product:warm', 'Mass flow', 'warm');
}

/** "Things to try", done in the same window: what the application then says. */
export async function tries(app) {
  const { page } = app;
  const form = page.getByRole('dialog', { name: "hot's settings" });
  const seen = {};
  for (const [name, flow, T] of [
    ['equal', '200', '80'],
    ['forty', '125', '80'],
    ['steam', '10', '110'],
  ]) {
    if (!(await form.isVisible())) await app.pick('feed:hot');
    await form.waitFor();
    await box(form, 'Temperature').fill(T);
    await box(form, 'Flow').fill(flow);
    await form.getByRole('button', { name: 'Apply' }).click();
    await form.waitFor({ state: 'detached' });
    await app.solved();
    seen[name] = await app.csv();
  }
  return seen;
}
