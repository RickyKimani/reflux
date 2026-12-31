import { open, row, top } from '../../tools/window.mjs';

export const named = 'gas';
export const commands = {
  morning: { words: ['reconcile', 'morning'] },
  afternoon: { words: ['reconcile', 'afternoon'] },
};
export const size = { width: 1400, height: 1300 };
export async function picture(app, { file }) {
  const { page } = app;
  await open(app, file);
  await row(app, 'analysis.reconciliations', 'reconcile.afternoon');
  await page.keyboard.press('Control+F5');
  await page.getByRole('table', { name: 'Readings' }).waitFor({ timeout: 60_000 });
  await app.still();
  await top(app, 'afternoon', page.getByRole('button', { name: 'Use these values' }));
}
