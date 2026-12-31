import { svelte } from '@sveltejs/vite-plugin-svelte';
import { defineConfig } from 'vitest/config';
import { bridge } from './tools/bridge.ts';
import { bundled } from './tools/bundled.ts';

const inside = bundled('src-tauri/licences/bundled.json');

// Tauri's dev server (D18): a fixed port, and the shell's files and what the
// checks write (the browser tests' out/, the build, Stryker's) left alone; the
// bridge (tools/bridge.ts) for a browser, where Tauri isn't.
export default defineConfig({
  plugins: [svelte(), bridge(), inside.window],
  worker: { plugins: inside.worker },
  clearScreen: false,
  server: {
    port: 1420,
    strictPort: true,
    host: '127.0.0.1',
    // The examples that ship and the logo are the repository's, beside ui/.
    fs: { allow: ['.', '../examples', '../brand'] },
    watch: { ignored: ['**/src-tauri/**', '**/e2e/out/**', '**/dist/**', '**/reports/**', '**/.stryker-tmp/**'] },
  },
  preview: { port: 1421, strictPort: true, host: '127.0.0.1' },
  build: { target: 'es2023', outDir: 'dist', emptyOutDir: true },
  test: { include: ['test/**/*.test.ts'], environment: 'node' },
});
