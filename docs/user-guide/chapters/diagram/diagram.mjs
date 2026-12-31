import { open } from '../../tools/window.mjs';

export const uses = 'chapters/start/start.toml';
export const named = 'gas';
export const size = { width: 1240, height: 1400 };
export async function picture(app, { file, steps }) {
  const { page } = app;
  await open(app, file);
  const palette = page.getByRole('textbox', { name: 'Find a unit' });
  const last = page.getByRole('button', { name: 'Controller', exact: true });
  const a = await palette.boundingBox();
  const b = await last.boundingBox();
  await app.picture('palette', {
    clip: { x: a.x - 34, y: a.y - 10, width: a.width + 72, height: b.y + b.height - a.y + 24 },
  });
  await page.locator('.canvas [data-id="unit:heater1"]').click({ button: 'right' });
  const menu = page.getByRole('menu').first();
  await menu.waitFor();
  await app.picture('menu', { around: [menu, page.locator('.canvas [data-id="unit:heater1"]')], pad: 14 });
  await page.keyboard.press('Escape');
  const pump = await steps.drop(app, 'Compressor', 'compressor1', [0.5, 0.8]);
  await steps.close(app, pump);
  await app.picture('open', { around: page.locator('.canvas [data-id="unit:compressor1"]'), pad: 44 });
}
