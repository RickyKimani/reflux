// Builds reflux into src-tauri/binaries under the name Tauri's sidecar wants,
// reflux-<target triple>[.exe] (D3), with V's default compiler for
// development; step 16's packaging builds it with gcc -prod, and then as
// tools/downloads/build.vsh builds the command line, so that the application's
// numbers are its to the last digit wherever gcc could fuse a·b + c. Usage:
//   node tools/sidecar.mjs [-cc gcc] [-prod]
import { execFileSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ui = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const root = resolve(ui, '..');
const host = execFileSync('rustc', ['-vV'], { encoding: 'utf8' })
  .split('\n')
  .find((l) => l.startsWith('host:'))
  ?.slice(5)
  .trim();
if (!host) throw new Error('rustc -vV names no host triple');
const exe = process.platform === 'win32' ? '.exe' : '';
const out = join(ui, 'src-tauri', 'binaries', `reflux-${host}${exe}`);
mkdirSync(dirname(out), { recursive: true });
const asked = process.argv.slice(2);
const release = asked.includes('-prod') ? ['-nocache', '-cflags', '-ffp-contract=off'] : [];
const args = [...asked, ...release, '-o', out, '.'];
console.log(`v ${args.join(' ')}`);
execFileSync('v', args, { cwd: root, stdio: 'inherit' });
console.log(out);
