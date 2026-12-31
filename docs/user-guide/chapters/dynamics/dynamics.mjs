import { open, drawing, of, row, top } from '../../tools/window.mjs';

export const named = 'gas';
export const commands = { surge: { words: ['dynamic', 'surge'] } };
export const size = { width: 1240, height: 1600 }; // tall enough for the controller's whole form
export async function picture(app, { file }) {
  const { page } = app;
  await open(app, file);
  await drawing(app);
  await page.locator('[data-controller="level"]').click();
  const form = page.getByRole('dialog', { name: /^level, a controller/ });
  await form.waitFor();
  await app.still();
  await of(app, form, 'controller');
  await page.keyboard.press('Escape');
  await row(app, 'analysis.dynamics', 'dynamic.surge');
  await page.keyboard.press('Control+F5');
  await page.getByRole('slider').waitFor({ timeout: 90_000 });
  await app.still();
  await top(app, 'run', page.getByText(/^What went in, came out/));
}
