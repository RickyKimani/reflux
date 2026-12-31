import { open, drawing } from '../../tools/window.mjs';

export const refused = {
  slow: [['format = 9\n', 'format = 9\n\n[solver]\nmethod = "direct"\n']],
  open: [['in = ["makeup", "recycle"]', 'in = ["makeup", ""]']],
  feed: [['in = ["makeup", "recycle"]', 'in = ["recycle", "purge"]']],
};
export const runs = { newton: [['format = 9\n', 'format = 10\n\n[solver]\nmethod = "newton"\n']] };
export const size = { width: 1240, height: 860 };
export async function picture(app, { file }) {
  const { page } = app;
  await open(app, file);
  await drawing(app);
  await page.getByRole('tab', { name: 'Convergence' }).click();
  await app.still();
  const pane = await page.getByRole('region', { name: 'Results' }).boundingBox();
  await app.picture('convergence', { clip: { ...pane, width: 470 } }); // the rest of it is empty
}
