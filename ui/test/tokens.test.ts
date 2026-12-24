import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// Criterion 11: no colour, size or font outside docs/ui-design.md's tokens
// (src/tokens.css). Every style the application has is read here.
const src = join(__dirname, '..', 'src');
const files = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory() ? files(join(dir, e.name)) : [join(dir, e.name)],
  );
const tokens = readFileSync(join(src, 'tokens.css'), 'utf8');
const styled = files(src).filter((f) => /\.(svelte|css)$/.test(f) && !f.endsWith('tokens.css'));
const css = (f: string) => {
  const t = readFileSync(f, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');
  return f.endsWith('.css') ? t : [...t.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map((m) => m[1]).join('\n');
};
const named = /(?<![-\w])(white|black|red|green|blue|gray|grey|silver|orange|yellow|purple|navy|teal|maroon)(?![-\w])/i;

describe('the styles', () => {
  it('are read from every component and stylesheet', () => {
    expect(styled.length).toBeGreaterThan(10);
  });
  for (const f of styled) {
    const name = f.slice(src.length + 1);
    const s = css(f);
    it(`${name}: names no colour, size or font of its own`, () => {
      const whole = readFileSync(f, 'utf8');
      expect(whole.match(/#[0-9a-fA-F]{3,8}\b/g) ?? [], 'a hex colour').toEqual([]);
      expect(whole.match(/\b(rgba?|hsla?|oklch|lab|lch)\(/g) ?? [], 'a colour function').toEqual([]);
      expect(s.match(/\b\d+(\.\d+)?(px|pt|rem)\b/g) ?? [], 'a size').toEqual([]);
      for (const m of s.matchAll(/([\w-]+)\s*:\s*([^;}]+)/g)) {
        const [, prop = '', value = ''] = m;
        if (/color|background|border|fill|stroke|outline/.test(prop))
          expect(value, `${prop}: ${value}`).not.toMatch(named);
        if (prop === 'font-family') expect(value.trim(), 'a font').toMatch(/^var\(--font-(ui|mono)\)$/);
        if (prop === 'font-size') expect(value.trim(), 'a type size').toMatch(/^var\(--text-(xs|sm|md|math)\)$/);
        if (prop === 'font-weight') expect(value.trim(), 'a weight').toMatch(/^(400|500|600)$/);
        if (prop === 'box-shadow' || prop === 'text-shadow') expect.fail(`${name} has a shadow: ${value}`);
        if (/^(transition|animation)/.test(prop)) expect.fail(`${name} moves: ${prop}`);
        if (/gradient\(/.test(value)) expect.fail(`${name} has a gradient: ${value}`);
      }
    });
    it(`${name}: uses only tokens that are defined`, () => {
      for (const m of readFileSync(f, 'utf8').matchAll(/var\((--[\w-]+)\)/g)) {
        expect(tokens, `${m[1]} in ${name}`).toContain(`${m[1]}:`);
      }
    });
  }
});

describe('the shell', () => {
  it('is the only module that imports Tauri (criterion 10)', () => {
    const importers = files(src)
      .filter(
        (f) =>
          /\.(ts|svelte)$/.test(f) &&
          /from\s+['"]@tauri-apps\/|import\(\s*['"]@tauri-apps\//.test(readFileSync(f, 'utf8')),
      )
      .map((f) => f.slice(src.length + 1).replace(/\\/g, '/'));
    expect(importers).toEqual(['shell.ts']);
  });
});
