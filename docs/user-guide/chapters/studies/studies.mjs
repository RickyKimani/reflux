import { open, middle, row } from '../../tools/window.mjs';

export const named = 'gas';
export const commands = {
  study: { words: ['study', 'cooling'] },
  best: { words: ['optimize', 'best'] },
};
export const size = { width: 1240, height: 905 };
export async function picture(app, { file }) {
  const { page } = app;
  await open(app, file);
  for (const [name, one, group] of [
    ['study', 'study.cooling', 'analysis.studies'],
    ['best', 'optimize.best', 'analysis.optimisations'],
  ]) {
    await row(app, group, one);
    await page.keyboard.press('Control+F5');
    await page.getByRole('button', { name: 'Export CSV…' }).last().waitFor({ timeout: 60_000 });
    await app.still();
    await app.picture(name, { around: middle(app), pad: 0 });
  }
}
