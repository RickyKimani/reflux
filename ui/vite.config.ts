import { svelte } from '@sveltejs/vite-plugin-svelte';
import { defineConfig } from 'vitest/config';
import { bridge } from './tools/bridge.ts';

// Tauri's dev server (D18): a fixed port, and the shell's files left alone; the
// bridge (tools/bridge.ts) for a browser, where Tauri isn't.
export default defineConfig({
  plugins: [svelte(), bridge()],
  clearScreen: false,
  server: { port: 1420, strictPort: true, host: '127.0.0.1', watch: { ignored: ['**/src-tauri/**'] } },
  preview: { port: 1421, strictPort: true, host: '127.0.0.1' },
  build: { target: 'es2023', outDir: 'dist', emptyOutDir: true },
  test: { include: ['test/**/*.test.ts'], environment: 'node' },
});
