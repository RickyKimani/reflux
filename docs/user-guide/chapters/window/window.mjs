import { open } from '../../tools/window.mjs';

export const uses = 'chapters/start/start.toml';
export const named = 'gas';
export const size = { width: 1240, height: 800 };
export async function picture(app, { file }) {
  await open(app, file);
  await app.page.keyboard.press('Home');
  await app.pick('unit:drum1');
  await app.page.getByRole('dialog').first().getByRole('button', { name: /close/i }).first().click();
  await app.still();
  await app.picture('window');
}
