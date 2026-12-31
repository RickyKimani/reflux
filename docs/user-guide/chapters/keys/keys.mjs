import { writeFileSync } from 'node:fs';
import { join } from 'node:path';

/** No picture: the window's own commands, with their menus and keys. */
export async function picture(app, { folder }) {
  const commands = await app.page.evaluate(() =>
    (window.__reflux.commands ?? []).map(({ title, menu, key }) => ({ title, menu, key })),
  );
  if (!commands.some((c) => c.key)) throw new Error('the window gave no commands');
  writeFileSync(join(folder, 'keys.json'), JSON.stringify(commands, null, 1) + '\n');
}
