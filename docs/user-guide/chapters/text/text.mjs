import { execFile } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';

/** What the chapter's Python prints, run as it's shown on the first flowsheet. */
export async function made({ folder }) {
  const python = process.env.REFLUX_PYTHON;
  if (!python) return console.log('text: its Python isn’t run again, as REFLUX_PYTHON isn’t said');
  const beside = mkdtempSync(join(tmpdir(), 'reflux-guide-'));
  copyFileSync(join(folder, '..', 'start', 'start.toml'), join(beside, 'plant.toml'));
  const env = { ...process.env, PYTHONIOENCODING: 'utf-8' };
  const { stdout } = await promisify(execFile)(python, [join(folder, 'demo.py')], { cwd: beside, env });
  mkdirSync(join(folder, 'results'), { recursive: true });
  writeFileSync(join(folder, 'results', 'demo.txt'), stdout.replaceAll('\r\n', '\n'));
  rmSync(beside, { recursive: true });
}
