import { execFile } from 'node:child_process';
import { join } from 'node:path';
import { promisify } from 'node:util';

/** The command line can't run a Python class, so Python solves this one.
 *  REFLUX_PYTHON is a Python that has the reflux package and NumPy; without it
 *  the last answers stay as they are. */
export async function made({ folder }) {
  const python = process.env.REFLUX_PYTHON;
  if (!python) return console.log('python: not solved again, as REFLUX_PYTHON isn’t said');
  await promisify(execFile)(python, [join(folder, 'solve.py')]);
}
