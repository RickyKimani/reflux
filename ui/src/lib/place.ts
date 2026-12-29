// Where a form or a menu opens: beside what it's about, never over it while
// there's room on any side, and always whole in view.

export interface Rect {
  l: number;
  t: number;
  r: number;
  b: number;
}

export type Side = 'right' | 'left' | 'below' | 'above';

/** The gap kept from the block and the view's edges, px. */
const gap = 8;

/** How much of `others` a box at (x, y) would hide: how many of them it's over. */
const hides = (x: number, y: number, box: { w: number; h: number }, others: readonly Rect[]): number =>
  others.filter((o) => o.l < x + box.w && o.r > x && o.t < y + box.h && o.b > y).length;

/**
 * A w × h box's corner beside `of` in a W × H view: of the sides with room
 * for it, the one where it hides the fewest `others`, the first of `order`
 * where they're even; level with the block, and pushed along that side to
 * stay in view. With room on none, at the view's right foot. One that's in use
 * keeps the side it's on (`kept`) while it has room there, however it grows.
 */
export function beside(
  of: Rect,
  box: { w: number; h: number },
  view: { w: number; h: number },
  others: readonly Rect[] = [],
  order: readonly Side[] = ['right', 'left', 'below', 'above'],
  kept: Side | null = null,
): { x: number; y: number } {
  const within = (v: number, size: number, room: number) => Math.max(gap, Math.min(v, room - size - gap));
  const x = within(of.l, box.w, view.w);
  const y = within(of.t, box.h, view.h);
  let best: { x: number; y: number } | null = null;
  let least = Infinity;
  const spots: Record<Side, { x: number; y: number }> = {
    right: { x: of.r + gap, y },
    left: { x: of.l - gap - box.w, y },
    below: { x, y: of.b + gap },
    above: { x, y: of.t - gap - box.h },
  };
  const fits = (p: { x: number; y: number }): boolean =>
    p.x >= gap && p.y >= gap && p.x + box.w + gap <= view.w && p.y + box.h + gap <= view.h;
  if (kept && fits(spots[kept])) return spots[kept];
  for (const s of order) {
    const p = spots[s];
    if (!fits(p)) continue;
    const n = hides(p.x, p.y, box, others);
    if (n < least) [best, least] = [p, n];
  }
  return best ?? { x: Math.max(gap, view.w - box.w - gap), y: Math.max(gap, view.h - box.h - gap) };
}

/** Which side of `of` a box beside it is on, by its corner; none for one over it. */
export function sideOf(p: { x: number; y: number }, box: { w: number; h: number }, of: Rect): Side | null {
  if (p.x >= of.r) return 'right';
  if (p.x + box.w <= of.l) return 'left';
  if (p.y >= of.b) return 'below';
  return p.y + box.h <= of.t ? 'above' : null;
}

/** The view of a drawing: its corner, px, and its scale. */
export interface View {
  x: number;
  y: number;
  k: number;
}

/** Room kept round a block brought into view, px. */
const clear = 40;

/** A view moved the least that shows `of` (px in it) whole with room round it; one that does already, itself. */
export function broughtIn(v: View, of: Rect, size: { w: number; h: number }): View {
  // Back from the far edge, but never past the near one.
  const by = (lo: number, hi: number, room: number): number => Math.max(clear - lo, Math.min(0, room - clear - hi));
  const dx = by(of.l, of.r, size.w);
  const dy = by(of.t, of.b, size.h);
  return dx || dy ? { ...v, x: v.x + dx, y: v.y + dy } : v;
}

/** A menu's corner at the pointer: opened down and right of it, or back from the window's edges. */
export const atPointer = (
  p: { x: number; y: number },
  box: { w: number; h: number },
  view: { w: number; h: number },
): { x: number; y: number } => ({
  x: p.x + box.w <= view.w ? p.x : Math.max(0, p.x - box.w),
  y: Math.max(0, Math.min(p.y, view.h - box.h)),
});

/** The least a list opens below its field with, px: with less, it opens above. */
const enough = 200;

/**
 * A list opened from a field, by the window: under it, or over it where
 * there's more room and too little under. `h` is what it wants; it's never
 * taller than its side has, nor off the window's right.
 */
export function dropped(
  of: Rect,
  box: { w: number; h: number },
  view: { w: number; h: number },
): { x: number; y: number; h: number; up: boolean } {
  const under = view.h - of.b - gap;
  const over = of.t - gap;
  const up = under < Math.min(box.h, enough) && over > under;
  const h = Math.max(0, Math.min(box.h, up ? over : under));
  return { x: Math.max(0, Math.min(of.l, view.w - box.w - gap)), y: up ? of.t - h : of.b, h, up };
}
