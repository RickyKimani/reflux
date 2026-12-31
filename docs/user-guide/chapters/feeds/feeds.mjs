import { open, openForm, of } from '../../tools/window.mjs';

export const uses = 'chapters/start/start.toml';
export const named = 'gas';
export async function picture(app, { file }) {
  await open(app, file);
  await of(app, await openForm(app, 'gas', 'feed'), 'form');
}
