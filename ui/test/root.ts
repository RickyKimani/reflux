// The source tree's root, the folder above the tests that holds v.mod, for
// tests that read reflux's own files. Stryker runs the tests from a sandbox
// deeper in, so it's found, not counted up to.
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';

let at = __dirname;
while (!existsSync(join(at, 'v.mod'))) {
  if (dirname(at) === at) throw new Error('no v.mod above the tests');
  at = dirname(at);
}
export const root = at;
