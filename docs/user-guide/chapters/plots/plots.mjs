import { open, middle } from '../../tools/window.mjs';

export const named = 'gas';
export const size = { width: 1240, height: 900 };

/** A new plot by its form: the stream's phase envelope. */
export async function picture(app, { file }) {
  const { page } = app;
  await open(app, file);
  await page.getByRole('tab', { name: /^Plots/ }).click();
  await page.getByRole('button', { name: 'New plot…' }).click();
  const form = page.getByRole('dialog').first();
  await form.waitFor();
  await app.still();
  await app.picture('new', { around: form, pad: 0 });
  await form.getByRole('button', { name: 'Add plot' }).click();
  await page.getByRole('button', { name: 'Export CSV…' }).last().waitFor();
  await app.still();
  await app.picture('envelope', { around: middle(app), pad: 0 });
}
