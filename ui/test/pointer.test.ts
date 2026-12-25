import { describe, expect, it } from 'vitest';
import { Pointer } from '../src/lib/pointer';

const at = (clientX: number, clientY: number) => ({ clientX, clientY });

describe('a pointer entering a row', () => {
  it('moved there, or had the row open under it', () => {
    const p = new Pointer();
    p.saw(at(100, 50));
    expect(p.moved(at(100, 50))).toBe(false);
    expect(p.moved(at(101, 50))).toBe(true);
    expect(p.moved(at(99, 50))).toBe(true);
    expect(p.moved(at(100, 51))).toBe(true);
    expect(p.moved(at(100, 49))).toBe(true);
  });
  it('is judged from where it was seen last', () => {
    const p = new Pointer();
    p.saw(at(100, 50));
    p.saw(at(200, 80));
    expect(p.moved(at(200, 80))).toBe(false);
    expect(p.moved(at(100, 50))).toBe(true);
  });
  it("counts a screen's pixel, not the rounding of one place", () => {
    const p = new Pointer();
    p.saw(at(100.4, 50));
    expect(p.moved(at(100, 50.5))).toBe(false);
    expect(p.moved(at(101.2, 50))).toBe(true);
  });
  it("hasn't moved if it was never seen", () => {
    expect(new Pointer().moved(at(3, 4))).toBe(false);
  });
});
