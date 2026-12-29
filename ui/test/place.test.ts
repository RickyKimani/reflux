import { describe, expect, it } from 'vitest';
import { atPointer, beside, broughtIn, dropped, sideOf, type Rect, type Side } from '../src/lib/place';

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

  it('keeps the side it is on while there is room there, whatever it hides', () => {
    const of = at(400, 300);
    const order: Side[] = ['right', 'left', 'below', 'above'];
    const spots = { right: { x: 448, y: 300 }, left: { x: 92, y: 300 }, below: { x: 400, y: 348 }, above: { x: 400, y: 92 } }; // prettier-ignore
    for (const side of order) {
      // Over a block there, and with every other side free.
      const p = spots[side];
      const on = at(p.x + 100, p.y + 60);
      expect(beside(of, box, view, [on], order), side).not.toEqual(p);
      expect(beside(of, box, view, [on], order, side), side).toEqual(p);
      expect(sideOf(p, box, of)).toBe(side);
    }
    // Grown too tall for above, it goes where there's room.
    expect(beside(of, { w: 300, h: 284 }, view, [], order, 'above')).toEqual({ x: 400, y: 8 });
    expect(beside(of, { w: 300, h: 285 }, view, [], order, 'above')).toEqual({ x: 448, y: 300 });
    // Touching the block, it's still beside it; over it, it's on no side.
    expect(sideOf({ x: 440, y: 300 }, box, of)).toBe('right');
    expect(sideOf({ x: 100, y: 300 }, box, of)).toBe('left');
    expect(sideOf({ x: 400, y: 340 }, box, of)).toBe('below');
    expect(sideOf({ x: 400, y: 100 }, box, of)).toBe('above');
    expect(sideOf({ x: 400, y: 101 }, box, of)).toBe(null);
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

describe('a list opened from its field', () => {
  const field = (t: number, l = 100): Rect => ({ l, t, r: l + 120, b: t + 22 });
  const list = { w: 344, h: 400 };
  it('is under it, as tall as it wants or as there is room for', () => {
    expect(dropped(field(100), list, view)).toEqual({ x: 100, y: 122, h: 400, up: false });
    const low = dropped(field(400), list, view);
    expect(low).toMatchObject({ y: 422, up: false });
    expect(low.h).toBeGreaterThan(200);
    expect(low.h).toBeLessThan(800 - 422);
  });
  it('is over it with too little room under and more above', () => {
    const up = dropped(field(600), list, view);
    expect(up).toEqual({ x: 100, y: 200, h: 400, up: true });
    // A short list still fits under.
    expect(dropped(field(600), { w: 344, h: 100 }, view)).toMatchObject({ y: 622, h: 100, up: false });
    // More room above only counts where there's too little under.
    expect(dropped(field(550), list, view).up).toBe(false);
    // As much as it wants, or as is enough, is enough; as much above as under is no more.
    expect([570, 571].map((t) => dropped(field(t), list, view).up)).toEqual([false, true]);
    expect([222, 221].map((h) => dropped(field(100), list, { w: 1000, h }).up)).toEqual([false, true]);
    // And too little under only where there's more above.
    expect(dropped(field(100), list, { w: 1000, h: 280 }).up).toBe(false);
    const tall = dropped(field(300), list, { w: 1000, h: 330 });
    expect(tall.up).toBe(true);
    expect(tall.y + tall.h).toBe(300);
    expect(tall.y).toBeGreaterThan(0);
  });
  it("keeps off the window's right, and never past its left", () => {
    const x = dropped(field(100, 900), list, view).x;
    expect(x + list.w).toBeLessThan(1000);
    expect(x + list.w).toBeGreaterThan(980);
    expect(dropped(field(100, 50), list, { w: 300, h: 800 }).x).toBe(0);
    // A window with no room under at all.
    const none = dropped(field(100), list, { w: 1000, h: 110 });
    expect(none.up).toBe(true);
    expect(none.y + none.h).toBe(100);
    expect(dropped({ l: 0, t: 0, r: 9, b: 22 }, list, { w: 1000, h: 20 }).h).toBe(0);
  });
});
