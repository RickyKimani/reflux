import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// Criterion 11: every colour text is drawn in is at least 4.5:1 against every
// ground it's drawn on, in both themes (docs/ui-design.md's Colour; step 0's
// spike/m14/design/contrast.mjs, made a test). The ratio is WCAG 2's, from
// sRGB's relative luminance.
const tokens = readFileSync(join(__dirname, '..', 'src', 'tokens.css'), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');
const block = (selector: string): Record<string, string> => {
  const body = tokens.split(selector)[1]?.split('}')[0] ?? '';
  return Object.fromEntries([...body.matchAll(/--([\w-]+):\s*(#[0-9a-f]{6})/g)].map((m) => [m[1], m[2]]));
};
const light = block(':root {');
const themes = { light, dark: { ...light, ...block(":root[data-theme='dark'] {") } };

const luminance = (hex: string) => {
  const [r, g, b] = [1, 3, 5]
    .map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)) as [number, number, number];
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const ratio = (a: string, b: string) => {
  const [hi, lo] = [luminance(a), luminance(b)].sort((p, q) => q - p) as [number, number];
  return (hi + 0.05) / (lo + 0.05);
};

// What each ground has drawn on it.
const text = ['text', 'text-2', 'text-3', 'accent', 'ok', 'warn', 'error', 'vapour', 'liquid', 'liquid2', 'ink'];
const code = ['code-comment', 'code-key', 'code-number', 'code-unit', 'code-name'];
const pairs: [string[], string[]][] = [
  // The page, the chrome, a hovered row, a read-only field, a selected row.
  [text, ['bg', 'bg-chrome', 'bg-hover', 'bg-sunken', 'accent-bg']],
  // The editor's five code colours, on its page and on a selection.
  [code, ['bg', 'accent-bg']],
  // A refusal's bar and a stale or warning bar: their words, a name in them.
  [['text', 'text-2', 'error'], ['error-bg']],
  [['text', 'text-2', 'warn'], ['warn-bg']],
  // A push button (step 15): its word at rest, hovered and pressed, the
  // default's in the accent; a disabled one's at rest alone.
  [
    ['text', 'accent'],
    ['push', 'push-hover', 'push-active'],
  ],
  [['text-3'], ['push']],
];

describe('every text colour', () => {
  for (const [name, t] of Object.entries(themes))
    for (const [fores, grounds] of pairs)
      for (const f of fores)
        for (const g of grounds)
          it(`${name}: --${f} on --${g} is at least 4.5:1`, () => {
            expect(t[f], `--${f} in ${name}`).toMatch(/^#[0-9a-f]{6}$/);
            expect(t[g], `--${g} in ${name}`).toMatch(/^#[0-9a-f]{6}$/);
            expect(ratio(t[f] as string, t[g] as string)).toBeGreaterThanOrEqual(4.5);
          });

  it('reads both themes whole', () => {
    expect(Object.keys(themes.light).length).toBeGreaterThan(30);
    expect(Object.keys(block(":root[data-theme='dark'] {")).length).toBeGreaterThan(25);
  });

  it("measures as WCAG's examples do", () => {
    expect(ratio('#000000', '#ffffff')).toBeCloseTo(21, 10);
    expect(ratio('#ffffff', '#ffffff')).toBe(1);
    // #767676 on white is the lightest grey that passes, 4.54:1.
    expect(ratio('#767676', '#ffffff')).toBeCloseTo(4.54, 2);
  });
});
