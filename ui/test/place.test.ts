import { describe, expect, it } from 'vitest';
import { atPointer, beside, broughtIn, type Rect } from '../src/lib/place';

// Where a unit's form and a menu open (the owner's review of 2026-12-23):
// beside the block and whole in view, hiding as little as they can.
const at = (l: number, t: number, w = 40, h = 40): Rect => ({ l, t, r: l + w, b: t + h });
const box = { w: 300, h: 200 };
const view = { w: 1000, h: 800 };

describe('a block brought into view', () => {
  const v = { x: 24, y: 10, k: 1.5 };

  it('moves nothing for one in view with room round it', () => {
    expect(broughtIn(v, at(40, 40), view)).toBe(v);
    expect(broughtIn(v, at(920, 720), view)).toBe(v);
  });

  it('moves the view the least that shows it, each way alone', () => {
    expect(broughtIn(v, at(39, 300), view)).toEqual({ x: 25, y: 10, k: 1.5 });
    expect(broughtIn(v, at(-100, 300), view)).toEqual({ x: 164, y: 10, k: 1.5 });
    expect(broughtIn(v, at(1000, 300), view)).toEqual({ x: -56, y: 10, k: 1.5 });
    expect(broughtIn(v, at(300, -60), view)).toEqual({ x: 24, y: 110, k: 1.5 });
    expect(broughtIn(v, at(300, 721), view)).toEqual({ x: 24, y: 9, k: 1.5 });
    expect(broughtIn(v, at(2000, 2000), view)).toEqual({ x: -1056, y: -1270, k: 1.5 });
  });

  it('shows the head of one bigger than the view', () => {
    expect(broughtIn(v, at(500, 1000, 40, 900), view)).toEqual({ x: 24, y: -950, k: 1.5 });
  });
});

describe('a form beside its block', () => {
  it('opens at its right, level with it, a gap between', () => {
    expect(beside(at(100, 100), box, view)).toEqual({ x: 148, y: 100 });
  });

  it('opens on the next side with room, and stays whole in view', () => {
    // No room at the right: the left; pushed up from the foot.
    expect(beside(at(900, 700), box, view)).toEqual({ x: 592, y: 592 });
    // Pushed down from the top.
    expect(beside(at(100, 2), box, view)).toEqual({ x: 148, y: 8 });
    // Neither side: below, level with its left, then above.
    const wide = at(200, 100, 600, 40);
    expect(beside(wide, box, view)).toEqual({ x: 200, y: 148 });
    expect(beside(at(200, 600, 600, 40), box, view)).toEqual({ x: 200, y: 392 });
    // Below, kept in from the right edge.
    expect(beside(at(250, 100, 740, 40), { w: 800, h: 200 }, view)).toEqual({ x: 192, y: 148 });
  });

  it('has room exactly to the gap, and not a pixel past it', () => {
    // 100 + 40 + 8 + 300 + 8 = 456.
    expect(beside(at(100, 100), box, { w: 456, h: 800 })).toEqual({ x: 148, y: 100 });
    expect(beside(at(100, 100), box, { w: 455, h: 800 })).toEqual({ x: 100, y: 148 });
    // The left from 8 + 300 + 8.
    expect(beside(at(316, 100), box, { w: 400, h: 800 })).toEqual({ x: 8, y: 100 });
    expect(beside(at(315, 100), box, { w: 400, h: 800 })).toEqual({ x: 92, y: 148 });
    // Above from 8 + 200 + 8, where nothing else has room.
    const wide = (t: number) => at(20, t, 360, 40);
    expect(beside(wide(216), box, { w: 400, h: 300 })).toEqual({ x: 20, y: 8 });
    expect(beside(wide(215), box, { w: 400, h: 300 })).toEqual({ x: 92, y: 92 });
    // Below to the foot, exactly.
    expect(beside(wide(20), box, { w: 400, h: 276 })).toEqual({ x: 20, y: 68 });
    expect(beside(wide(20), box, { w: 400, h: 275 })).toEqual({ x: 92, y: 67 });
  });

  it('takes the side where it hides the fewest others, the first where they are even', () => {
    const of = at(400, 300);
    const right = at(500, 320);
    const left = at(200, 320);
    expect(beside(of, box, view, [right])).toEqual({ x: 92, y: 300 });
    expect(beside(of, box, view, [right, left])).toEqual({ x: 400, y: 92 });
    // One on every side: the right again.
    expect(beside(of, box, view, [right, left, at(402, 400), at(402, 200)])).toEqual({ x: 448, y: 300 });
    expect(beside(of, box, view, [], ['below', 'right'])).toEqual({ x: 400, y: 348 });
    // One that only touches it isn't hidden.
    for (const o of [at(748, 320), at(408, 320), at(500, 500), at(500, 260)])
      expect(beside(of, box, view, [o]), JSON.stringify(o)).toEqual({ x: 448, y: 300 });
    for (const o of [at(747, 320), at(409, 320), at(500, 499), at(500, 261)])
      expect(beside(of, box, view, [o]).x, JSON.stringify(o)).not.toBe(448);
  });

  it("with room on none is at the view's right foot, never off its corner", () => {
    expect(beside(at(100, 100), box, { w: 320, h: 230 })).toEqual({ x: 12, y: 22 });
    expect(beside(at(100, 100), box, { w: 200, h: 100 })).toEqual({ x: 8, y: 8 });
  });
});

describe('a menu at the pointer', () => {
  it('opens down and right, or back from the edges', () => {
    const menu = { w: 200, h: 100 };
    expect(atPointer({ x: 50, y: 60 }, menu, view)).toEqual({ x: 50, y: 60 });
    expect(atPointer({ x: 800, y: 700 }, menu, view)).toEqual({ x: 800, y: 700 });
    expect(atPointer({ x: 801, y: 701 }, menu, view)).toEqual({ x: 601, y: 700 });
    expect(atPointer({ x: 150, y: 50 }, menu, { w: 160, h: 80 })).toEqual({ x: 0, y: 0 });
  });
});
