// The npm packages whose code or fonts are in the window's build, which
// tools/licences.ts lists with their licences: every module that rollup kept
// some of, and every file it copied, in the window and in Monaco's worker.

import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import type { Plugin } from 'vite';

/** The package's folder that a module or a file is in, if it's a package's. */
export function packageOf(id: string): string | null {
  const path = id.replaceAll('\\', '/').replace(/^\0/, '');
  return /^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//.exec(path)?.[1] ?? null;
}

/** Two plugins that note into one list: the window's own, which writes it, and the workers'. */
export function bundled(list: string): { window: Plugin; worker: () => Plugin[] } {
  const seen = new Set<string>();
  let root = '';
  const spy = (name: string): Plugin => ({
    name,
    apply: 'build',
    enforce: 'post',
    configResolved(config) {
      root = config.root;
    },
    generateBundle(_, files) {
      for (const file of Object.values(files)) {
        const from =
          file.type === 'chunk'
            ? Object.entries(file.modules)
                .filter(([, m]) => m.renderedLength > 0)
                .map(([id]) => id)
            : file.originalFileNames.map((f) => resolve(root, f));
        for (const id of from) {
          const folder = packageOf(id);
          if (folder) seen.add(folder);
        }
      }
    },
  });
  return {
    window: {
      ...spy('reflux:bundled'),
      closeBundle() {
        mkdirSync(dirname(list), { recursive: true });
        writeFileSync(list, JSON.stringify([...seen].sort(), null, 1) + '\n');
      },
    },
    worker: () => [spy('reflux:bundled-worker')],
  };
}
