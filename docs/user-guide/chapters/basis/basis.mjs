import { open, section, middle, top } from '../../tools/window.mjs';

export const uses = 'chapters/start/start.toml';
export const named = 'gas';
export const size = { width: 1560, height: 860 };
export async function picture(app, { file, steps }) {
  await open(app, file);
  await section(app, steps, 'components');
  await top(app, 'components', app.page.getByRole('checkbox', { name: /^Remove/ }).last(), 90);
  await section(app, steps, 'models');
  await app.picture('models', { around: middle(app), pad: 0 });
}
