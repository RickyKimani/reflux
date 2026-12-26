import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { groundOf, themes as listed } from '../src/lib/settings';

// Every colour text is drawn in is at least 4.5:1 against every ground it's
// drawn on, and 7:1 in a high contrast theme, in every theme Settings lists
// (docs/ui-design.md's Colour; M14's criterion 11, M15's 6). The ratio is
// WCAG 2's, from sRGB's relative luminance.
const tokens = readFileSync(join(__dirname, '..', 'src', 'tokens.css'), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');
const block = (selector: string): Record<string, string> => {
  const body = tokens.split(selector)[1]?.split('}')[0] ?? '';
  return Object.fromEntries([...body.matchAll(/--([\w-]+):\s*(#[0-9a-f]{6})/g)].map((m) => [m[1], m[2]]));
};
const own = listed.filter((t) => t.ground !== null);
const themes: Record<string, Record<string, string>> = Object.fromEntries(
  own.map((t) => [t.id, block(`[data-theme='${t.id}'] {`)]),
);
const leastIn = (theme: string) => (theme.startsWith('contrast-') ? 7 : 4.5);

type Three = [number, number, number];
const linear = (hex: string): Three =>
  [1, 3, 5]
    .map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)) as Three;
const luminance = (hex: string) => {
  const [r, g, b] = linear(hex);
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
          it(`${name}: --${f} on --${g} is at least ${leastIn(name)}:1`, () => {
            expect(t[f], `--${f} in ${name}`).toMatch(/^#[0-9a-f]{6}$/);
            expect(t[g], `--${g} in ${name}`).toMatch(/^#[0-9a-f]{6}$/);
            expect(ratio(t[f] as string, t[g] as string)).toBeGreaterThanOrEqual(leastIn(name));
          });

  it('is given by every theme listed, and tokens.css has no theme besides', () => {
    const names = Object.keys(themes.light ?? {});
    expect(names.length).toBe(32);
    for (const t of own) expect(Object.keys(themes[t.id] ?? {}), t.id).toEqual(names);
    expect([...tokens.matchAll(/\[data-theme='([\w-]+)'\]/g)].map((m) => m[1])).toEqual(own.map((t) => t.id));
  });

  it('is on the ground its theme says: the title bar, the logo and the editor go by it', () => {
    for (const t of own) {
      const scheme = tokens.split(`[data-theme='${t.id}'] {`)[1]?.match(/color-scheme: (\w+);/)?.[1];
      expect(scheme, t.id).toBe(t.ground);
      expect(luminance(themes[t.id]?.bg as string) > 0.5 ? 'light' : 'dark', t.id).toBe(groundOf(t.id));
    }
  });

  it("measures as WCAG's examples do", () => {
    expect(ratio('#000000', '#ffffff')).toBeCloseTo(21, 10);
    expect(ratio('#ffffff', '#ffffff')).toBe(1);
    // #767676 on white is the lightest grey that passes, 4.54:1.
    expect(ratio('#767676', '#ffffff')).toBeCloseTo(4.54, 2);
  });
});

// Criterion 6: a stream's phase is told by its colour, so the three are apart
// for each common colour blindness too. Machado, Oliveira and Fernandes'
// matrices (2009) for a whole loss of each cone, on linear sRGB, and the
// distance in Ottosson's OKLab, times 100. Two apart is about the least seen.
const mul = (m: Three[], v: Three): Three => m.map((r) => r[0] * v[0] + r[1] * v[1] + r[2] * v[2]) as Three;
const eyes: Record<string, Three[]> = {
  usual: [
    [1, 0, 0],
    [0, 1, 0],
    [0, 0, 1],
  ],
  protanopia: [
    [0.152286, 1.052583, -0.204868],
    [0.114503, 0.786281, 0.099216],
    [-0.003882, -0.048116, 1.051998],
  ],
  deuteranopia: [
    [0.367322, 0.860646, -0.227968],
    [0.280085, 0.672501, 0.047413],
    [-0.01182, 0.04294, 0.968881],
  ],
  tritanopia: [
    [1.255528, -0.076749, -0.178779],
    [-0.078411, 0.930809, 0.147602],
    [0.004733, 0.691367, 0.3039],
  ],
};
const oklab = (rgb: Three): Three => {
  const lms = mul(
    [
      [0.4122214708, 0.5363325363, 0.0514459929],
      [0.2119034982, 0.6806995451, 0.1073969566],
      [0.0883024619, 0.2817188376, 0.6299787005],
    ],
    rgb.map((v) => Math.min(Math.max(v, 0), 1)) as Three,
  ).map(Math.cbrt) as Three;
  return mul(
    [
      [0.2104542553, 0.793617785, -0.0040720468],
      [1.9779984951, -2.428592205, 0.4505937099],
      [0.0259040371, 0.7827717662, -0.808675766],
    ],
    lms,
  );
};
const apart = (a: string, b: string, eye: Three[]) => {
  const [p, q] = [oklab(mul(eye, linear(a))), oklab(mul(eye, linear(b)))];
  return 100 * Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]);
};

describe('the phases', () => {
  const pairsOfPhases = [
    ['vapour', 'liquid'],
    ['vapour', 'liquid2'],
    ['liquid', 'liquid2'],
  ] as const;
  for (const [name, t] of Object.entries(themes))
    for (const [eye, matrix] of Object.entries(eyes))
      it(`${name}: are at least 8 apart, ${eye === 'usual' ? 'to the usual eye' : `with ${eye}`}`, () => {
        for (const [a, b] of pairsOfPhases)
          expect(apart(t[a] as string, t[b] as string, matrix), `${a} and ${b}`).toBeGreaterThanOrEqual(8);
      });

  it('are measured as Ottosson and Machado do', () => {
    // OKLab's own: white is (1, 0, 0), black (0, 0, 0).
    expect(apart('#ffffff', '#000000', eyes.usual as Three[])).toBeCloseTo(100, 4);
    // A grey stays a grey, whichever cone is missing: each matrix's rows sum to 1.
    for (const m of Object.values(eyes)) for (const r of m) expect(r[0] + r[1] + r[2]).toBeCloseTo(1, 5);
    // Dark's two liquids as they were (M14), 5.9 apart with deuteranopia.
    expect(apart('#4cc3cf', '#b49af0', eyes.deuteranopia as Three[])).toBeCloseTo(5.9, 1);
  });
});
