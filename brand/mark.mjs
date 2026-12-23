// reflux's mark: the top of a column, its condenser and drum, and the liquid
// going back in above the first tray. Only the drawing is here; build.mjs
// writes the files.

export const n = (v) => String(Math.round(v * 100) / 100);

/**
 * The mark's measures, from its top left corner, on a grid of 8: it is 240 by
 * 240 and every line is 8 thick. A length is a shape's outer size; a line's
 * place is its left or upper edge.
 */
export const full = {
  t: 8, // every line's thickness
  x: 0,
  D: 104,
  y: 80,
  R: 104,
  r: 16, // the column: its wall, its head's top, crown and knuckle radii
  yb: 240, // where it is cut
  cd: 56,
  ct: 0,
  zz: 6, // the condenser and its zigzag's thickness
  px: 184, // the line down to the drum and out of it
  dx: 136,
  dy: 80,
  dl: 104,
  dh: 48,
  dR: 48,
  dr: 10, // the drum
  level: true, // whether the drum shows its liquid
  ry: 152,
  neck: 64,
  aw: 40,
  g: 8, // the reflux line, its arrowhead's back and height, and the wall's gap beside it
  trays: [192, 216],
  th: 8,
  tw: 64,
};
/** The mark's width and height. */
export const side = 240;

/** The same drawing with `d` off every edge: a light mark on a dark ground looks heavier than it is. */
export const thinner = (m, d) => ({
  ...m,
  t: m.t - 2 * d,
  x: m.x + d,
  D: m.D - 2 * d,
  y: m.y + d,
  R: m.R - d,
  r: m.r - d,
  cd: m.cd - 2 * d,
  ct: m.ct + d,
  zz: m.zz - 2 * d,
  px: m.px + d,
  dx: m.dx + d,
  dy: m.dy + d,
  dl: m.dl - 2 * d,
  dh: m.dh - 2 * d,
  dR: m.dR - d,
  dr: m.dr - d,
  ry: m.ry + d,
  neck: m.neck - d,
  aw: m.aw - 2 * d * Math.sqrt(3),
  trays: m.trays.map((y) => y + d),
  th: m.th - 2 * d,
});

/**
 * The equipment and the liquid as two paths, the liquid's drawn first. Every
 * shape runs clockwise and every hole the other way, so the fill needs no rule.
 * `foot` is a tile's corner radius, its corner at (0, size): the wall ends on it.
 */
export function mark(m, k = 1, dx = 0, dy = 0, foot) {
  const { t } = m;
  const X = (v) => n(v * k + dx);
  const Y = (v) => n(v * k + dy);
  const arc = (r, sweep, x, y) => `A${n(r * k)} ${n(r * k)} 0 0 ${sweep} ${X(x)} ${Y(y)}`;
  /** Straight-sided, turned clockwise. */
  const poly = (...p) => {
    let area = 0;
    p.forEach(([x, y], i) => {
      const [u, v] = p[(i + 1) % p.length];
      area += x * v - u * y;
    });
    if (area < 0) p.reverse();
    return 'M' + p.map(([x, y]) => `${X(x)} ${Y(y)}`).join('L') + 'Z';
  };
  const box = (x, y, w, h) => poly([x, y], [x + w, y], [x + w, y + h], [x, y + h]);
  const disc = (x, y, r, sweep = 1) => `M${X(x - r)} ${Y(y)}` + arc(r, sweep, x + r, y) + arc(r, sweep, x - r, y) + 'Z';

  // A dished head over a diameter D: a crown of radius R, a knuckle of radius
  // r at each side, tangent. `h` is its depth and (u, v) where the arcs meet,
  // from the axis and from the top.
  const dish = (D, R, r) => {
    const a = D / 2 - r;
    const b = Math.sqrt((R - r) ** 2 - a * a);
    return { h: R - b, u: (R * a) / (R - r), v: R - (R * b) / (R - r) };
  };

  // the column's wall: up, over and down to the reflux line's gap, and back inside
  const mid = m.x + m.D / 2;
  const right = m.x + m.D;
  const o = dish(m.D, m.R, m.r);
  const i = dish(m.D - 2 * t, m.R - t, m.r - t);
  const axis = m.ry + t / 2;
  const above = m.ry - m.g;
  const below = m.ry + t + m.g;
  const end = (x) =>
    foot && x * k + dx < foot.r
      ? (foot.size - foot.r + Math.sqrt(foot.r ** 2 - (foot.r - x * k - dx) ** 2) - dy) / k
      : m.yb;
  const wall =
    `M${X(m.x)} ${Y(end(m.x))}V${Y(m.y + o.h)}` +
    arc(m.r, 1, mid - o.u, m.y + o.v) +
    arc(m.R, 1, mid + o.u, m.y + o.v) +
    arc(m.r, 1, right, m.y + o.h) +
    `V${Y(above)}H${X(right - t)}V${Y(m.y + o.h)}` +
    arc(m.r - t, 0, mid + i.u, m.y + t + i.v) +
    arc(m.R - t, 0, mid - i.u, m.y + t + i.v) +
    arc(m.r - t, 0, m.x + t, m.y + o.h) +
    `V${Y(end(m.x + t))}` +
    (end(m.x) === end(m.x + t) ? '' : `A${n(foot.r)} ${n(foot.r)} 0 0 1 ${X(m.x)} ${Y(end(m.x))}`) +
    'Z' +
    box(right - t, below, t, m.yb - below);

  // the line overhead, in two parts, and the condenser between them
  const cr = m.cd / 2;
  const cx = (mid + m.px + t / 2) / 2;
  const cy = m.ct + cr;
  const up = mid - t / 2;
  const over = cy - t / 2;
  const [w, e] = [cx - cr + t / 2, cx + cr - t / 2];
  const line =
    poly([up, m.y + t / 2], [up, over], [w, over], [w, over + t], [up + t, over + t], [up + t, m.y + t / 2]) +
    poly([e, over], [m.px + t, over], [m.px + t, m.dy + t / 2], [m.px, m.dy + t / 2], [m.px, over + t], [e, over + t]);
  const condenser = disc(cx, cy, cr) + (m.cd - 2 * t >= 2 ? disc(cx, cy, cr - t, 0) : '');
  const q = cr - t;
  const zigzag = m.zz
    ? bent(
        [
          [-0.66, 0.173],
          [-0.28, -0.485],
          [0.28, 0.485],
          [0.66, -0.173],
        ].map(([x, y]) => [cx + x * q, cy + y * q]),
        m.zz,
      )
    : null;

  // the drum, dished at both ends, `s` inside its outer edge
  const cyl = m.dy + m.dh / 2;
  const drum = (s, sweep) => {
    const d = dish(m.dh - 2 * s, m.dR - s, m.dr - s);
    const [l, r, a, b] = [m.dx + s, m.dx + m.dl - s, m.dy + s, m.dy + m.dh - s];
    const ends = (x, z, y0, y1) => arc(m.dr - s, sweep, x + z * d.v, y0) + arc(m.dR - s, sweep, x + z * d.v, y1);
    return sweep
      ? `M${X(l + d.h)} ${Y(a)}H${X(r - d.h)}` +
          ends(r, -1, cyl - d.u, cyl + d.u) +
          arc(m.dr - s, 1, r - d.h, b) +
          `H${X(l + d.h)}` +
          ends(l, 1, cyl + d.u, cyl - d.u) +
          arc(m.dr - s, 1, l + d.h, a) +
          'Z'
      : `M${X(l + d.h)} ${Y(a)}` +
          ends(l, 1, cyl - d.u, cyl + d.u) +
          arc(m.dr - s, 0, l + d.h, b) +
          `H${X(r - d.h)}` +
          ends(r, -1, cyl + d.u, cyl - d.u) +
          arc(m.dr - s, 0, r - d.h, a) +
          'Z';
  };
  const vessel = drum(0, 1) + (m.level ? drum(t, 0) : '');

  const trays = m.trays
    .map((y, j) => (j % 2 ? box(right - t - m.tw, y, m.tw + t / 2, m.th) : box(m.x + t / 2, y, m.tw + t / 2, m.th)))
    .join('');

  // the liquid: the drum's lower half, reaching under its wall, and the line back
  const s = t / 2;
  const d = dish(m.dh - 2 * s, m.dR - s, m.dr - s);
  const [l, r, b] = [m.dx + s, m.dx + m.dl - s, m.dy + m.dh - s];
  // Its level is on a whole pixel even where the drum is an odd number high.
  const level = Math.ceil(m.dh / 2) + m.dy;
  const slope = m.dR - s - Math.sqrt((m.dR - s) ** 2 - (level - cyl) ** 2);
  const held = m.level
    ? `M${X(l + slope)} ${Y(level)}H${X(r - slope)}` +
      arc(m.dR - s, 1, r - d.v, cyl + d.u) +
      arc(m.dr - s, 1, r - d.h, b) +
      `H${X(l + d.h)}` +
      arc(m.dr - s, 1, l + d.v, cyl + d.u) +
      arc(m.dR - s, 1, l + slope, level) +
      'Z'
    : '';
  // an arrowhead of 60°, unless a small size sets its tip on a pixel
  const { neck } = m;
  const tip = m.tip ?? neck - (m.aw / 2) * Math.sqrt(3);
  const back = poly(
    [m.px, b],
    [m.px + t, b],
    [m.px + t, m.ry + t],
    [neck, m.ry + t],
    [neck, axis + m.aw / 2],
    [tip, axis],
    [neck, axis - m.aw / 2],
    [neck, m.ry],
    [m.px, m.ry],
  );
  return { equipment: wall + line + condenser + (zigzag ? poly(...zigzag) : '') + vessel + trays, liquid: held + back };
}

/** A zigzag of thickness z through points, its corners mitred. */
function bent(p, z) {
  const normal = ([a, b], [c, d]) => {
    const s = Math.hypot(c - a, d - b);
    return [(b - d) / s, (c - a) / s];
  };
  const edge = (s) =>
    p.map((q, i) => {
      const u = normal(p[Math.max(i - 1, 0)], p[Math.max(i, 1)]);
      const v = i < p.length - 1 ? normal(q, p[i + 1]) : u;
      const [x, y] = [u[0] + v[0], u[1] + v[1]];
      const f = (s * z) / (x * x + y * y);
      return [q[0] + x * f, q[1] + y * f];
    });
  return [...edge(1), ...edge(-1).reverse()];
}

// ---- the icon's sizes, on whole pixels

/** Sizes too small for the full drawing, by hand: fewer trays, a solid drum, thicker lines. */
const hand = {
  24: {
    t: 2,
    x: 1,
    D: 10,
    y: 9,
    R: 9,
    r: 3,
    cd: 6,
    ct: 1,
    px: 17,
    dx: 14,
    dy: 8,
    dl: 8,
    dh: 5,
    dR: 5,
    dr: 1.4,
    ry: 15,
    tip: 4,
    neck: 8,
    aw: 6,
    g: 1,
    trays: [20],
    th: 2,
    tw: 4,
  },
  32: {
    t: 2,
    x: 2,
    D: 14,
    y: 12,
    R: 13,
    r: 3.4,
    cd: 8,
    ct: 2,
    px: 23,
    dx: 18,
    dy: 11,
    dl: 12,
    dh: 6,
    dR: 6,
    dr: 1.6,
    ry: 20,
    tip: 5,
    neck: 10,
    aw: 8,
    g: 1,
    trays: [27],
    th: 2,
    tw: 7,
  },
};

/** Every measure at a size, rounded so that each line starts and ends on a pixel's edge. */
export function fitted(size, share = size < 60 ? 0.84 : 0.77) {
  const k = (size * share) / side;
  const t = Math.max(2, Math.round(8 * k));
  const whole = (v) => Math.round(v * k);
  const even = (v) => 2 * Math.round((v * k - t) / 2) + t; // so that a line t wide sits in its middle
  const D = even(104);
  const dl = even(104);
  const cd = Math.max(even(56), 3 * t + 4 + (t % 2));
  const dh = Math.max(whole(48), 2 * t + 4);
  const middle = whole(136) + D / 2; // the drum's, from the column's left
  const x = Math.round((size - middle - dl / 2) / 2);
  const ct = Math.round((size * (1 - share)) / 2);
  const dy = ct + Math.max(whole(80), cd + t);
  const ry = Math.max(ct + whole(152), dy + dh + t + 1);
  const aw = 40 * k;
  const th = t;
  const step = Math.max(whole(24), 2 * th + 1);
  const trays = [];
  for (let y = Math.max(ct + whole(192), ry + t / 2 + aw / 2 + th); y + step <= size + 1; y += step)
    trays.push(Math.round(y));
  return {
    t,
    x,
    D,
    y: Math.max(ct + whole(80), cd + t),
    R: 104 * k,
    r: Math.max(16 * k, t + 1),
    cd,
    ct,
    zz: cd - 2 * t >= 6 ? Math.max(1.4, 6 * k) : 0,
    px: x + middle - t / 2,
    dx: x + middle - dl / 2,
    dy,
    dl,
    dh,
    dR: dh,
    dr: Math.max(10 * k, t + 0.4),
    level: true,
    ry,
    neck: x + t + whole(56),
    aw,
    g: Math.max(1, whole(8)),
    trays,
    th,
    tw: Math.round((D - 2 * t) * 0.75),
  };
}

/** 16 and 20 px's equipment and liquid, drawn on their pixels with lines of one. */
const dots = {
  16: {
    equipment:
      'M1 16V7L2 6H7L8 7V10H7V7H2V16ZM7 13H8V16H7Z' +
      'M4 6V2H7V1.6L7.6 1H9.4L10 1.6V2H13V6H12V3H10V3.4L9.4 4H7.6L7 3.4V3H5V6Z' +
      'M10.4 6H14.6L15 6.6V8.4L14.6 9H10.4L10 8.4V6.6Z' +
      'M2 14H6V15H2Z',
    liquid: 'M12 9H13V12H5V13L3 11.5L5 10V11H12Z',
  },
  20: {
    equipment:
      'M1 20V9L2.4 8H8.6L10 9V13H9V9H2V20ZM9 16H10V20H9Z' +
      'M5 8V3H9V2.6L9.6 2H12.4L13 2.6V3H17V8H16V4H13V4.4L12.4 5H9.6L9 4.4V4H6V8Z' +
      'M13.6 8H18.4L19 8.8V11.2L18.4 12H13.6L13 11.2V8.8Z' +
      'M2 18H7V19H2Z',
    liquid: 'M16 12H17V15H6V16.5L3 14.5L6 12.5V14H16Z',
  },
};

/** The drawing for 20 to 40 pixels, on a square of 32. */
export const small = hand[32];

const measures = (size) => hand[size] ?? (size === 30 ? shifted(hand[32], -1) : fitted(size));
const shifted = (m, d) => ({
  ...m,
  x: m.x + d,
  y: m.y + d,
  ct: m.ct + d,
  px: m.px + d,
  dx: m.dx + d,
  dy: m.dy + d,
  ry: m.ry + d,
  tip: m.tip + d,
  neck: m.neck + d,
  trays: m.trays.map((y) => y + d),
});

/** The mark on a tile of `size` pixels whose corners have radius r; the column runs off its bottom edge. */
export const onTile = (size, r, m = measures(size)) => dots[size] ?? mark({ ...m, yb: size }, 1, 0, 0, { size, r });
