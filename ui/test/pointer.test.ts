import { describe, expect, it, vi } from 'vitest';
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

describe('what waits for a button to come up', () => {
  it('goes at once with none down', async () => {
    let gone = false;
    void new Pointer().released().then(() => (gone = true));
    await Promise.resolve();
    expect(gone).toBe(true);
  });
  it('goes after the click the press makes, all of it, once', async () => {
    vi.useFakeTimers();
    const p = new Pointer();
    const said: string[] = [];
    p.pressed(true);
    void p.released().then(() => said.push('a'));
    void p.released().then(() => said.push('b'));
    await vi.runAllTimersAsync();
    expect(said).toEqual([]);
    p.pressed(false);
    await Promise.resolve();
    said.push('click');
    await vi.runAllTimersAsync();
    expect(said).toEqual(['click', 'a', 'b']);
    p.pressed(true);
    p.pressed(false);
    expect(vi.getTimerCount()).toBe(0);
    // A second button pressed while one is down is no button up.
    p.pressed(true);
    void p.released().then(() => said.push('c'));
    p.pressed(true);
    await vi.runAllTimersAsync();
    expect(said).toHaveLength(3);
    vi.useRealTimers();
  });
});
