import { open, section, middle } from '../../tools/window.mjs';

export const uses = 'units/pfr/pfr.toml';
export const size = { width: 1560, height: 1150 };
export async function picture(app, { file, steps }) {
  await open(app, file);
  await section(app, steps, 'reactions');
  // Down to the rate as reflux reads it, which 0.12.0 can't show for a file of
  // this format: 'reactions need format 2 or 3, not 9'.
  const all = await middle(app).boundingBox();
  const end = await app.page.getByText('As reflux reads it').boundingBox();
  await app.picture('reactions', { clip: { ...all, height: end.y - 14 - all.y } });
}
