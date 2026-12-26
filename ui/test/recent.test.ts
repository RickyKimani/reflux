import { describe, expect, it } from 'vitest';
import {
  badLook,
  fingerprint,
  folderOf,
  goneLook,
  lastResultOf,
  shortFolder,
  summaryOf,
  whenOpened,
  whyNotDrawn,
} from '../src/lib/recent';
import type { LoadedSheet, Sheet } from '../src/lib/diagram';
import { mostUnits } from '../src/lib/sketch';
import type { DocumentSymbol } from '../src/lib/lsp';
import reference from './fixtures/reference.json';
import reformer from './fixtures/reformer.json';

describe("a recent flowsheet's summary", () => {
  it('counts its components, feeds and units as the tree does', () => {
    expect(summaryOf(reference.text, reference.outline as DocumentSymbol[], 'Peng–Robinson')).toEqual({
      model: 'Peng–Robinson',
      components: 5,
      feeds: 1,
      units: 7,
    });
    expect(summaryOf(reformer.text, reformer.outline as DocumentSymbol[], '')).toEqual({
      model: '',
      components: 5,
      feeds: 1,
      units: 1,
    });
    expect(summaryOf('', [], '')).toEqual({ model: '', components: 0, feeds: 0, units: 0 });
  });
});

describe("a recent flowsheet's folder", () => {
  it('is its path up to its name, a root keeping its slash', () => {
    expect(folderOf('C:\\Users\\a\\x.toml')).toBe('C:\\Users\\a');
    expect(folderOf('C:/Users/a/x.toml')).toBe('C:/Users/a');
    expect(folderOf('/home/a/x.toml')).toBe('/home/a');
    expect(folderOf('C:\\x.toml')).toBe('C:\\');
    expect(folderOf('/x.toml')).toBe('/');
    expect(folderOf('x.toml')).toBe('');
    expect(folderOf('C:\\a/b\\x.toml')).toBe('C:\\a/b');
  });
});

describe('when a recent flowsheet was opened', () => {
  const at = (d: number, h: number, m: number) => new Date(2026, 11, d, h, m).getTime();
  const now = at(21, 19, 47);
  it('is today or yesterday with its time, local', () => {
    expect(whenOpened(at(21, 9, 5), now)).toBe('today, 09:05');
    expect(whenOpened(now, now)).toBe('today, 19:47');
    expect(whenOpened(at(21, 0, 0), now)).toBe('today, 00:00');
    expect(whenOpened(at(20, 23, 59), now)).toBe('yesterday, 23:59');
    expect(whenOpened(at(20, 0, 0), now)).toBe('yesterday, 00:00');
  });
  it("is a week's days by count, and older by date", () => {
    expect(whenOpened(at(19, 23, 59), now)).toBe('2 days ago');
    expect(whenOpened(at(15, 0, 0), now)).toBe('6 days ago');
    expect(whenOpened(at(14, 23, 59), now)).toBe('2026-12-14');
    expect(whenOpened(new Date(2025, 0, 3).getTime(), now)).toBe('2025-01-03');
  });
  it('is nothing when not kept, or ahead of now', () => {
    expect(whenOpened(undefined, now)).toBe('');
    expect(whenOpened(now + 1, now)).toBe('');
    expect(whenOpened(Number.NaN, now)).toBe('');
  });
});

describe("a recent flowsheet's folder, short", () => {
  it('is its last two names, whole when it has three or fewer', () => {
    expect(shortFolder('C:\\Users\\a\\Documents\\plant')).toBe('…\\Documents\\plant');
    expect(shortFolder('/home/a/work/plant')).toBe('…/work/plant');
    expect(shortFolder('C:\\Users\\a')).toBe('C:\\Users\\a');
    expect(shortFolder('/home/a/work')).toBe('/home/a/work');
    expect(shortFolder('C:\\')).toBe('C:\\');
    expect(shortFolder('')).toBe('');
    // Doubled and trailing slashes aren't names.
    expect(shortFolder('//a//b/c/')).toBe('//a//b/c/');
  });
});

describe("a text's fingerprint", () => {
  it('is the same for the same text, and moves with any character, its order and its length', () => {
    const text = 'format = 9\n[components]\nnames = ["water"]\n';
    expect(fingerprint(text)).toBe(fingerprint(`${text}`));
    const others = [
      text + ' ',
      text.slice(1),
      text.replace('9', '8'),
      text.replace('wa', 'aw'),
      text.toUpperCase(),
      '',
    ];
    expect(new Set([text, ...others].map(fingerprint)).size).toBe(7);
    expect(fingerprint(text)).toMatch(new RegExp(`^${text.length}\\.[0-9a-z]+$`));
  });
  it("tells apart a flowsheet's every edit of one character", () => {
    const seen = new Set<string>();
    for (let i = 0; i < reference.text.length; i++)
      seen.add(fingerprint(`${reference.text.slice(0, i)}~${reference.text.slice(i + 1)}`).split('.')[1] as string);
    expect(seen.size).toBe(reference.text.length);
  });
  it("is cyrb53's own, so a kept one still holds after an update", () => {
    // Its author's published values, 7929297801672961 and 8684336938537663.
    expect(fingerprint('a')).toBe(`1.${(7929297801672961).toString(36)}`);
    expect(fingerprint('b')).toBe(`1.${(8684336938537663).toString(36)}`);
    expect(fingerprint('')).toBe('0.wvjl67o803');
    expect(fingerprint('format = 9')).toBe('10.1qj1g5uxl18');
  });
});

describe('a last result, as the settings keep it', () => {
  it('is its text, its state and each phase known by name', () => {
    const kept = { text: '3.a', state: 'warning', phases: { a: 'vapour', b: 'liquid', c: 'both', d: 'none' } };
    expect(lastResultOf(kept)).toStrictEqual(kept);
    expect(lastResultOf({ ...kept, more: 1, phases: { a: 'vapour', b: 'plasma', c: 4 } })).toStrictEqual({
      ...kept,
      phases: { a: 'vapour' },
    });
    for (const state of ['solved', 'failed'])
      expect(lastResultOf({ text: '', state })).toEqual({ text: '', state, phases: {} });
    expect(lastResultOf({ text: '', state: 'solved', phases: 'vapour' })?.phases).toEqual({});
  });
  it("is nothing when it isn't one", () => {
    for (const x of [
      null,
      undefined,
      3,
      'solved',
      [],
      {},
      { text: 3, state: 'solved' },
      { text: 'a', state: 'running' },
    ])
      expect(lastResultOf(x), JSON.stringify(x)).toBe(null);
  });
});

describe('what the start page says of a file it looked at', () => {
  const of = (units: number) => ({ model: 'PR', components: 2, feeds: 1, units });
  const sheet = (units: number, feeds: number) =>
    ({ units: Array.from({ length: units }), feeds: Array.from({ length: feeds }) }) as unknown as LoadedSheet;
  it('is nothing for one that can be drawn', () => {
    expect(whyNotDrawn(of(1), sheet(1, 0))).toBe('');
    expect(whyNotDrawn(of(0), sheet(0, 1))).toBe('');
    expect(whyNotDrawn(of(mostUnits), sheet(mostUnits, 1))).toBe('');
  });
  it('is why, a sentence, for one that can’t', () => {
    expect(whyNotDrawn(of(mostUnits + 1), sheet(1, 1))).toBe('Its 151 units are too many to draw here.');
    expect(whyNotDrawn(of(0), sheet(0, 0))).toBe('Nothing on its diagram yet.');
    expect(whyNotDrawn(of(1), { why: 'the file has not loaded yet: unit "a" has no type' } as Sheet)).toBe(
      'Unit "a" has no type.',
    );
    expect(whyNotDrawn(of(1), { why: 'after it, the file has not loaded yet: x' } as Sheet)).toBe(
      'After it, the file has not loaded yet: x.',
    );
    expect(whyNotDrawn(of(1), null)).toBe('It has not loaded.');
  });
  it('is that it’s gone, or why it can’t be read', () => {
    expect(goneLook).toEqual({ modified: null, gone: true, text: '', summary: null, sheet: null, why: '' });
    expect(badLook(5, 'x', 'Not a flowsheet.')).toEqual({
      modified: 5,
      gone: false,
      text: 'x',
      summary: null,
      sheet: null,
      why: 'Not a flowsheet.',
    });
  });
});
