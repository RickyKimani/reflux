import type { Config } from 'prettier';

const config: Config = {
  semi: true,
  trailingComma: 'all',
  singleQuote: true,
  quoteProps: 'as-needed',
  jsxSingleQuote: false,

  bracketSpacing: true,
  bracketSameLine: false,
  arrowParens: 'always',

  printWidth: 120,
  tabWidth: 2,
  useTabs: false,
  endOfLine: 'lf',
  htmlWhitespaceSensitivity: 'css',

  plugins: ['prettier-plugin-svelte'],

  overrides: [
    {
      files: '**/*.svelte',
      options: {
        parser: 'svelte',
        svelteSortOrder: 'options-scripts-markup-styles',
        svelteAllowShorthand: true,
        svelteIndentScriptAndStyle: true,
      },
    },
  ],
};

export default config;
