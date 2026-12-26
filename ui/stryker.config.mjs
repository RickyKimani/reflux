// Planted mistakes in the frontend's logic (M14's D15): every module of
// src/lib that a unit test reaches. The components and shell.ts are the
// browser tests' (e2e/), which Stryker can't run per mutant, and so is
// exports.ts, which draws in the page (computed styles, a canvas).
/** @type {import('@stryker-mutator/api/core').PartialStrykerOptions} */
export default {
  // Named: under pnpm's strict node_modules Stryker's own search finds no plugin.
  plugins: ['@stryker-mutator/vitest-runner'],
  testRunner: 'vitest',
  vitest: { configFile: 'vite.config.ts' },
  mutate: ['src/lib/*.ts', '!src/lib/exports.ts', '!src/lib/goto.ts'],
  coverageAnalysis: 'perTest',
  reporters: ['clear-text', 'json', 'progress'],
  jsonReporter: { fileName: 'reports/mutation.json' },
  thresholds: { high: 90, low: 80, break: null },
  concurrency: 4,
  timeoutMS: 10000,
  // What no unit test reads, gigabytes of it Rust's build, isn't copied.
  ignorePatterns: ['/src-tauri/target', '/src-tauri/binaries', '/e2e/out', '/dist'],
  tempDirName: '.stryker-tmp',
  cleanTempDir: 'always',
};
