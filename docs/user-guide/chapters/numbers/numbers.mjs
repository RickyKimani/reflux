import { open, section, top } from '../../tools/window.mjs';

export const uses = 'chapters/start/start.toml';
export const named = 'gas';
export const size = { width: 1560, height: 760 };
export async function picture(app, { file, steps }) {
  await open(app, file);
  await section(app, steps, 'units');
  await top(app, 'units', app.page.getByText(/^The unit set shown everywhere/), 16);
}
