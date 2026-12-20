import js from '@eslint/js';
import svelte from 'eslint-plugin-svelte';
import globals from 'globals';
import ts from 'typescript-eslint';

// Criterion 10: only src/shell.ts may import Tauri, so the application runs in
// a browser against a service the test harness starts.
const noTauri = {
  'no-restricted-imports': [
    'error',
    {
      patterns: [{ group: ['@tauri-apps/*'], message: 'Only src/shell.ts talks to Tauri (D2).' }],
    },
  ],
};

export default ts.config(
  { ignores: ['dist/', 'src-tauri/', 'node_modules/', 'reports/', '.stryker-tmp/'] },
  js.configs.recommended,
  ...ts.configs.strict,
  ...svelte.configs.recommended,
  {
    languageOptions: { globals: { ...globals.browser, ...globals.node } },
    rules: { ...noTauri, '@typescript-eslint/no-unused-vars': ['error', { argsIgnorePattern: '^_' }] },
  },
  {
    files: ['**/*.svelte', '**/*.svelte.ts'],
    languageOptions: { parserOptions: { parser: ts.parser, extraFileExtensions: ['.svelte'] } },
  },
  { files: ['src/shell.ts'], rules: { 'no-restricted-imports': 'off' } },
);
