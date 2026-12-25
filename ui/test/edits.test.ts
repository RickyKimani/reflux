import { describe, expect, it } from 'vitest';
import { applyEdits, contentChanges, hexColour, minimalEdit, type TextChange, type TextEdit } from '../src/lib/edits';

const at = (l1: number, c1: number, l2: number, c2: number, newText: string): TextEdit => ({
  range: { start: { line: l1, character: c1 }, end: { line: l2, character: c2 } },
  newText,
});

describe("the service's text edits", () => {
  const text = 'format = 9\n\n[components]\nnames = ["water"]\n';
  it('are made together, each range in the text as given, in any order', () => {
    const edits = [at(3, 16, 3, 16, ', "methanol"'), at(0, 9, 0, 10, '8'), at(1, 0, 1, 0, '# x')];
    expect(applyEdits(text, edits)).toBe('format = 8\n# x\n[components]\nnames = ["water", "methanol"]\n');
    expect(applyEdits(text, [...edits].reverse())).toBe(applyEdits(text, edits));
    // At one place, an insertion goes before a replacement that starts
    // there; ending at one place, the replacement first.
    expect(applyEdits('abcdef', [at(0, 2, 0, 4, 'R'), at(0, 2, 0, 2, 'I')])).toBe('abIRef');
    expect(applyEdits('abcdef', [at(0, 5, 0, 5, 'I'), at(0, 3, 0, 5, 'R')])).toBe('abcRIf');
  });
  it('keep two insertions at one place in the order given', () => {
    expect(applyEdits('ab', [at(0, 1, 0, 1, 'x'), at(0, 1, 0, 1, 'y')])).toBe('axyb');
  });
  it('delete, and take a whole line out', () => {
    expect(applyEdits(text, [at(1, 0, 2, 0, '')])).toBe('format = 9\n[components]\nnames = ["water"]\n');
    expect(applyEdits(text, [])).toBe(text);
  });
  it('count characters as UTF-16, as LSP does', () => {
    expect(applyEdits('a = "𝛼β"\n', [at(0, 7, 0, 8, 'γ')])).toBe('a = "𝛼γ"\n');
  });
  it('refuse two that overlap, and one that ends before it starts', () => {
    expect(() => applyEdits(text, [at(0, 0, 0, 5, 'x'), at(0, 3, 0, 7, 'y')])).toThrow(/overlap/);
    expect(() => applyEdits(text, [at(0, 5, 0, 2, 'x')])).toThrow(/ends before/);
  });
});

// The smallest replacement worked in code points, as an oracle: the longest
// common start, then the longest common end that doesn't overlap it, each
// a whole number of code points, given back in UTF-16 offsets.
function byCodePoints(a: string, b: string): { start: number; end: number; text: string } | null {
  if (a === b) return null;
  const x = Array.from(a);
  const y = Array.from(b);
  let s = 0;
  while (s < x.length && s < y.length && x[s] === y[s]) s++;
  let e = 0;
  while (e < Math.min(x.length, y.length) - s && x[x.length - 1 - e] === y[y.length - 1 - e]) e++;
  const units = (cps: string[]) => cps.join('').length;
  return { start: units(x.slice(0, s)), end: units(x.slice(0, x.length - e)), text: y.slice(s, y.length - e).join('') };
}

describe("the editor's one replacement", () => {
  const replace = (a: string, b: string) => {
    const r = minimalEdit(a, b);
    return r ? a.slice(0, r.start) + r.text + a.slice(r.end) : a;
  };
  it('is nothing when the text is the same', () => {
    expect(minimalEdit('abc', 'abc')).toBeNull();
  });
  it('keeps the common start and end', () => {
    expect(minimalEdit('names = ["a"]', 'names = ["a", "b"]')).toEqual({ start: 12, end: 12, text: ', "b"' });
    expect(minimalEdit('aXb', 'ab')).toEqual({ start: 1, end: 2, text: '' });
    expect(minimalEdit('aaa', 'aaaa')).toEqual({ start: 3, end: 3, text: 'a' });
  });
  it('never splits a surrogate pair', () => {
    // 𝛼 and 𝛽 share their high surrogate.
    const r = minimalEdit('x𝛼y', 'x𝛽y');
    expect(r).toEqual({ start: 1, end: 3, text: '𝛽' });
    const s = minimalEdit('𝛼a', '𝛽a');
    expect(s?.start).toBe(0);
  });
  it('turns one text into the other, whatever the two are', () => {
    // A seeded sweep: random texts from a small alphabet, surrogates in it.
    // Each surrogate range's ends among them: U+10000 (D800 DC00), U+103FF
    // (D800 DFFF), U+10FC00 (DBFF DC00) and U+10FFFF (DBFF DFFF); and two
    // above the surrogates, U+E000 and U+FFFD, no halves of anything.
    const alphabet = [
      'a',
      'b',
      '\n',
      ' ',
      '𝛼',
      '𝛽',
      '"',
      '\u{10000}',
      '\u{103FF}',
      '\u{10FC00}',
      '\u{10FFFF}',
      '\uE000',
      '\uFFFD',
    ];
    let seed = 7;
    const next = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
    const word = () =>
      Array.from({ length: Math.floor(next() * 12) }, () => alphabet[Math.floor(next() * alphabet.length)]).join('');
    for (let i = 0; i < 2000; i++) {
      const a = word();
      const b = word();
      expect(replace(a, b), JSON.stringify([a, b])).toBe(b);
      const r = minimalEdit(a, b);
      if (r) {
        // No lone half of a pair at either edge.
        const cut = (s: string, k: number) =>
          k > 0 && k < s.length && /[\ud800-\udbff]/.test(s[k - 1] ?? '') && /[\udc00-\udfff]/.test(s[k] ?? '');
        expect(cut(a, r.start) || cut(a, r.end), JSON.stringify([a, b])).toBe(false);
      }
      expect(r, JSON.stringify([a, b])).toEqual(byCodePoints(a, b));
    }
  });
});

describe("didChange's changes (step 17)", () => {
  const at = (line: number, character: number) => ({ line, character });
  const change = (offset: number, length: number, text: string, start = at(0, 0), end = start): TextChange => ({
    range: { start, end },
    offset,
    length,
    text,
  });
  it("sends the editor's changes where they make the text", () => {
    // A keystroke; a line deleted; a letter after a surrogate pair (two units).
    const key = change(3, 0, 'x', at(0, 3));
    expect(contentChanges('abc\ndef', 'abcx\ndef', [key])).toEqual([{ range: key.range, text: 'x' }]);
    const gone = change(4, 4, '', at(1, 0), at(2, 0));
    expect(contentChanges('abc\ndef\nghi', 'abc\nghi', [gone])).toEqual([{ range: gone.range, text: '' }]);
    const emoji = change(3, 1, 'B', at(0, 3), at(0, 4));
    expect(contentChanges('a\u{1F600}b', 'a\u{1F600}B', [emoji])).toEqual([{ range: emoji.range, text: 'B' }]);
    // Two cursors, the later place first (Monaco's order): each in the text
    // the one before it left.
    const two = [change(2, 1, 'B', at(0, 2), at(0, 3)), change(0, 1, 'A', at(0, 0), at(0, 1))];
    expect(contentChanges('a b', 'A B', two)).toEqual(two.map((c) => ({ range: c.range, text: c.text })));
  });
  it("sends the whole text where they don't, or there are none", () => {
    // The earlier place first: applied in order, the second lands a place off.
    const ahead = [change(0, 0, 'xx'), change(1, 1, 'Y', at(0, 1), at(0, 2))];
    expect(contentChanges('ab', 'xxaY', ahead)).toEqual([{ text: 'xxaY' }]);
    expect(contentChanges('ab', 'abc', [])).toEqual([{ text: 'abc' }]);
    // None and nothing changed (the App's own text again): still what it is.
    expect(contentChanges('ab', 'ab', [])).toEqual([{ text: 'ab' }]);
    // A change the text didn't see: the whole.
    expect(contentChanges('ab', 'abc', [change(2, 0, 'd', at(0, 2))])).toEqual([{ text: 'abc' }]);
  });
});

describe('a colour', () => {
  it('is read as #rrggbb', () => {
    expect(hexColour('#1C4F8C')).toBe('#1c4f8c');
    expect(hexColour(' #abc ')).toBe('#aabbcc');
    expect(hexColour('#11223344')).toBe('#112233');
    expect(hexColour('rgb(28, 79, 140)')).toBe('#1c4f8c');
    expect(hexColour('rgba(28, 79, 140, 50% )')).toBe('#1c4f8c');
    expect(hexColour('rgba(0,0,0,0.5)')).toBe('#000000');
    expect(hexColour('rgb(0 0 255 / 50%)')).toBe('#0000ff');
  });
  it('is nothing when it is something else', () => {
    expect(hexColour('red')).toBeNull();
    expect(hexColour('rgb(300, 0, 0)')).toBeNull();
    expect(hexColour('#12')).toBeNull();
    expect(hexColour('')).toBeNull();
    // Whole: nothing before or after.
    for (const s of [
      'x#abc',
      '#abcx',
      'x#aabbcc',
      '#aabbccx',
      '#aabbccddx',
      'xrgb(1, 2, 3)',
      'rgb(1, 2, 3)x',
      'rgb(1, 2, 3, 0.5)x',
    ])
      expect(hexColour(s), s).toBeNull();
  });
});
