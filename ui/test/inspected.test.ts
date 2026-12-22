import { describe, expect, it } from 'vitest';
import { editableRow, fieldText, typedValue } from '../src/lib/inspected';

// The inspector's values edited in place (M14 step 14): what a typed value
// is as `reflux/edit`'s `set` takes it, and which rows are edited so.
describe("the inspector's values", () => {
  it('show a string as itself where typing it back so gives the same string, else as the file writes it', () => {
    expect(fieldText('"cold"')).toBe('cold');
    expect(fieldText(' "230 K" ')).toBe('230 K');
    expect(fieldText("'let down'")).toBe('let down');
    for (const t of ['"true"', '"5"', '"[1]"', '"a\\nb"', '""', '" x"', '"x "', "''", '0.5', '["a", "b"]', 'true'])
      expect(fieldText(t)).toBe(t);
    for (const t of ['"cold"', '"230 K"', "'let down'", '"2*x"']) expect(typedValue(fieldText(t))).toBe(fieldText(t));
    // A string with an escape is the file's text whole, not its tail.
    expect(fieldText('"a\\"b"')).toBe('"a\\"b"');
  });

  it('are numbers, booleans, lists and strings as JSON reads them', () => {
    expect(typedValue('0.75')).toBe(0.75);
    expect(typedValue(' 3 ')).toBe(3);
    expect(typedValue('true')).toBe(true);
    expect(typedValue('["a", "b"]')).toEqual(['a', 'b']);
    expect(typedValue('"240 K"')).toBe('240 K');
  });

  it('are a quantity or an expression unquoted, or a TOML literal string, as their text', () => {
    expect(typedValue('250 K')).toBe('250 K');
    expect(typedValue('2*x + 1')).toBe('2*x + 1');
    expect(typedValue("'C:\\data'")).toBe('C:\\data');
    expect(typedValue("'it''s'")).toBe("'it''s'");
    expect(typedValue('')).toBe('');
    // Typed with spaces about it: the same.
    expect(typedValue("  'a b'  ")).toBe('a b');
    expect(typedValue('  250 K ')).toBe('250 K');
  });

  it("are a unit's or a feed's own bare keys", () => {
    expect(editableRow('unit.cooler', 'outlet_T')).toEqual(['unit', 'cooler', 'outlet_T']);
    expect(editableRow('feed.feed', 'T')).toEqual(['feed', 'feed', 'T']);
    expect(editableRow('unit.let down', 'outlet-P')).toEqual(['unit', 'let down', 'outlet-P']);
    // A dotted or quoted key, another table's row, an array table's later row: not in place.
    expect(editableRow('unit.cooler', 'a.b')).toBe(null);
    expect(editableRow('stream.unit.cooler', 'T')).toBe(null);
    expect(editableRow('unit.cooler', '"T"')).toBe(null);
    expect(editableRow('spec.target', 'value')).toBe(null);
    expect(editableRow('model.pairs@12', 'kij')).toBe(null);
    expect(editableRow('unit.cooler@40', 'T')).toBe(null);
    expect(editableRow('unit.cooler', '1x')).toBe(null);
  });
});
