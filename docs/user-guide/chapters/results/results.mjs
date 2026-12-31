import { open } from '../../tools/window.mjs';

export const uses = 'chapters/start/start.toml';
export const named = 'gas';
export const size = { width: 960, height: 860 };
export async function picture(app, { file, steps }) {
  const { page } = app;
  await open(app, file);
  await app.picture('streams', { around: page.getByRole('region', { name: 'Results' }), pad: 0 });
  await app.pick('unit:drum1');
  await page.getByRole('dialog').first().getByRole('button', { name: /close/i }).first().click(); // its form, over the pane
  await app.still();
  const pane = await page.locator('aside.inspector').boundingBox();
  const last = await page.getByText(/^Into a unit's material/).boundingBox();
  await app.picture('unit', { clip: { ...pane, height: last.y + last.height + 14 - pane.y } });
}
