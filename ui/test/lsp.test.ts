import { describe, expect, it } from 'vitest';
import { contains, offsetAt, positionAt } from '../src/lib/lsp';
import { baseName, nameOf, pathOf, untitledUri, uriOf } from '../src/lib/uri';

describe('positions', () => {
  const text = 'ab\ncdé\n\nf😀g';
  it('turns positions and offsets each into the other, UTF-16 as the session asks', () => {
    for (let o = 0; o <= text.length; o++) expect(offsetAt(text, positionAt(text, o))).toBe(o);
    expect(positionAt(text, 0)).toEqual({ line: 0, character: 0 });
    expect(positionAt(text, 3)).toEqual({ line: 1, character: 0 });
    expect(positionAt(text, 7)).toEqual({ line: 2, character: 0 });
    expect(positionAt(text, 10)).toEqual({ line: 3, character: 2 });
    expect(offsetAt(text, { line: 3, character: 3 })).toBe(11);
  });
  it('keeps a position to its line, and the text', () => {
    expect(offsetAt(text, { line: 0, character: 99 })).toBe(2);
    expect(offsetAt(text, { line: 9, character: 0 })).toBe(text.length);
    expect(offsetAt(text, { line: 1, character: -4 })).toBe(3);
    expect(positionAt(text, -5)).toEqual({ line: 0, character: 0 });
    expect(positionAt(text, 999)).toEqual(positionAt(text, text.length));
  });
  it('holds a range with its ends', () => {
    const r = { start: { line: 1, character: 2 }, end: { line: 3, character: 1 } };
    expect(contains(r, { line: 1, character: 2 })).toBe(true);
    expect(contains(r, { line: 3, character: 1 })).toBe(true);
    expect(contains(r, { line: 2, character: 99 })).toBe(true);
    expect(contains(r, { line: 1, character: 1 })).toBe(false);
    expect(contains(r, { line: 3, character: 2 })).toBe(false);
    expect(contains(r, { line: 0, character: 5 })).toBe(false);
    expect(contains(r, { line: 4, character: 0 })).toBe(false);
  });
});

describe('URIs', () => {
  it("are the service's: file:///C:/… and file:///home/…", () => {
    expect(uriOf('C:\\Users\\me\\a b.toml')).toBe('file:///C:/Users/me/a%20b.toml');
    expect(uriOf('C:/x/y.toml')).toBe('file:///C:/x/y.toml');
    expect(uriOf('/home/me/y.toml')).toBe('file:///home/me/y.toml');
  });
  it('give their paths back', () => {
    expect(pathOf('file:///C:/Users/me/a%20b.toml', true)).toBe('C:\\Users\\me\\a b.toml');
    expect(pathOf('file:///home/me/y.toml', false)).toBe('/home/me/y.toml');
    expect(pathOf('untitled:flowsheet-1.toml', true)).toBeNull();
    for (const p of ['/home/me/x y#1.toml', '/tmp/a%b.toml']) expect(pathOf(uriOf(p), false)).toBe(p);
  });
  it('name files and new documents', () => {
    expect(baseName('C:\\a\\b\\reference.toml')).toBe('reference.toml');
    expect(baseName('/a/b/c.toml')).toBe('c.toml');
    expect(untitledUri(3)).toBe('untitled:flowsheet-3.toml');
    expect(nameOf(untitledUri(3))).toBe('flowsheet-3.toml');
    expect(nameOf(uriOf('C:\\a b\\my plant.toml'))).toBe('my plant.toml');
    expect(nameOf('file:///home/me/x.toml')).toBe('x.toml');
  });
  it('counts a line that is empty at the start of the text', () => {
    expect(offsetAt('\nab', { line: 1, character: 1 })).toBe(2);
    expect(offsetAt('\nab', { line: 0, character: 5 })).toBe(0);
    expect(positionAt('\nab', 2)).toEqual({ line: 1, character: 1 });
  });
  it("names a URI's parts, never a colon that isn't a drive's, and one leading slash however many", () => {
    expect(uriOf('/home/u/a:b.toml')).toBe('file:///home/u/a%3Ab.toml');
    expect(uriOf('//home/u/a.toml')).toBe('file:///home/u/a.toml');
  });
});
