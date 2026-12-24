import { describe, expect, it } from 'vitest';
import { nextItem } from '../src/lib/menu';

const off = { disabled: true };
const on = {};

describe("a menu's rows by the arrow keys", () => {
  it('go round, past the disabled ones', () => {
    const rows = [off, on, off, on, on];
    expect(nextItem(rows, -1, 1)).toBe(1);
    expect(nextItem(rows, 1, 1)).toBe(3);
    expect(nextItem(rows, 4, 1)).toBe(1);
    expect(nextItem(rows, -1, -1)).toBe(4);
    expect(nextItem(rows, 1, -1)).toBe(4);
    expect(nextItem(rows, 3, -1)).toBe(1);
    expect(nextItem([on, on], 0, -1)).toBe(1);
    expect(nextItem([on, on, on], -1, 1)).toBe(0);
    expect(nextItem([on, on, on], -1, -1)).toBe(2);
  });
  it('stay on the only one, and are nowhere with none', () => {
    expect(nextItem([off, on], 1, 1)).toBe(1);
    expect(nextItem([on], -1, -1)).toBe(0);
    expect(nextItem([off, off], -1, 1)).toBe(-1);
    expect(nextItem([], -1, 1)).toBe(-1);
  });
});
