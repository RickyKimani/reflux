// Node's file operations for src/lib/save.ts: the bridge's, and the tests'.

import { lstat, open, rename, rm, writeFile } from 'node:fs/promises';
import type { Files } from '../src/lib/save.ts';

const windows = process.platform === 'win32';

export const nodeFiles: Files = {
  async look(path) {
    try {
      const s = await lstat(path);
      // As Tauri's plugin has it: none of these on Windows.
      const unix = (n: number) => (windows ? null : n);
      return {
        link: s.isSymbolicLink(),
        names: unix(s.nlink),
        mode: unix(s.mode),
        uid: unix(s.uid),
        gid: unix(s.gid),
      };
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === 'ENOENT') return null;
      throw e;
    }
  },
  writable: async (path) => (await open(path, 'r+')).close(),
  create: (path, bytes) => writeFile(path, bytes, { flag: 'wx' }),
  write: (path, bytes) => writeFile(path, bytes),
  async flush(path) {
    const f = await open(path, 'r+');
    await f.sync().finally(() => f.close());
  },
  // Windows' permissions want the application's own Rust (src-tauri/disk).
  liken: async () => {},
  rename,
  remove: (path) => rm(path),
};
