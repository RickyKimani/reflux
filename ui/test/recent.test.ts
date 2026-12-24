import { describe, expect, it } from 'vitest';
import { folderOf, summaryOf, whenOpened } from '../src/lib/recent';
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
