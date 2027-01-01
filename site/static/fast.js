// The figures you can touch, each one drawn if its page has it:
//   #loop           a recycle closed by four methods (home and /fast/)
//   #volume-figure  a volume searched for on an isotherm (/fast/)
//   #matrix-figure  a column's matrix (/fast/)
//   #dots           ten thousand flashes (/checked/)
'use strict';
(() => {
  const NS = 'http://www.w3.org/2000/svg';
  const svg = (name, attributes = {}, text) => {
    const e = document.createElementNS(NS, name);
    for (const [k, v] of Object.entries(attributes)) e.setAttribute(k, v);
    if (text !== undefined) e.textContent = text;
    return e;
  };
  const line = (points) => points.map(([x, y], i) => `${i ? 'L' : 'M'}${x.toFixed(1)} ${y.toFixed(1)}`).join('');
  const raised = (n) => String(n).replace(/./g, (c) => '⁻⁰¹²³⁴⁵⁶⁷⁸⁹'['-0123456789'.indexOf(c)]);
  /** Draws again when the place it has changes width, or the colours do. */
  const keep = (place, draw) => {
    let width = 0;
    new ResizeObserver(() => {
      if (place.clientWidth && place.clientWidth !== width) draw((width = place.clientWidth));
    }).observe(place);
    matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => draw(width));
  };

  // ---- The recycle.
  const loop = document.getElementById('loop');
  if (loop) {
    const methods = JSON.parse(loop.dataset.methods);
    const most = Math.max(...methods.map((m) => m.moves.length));
    const [high, low] = [1, -9.6]; // powers of ten
    keep(loop, (W) => {
      const narrow = W < 620;
      const H = narrow ? 320 : 380;
      const m = { l: 46, r: narrow ? 14 : 16, t: 12, b: 40 };
      // By the root of the pass, so that four passes and a hundred both have room.
      const x = (p) => m.l + (Math.sqrt(p - 1) / Math.sqrt(most - 1)) * (W - m.l - m.r);
      const y = (v) => m.t + ((high - Math.log10(v)) / (high - low)) * (H - m.t - m.b);
      const s = svg('svg', {
        viewBox: `0 0 ${W} ${H}`,
        role: 'img',
        'aria-label': 'How far each method’s guess still moves, pass by pass. The numbers are in the table below.',
      });
      for (let e = 0; e >= -9; e -= 3) {
        const at = y(10 ** e);
        s.append(svg('line', { x1: m.l, x2: W - m.r, y1: at, y2: at, class: e === -9 ? 'goal' : 'rule' }));
        s.append(svg('text', { x: m.l - 8, y: at + 4, 'text-anchor': 'end' }, e === 0 ? '1' : `10${raised(e)}`));
      }
      s.append(svg('text', { x: m.l + 6, y: y(1e-9) + 17 }, 'closed'));
      s.append(svg('line', { x1: m.l, x2: W - m.r, y1: H - m.b, y2: H - m.b, class: 'axis' }));
      for (const p of narrow ? [1, 4, 16, 50, 100] : [1, 4, 8, 16, 30, 50, 75, 100])
        if (p <= most)
          s.append(svg('text', { x: x(p), y: H - m.b + 18, 'text-anchor': p === most ? 'end' : 'middle' }, p));
      s.append(svg('text', { x: (m.l + W - m.r) / 2, y: H - 4, 'text-anchor': 'middle' }, 'pass'));
      const marks = svg('g');
      for (const c of [...methods].reverse()) {
        const points = c.moves.map((v, i) => [x(i + 1), y(v)]);
        s.append(svg('path', { d: line(points), class: `curve ${c.key}` }));
        const [ex, ey] = points.at(-1);
        marks.append(svg('circle', { cx: ex, cy: ey, r: 5, class: `dot ${c.key}` }));
        const name =
          c.key === 'direct'
            ? { x: ex, y: narrow ? ey - 26 : ey + 22, 'text-anchor': 'end' }
            : {
                x: ex + (c.key === 'wegstein' && narrow ? 0 : 10),
                y: ey - 8,
                'text-anchor': c.key === 'wegstein' && narrow ? 'end' : 'start',
              };
        marks.append(svg('text', { ...name, class: 'name' }, c.name));
      }
      s.append(marks);

      // Pointing at a pass says where each method is by then.
      const cross = svg('line', { y1: m.t, y2: H - m.b, class: 'axis', visibility: 'hidden' });
      s.append(cross);
      const tip = document.createElement('div');
      tip.className = 'tip';
      tip.hidden = true;
      s.addEventListener('pointermove', (e) => {
        const px = ((e.clientX - s.getBoundingClientRect().left) / s.getBoundingClientRect().width) * W;
        const p = Math.round(((Math.max(px - m.l, 0) / (W - m.l - m.r)) * Math.sqrt(most - 1)) ** 2 + 1);
        if (p < 1 || p > most) return;
        cross.setAttribute('x1', x(p));
        cross.setAttribute('x2', x(p));
        cross.setAttribute('visibility', 'visible');
        const head = document.createElement('b');
        head.textContent = `Pass ${p}`;
        tip.replaceChildren(head);
        for (const c of methods) {
          const v = c.moves[p - 1];
          const e10 = v === undefined ? 0 : Math.floor(Math.log10(v));
          const row = document.createElement('div');
          row.textContent = `${c.name}: ${v === undefined ? `closed in ${c.moves.length}` : `${(v / 10 ** e10).toFixed(1)} × 10${raised(e10)}`}`;
          tip.append(row);
        }
        tip.hidden = false;
        const over = x(p) > W / 2;
        tip.style.left = over ? '' : `${x(p) + 12}px`;
        tip.style.right = over ? `${W - x(p) + 12}px` : '';
      });
      s.addEventListener('pointerleave', () => {
        tip.hidden = true;
        cross.setAttribute('visibility', 'hidden');
      });
      loop.replaceChildren(s, tip);
    });
  }

  // ---- A volume, by the two searches of thermo/volume.v: the liquid's in V from just
  // above the packing limit, the vapour's in density from the ideal gas.
  const volume = document.getElementById('volume-figure');
  if (volume) {
    const [Tc, Pc, omega] = ['tc', 'pc', 'omega'].map((k) => Number(volume.dataset[k]));
    const R = 8.31446261815324;
    const P = 10e5;
    const slider = document.getElementById('volume-t');
    const said = volume.querySelector('.status');
    const b = (0.0777960739 * R * Tc) / Pc;
    const m = 0.37464 + 1.54226 * omega - 0.26992 * omega ** 2;

    const fluid = (T) => {
      // What the temperature decides, worked out once.
      const a = ((0.4572355289 * (R * Tc) ** 2) / Pc) * (1 + m * (1 - Math.sqrt(T / Tc))) ** 2;
      const q = (V) => V * V + 2 * b * V - b * b;
      return {
        p: (V) => (R * T) / (V - b) - a / q(V),
        slope: (V) => (-R * T) / (V - b) ** 2 + (2 * a * (V + b)) / q(V) ** 2,
      };
    };
    function liquid(T) {
      const f = fluid(T);
      let V = 1.05 * b;
      while (f.p(V) <= P) V = b + 0.5 * (V - b);
      const tried = [V];
      for (let i = 0; i < 50; i++) {
        if (f.slope(V) >= 0) return { tried, V: null };
        const d = Math.max(-0.5 * (V - b), Math.min(0.5 * (V - b), -(f.p(V) - P) / f.slope(V)));
        V += d;
        tried.push(V);
        if (Math.abs(d) <= 1e-12 * V) return { tried, V };
      }
      return { tried, V: null };
    }
    function vapour(T) {
      const f = fluid(T);
      const packed = 1 / b;
      let rho = Math.min(P / (R * T), 0.5 * packed);
      const tried = [1 / rho];
      for (let i = 0; i < 50; i++) {
        const V = 1 / rho;
        const slope = -f.slope(V) * V * V;
        if (slope <= 0) return { tried, V: null };
        const d = Math.max(-0.5 * rho, Math.min(0.5 * rho, 0.5 * (packed - rho), -(f.p(V) - P) / slope));
        rho += d;
        tried.push(1 / rho);
        if (Math.abs(d) <= 1e-12 * rho) return { tried, V: packed - rho <= 1e-9 * packed ? null : 1 / rho };
      }
      return { tried, V: null };
    }
    /** ln φ at a volume, which says which of two is the stable one. */
    function lnPhi(T, V) {
      const a = ((0.4572355289 * (R * Tc) ** 2) / Pc) * (1 + m * (1 - Math.sqrt(T / Tc))) ** 2;
      const [A, B, Z] = [(a * P) / (R * T) ** 2, (b * P) / (R * T), (P * V) / (R * T)];
      return (
        Z -
        1 -
        Math.log(Z - B) -
        (A / (2 * Math.SQRT2 * B)) * Math.log((Z + (1 + Math.SQRT2) * B) / (Z + (1 - Math.SQRT2) * B))
      );
    }

    const place = volume.querySelector('.plot');
    const draw = (W) => {
      const T = Number(slider.value);
      const narrow = W < 560;
      const H = narrow ? 300 : 340;
      const g = { l: 44, r: 14, t: 30, b: 44 };
      const [v0, v1] = [Math.log10(5.6e-5), Math.log10(6e-3)];
      const [low, high] = [-20, 60];
      const x = (V) => g.l + ((Math.log10(V) - v0) / (v1 - v0)) * (W - 24 - g.l - g.r);
      const y = (bar) => g.t + ((high - bar) / (high - low)) * (H - g.t - g.b);
      const s = svg('svg', {
        viewBox: `0 0 ${W - 24} ${H}`,
        role: 'img',
        'aria-label':
          'Pressure against molar volume for propane at the temperature chosen, with the volumes each search tried',
      });
      const clip = svg('clipPath', { id: 'inside' });
      clip.append(svg('rect', { x: g.l, y: g.t, width: W - 24 - g.l - g.r, height: H - g.t - g.b }));
      s.append(clip);
      for (const bar of [0, 20, 40, 60]) {
        s.append(svg('line', { x1: g.l, x2: W - 24 - g.r, y1: y(bar), y2: y(bar), class: 'rule' }));
        s.append(svg('text', { x: g.l - 8, y: y(bar) + 4, 'text-anchor': 'end' }, bar));
      }
      s.append(svg('text', { x: 0, y: 12 }, 'pressure, bar'));
      for (const V of [1e-4, 3e-4, 1e-3, 3e-3])
        s.append(svg('text', { x: x(V), y: H - g.b + 18, 'text-anchor': 'middle' }, `${V * 1000}`));
      s.append(svg('text', { x: (g.l + W - 24) / 2, y: H - 6, 'text-anchor': 'middle' }, 'volume, litres per mole'));
      s.append(svg('line', { x1: g.l, x2: W - 24 - g.r, y1: y(10), y2: y(10), class: 'goal' }));
      if (!narrow)
        s.append(svg('text', { x: W - 24 - g.r, y: y(10) - 7, 'text-anchor': 'end' }, 'the pressure asked for'));

      const f = fluid(T);
      const curve = [];
      for (let i = 0; i <= 400; i++) {
        const V = 10 ** (v0 + ((v1 - v0) * i) / 400);
        if (V > 1.01 * b) curve.push([x(V), y(Math.max(-60, Math.min(200, f.p(V) / 1e5)))]);
      }
      const inside = svg('g', { 'clip-path': 'url(#inside)' });
      inside.append(svg('path', { d: line(curve), class: 'isotherm' }));
      const l = liquid(T);
      const v = vapour(T);
      for (const [search, key] of [
        [l, 'liquid'],
        [v, 'vapour'],
      ]) {
        // A stem for each volume tried, from the pressure asked for to the one it gives.
        for (const V of search.tried) {
          inside.append(
            svg('line', {
              x1: x(V),
              x2: x(V),
              y1: y(10),
              y2: y(Math.max(-60, Math.min(200, f.p(V) / 1e5))),
              class: `${key} search`,
            }),
          );
          inside.append(svg('circle', { cx: x(V), cy: y(10), r: 3.5, class: key }));
        }
      }
      s.append(inside);
      for (const [search, key] of [
        [l, 'liquid'],
        [v, 'vapour'],
      ])
        if (search.V) {
          s.append(svg('circle', { cx: x(search.V), cy: y(10), r: 6, class: key }));
          s.append(
            svg(
              'text',
              {
                x: x(search.V) + (key === 'vapour' ? 0 : narrow ? 12 : -10),
                y: y(10) + 24,
                'text-anchor': key === 'vapour' ? 'middle' : narrow ? 'start' : 'end',
                class: 'name',
              },
              key,
            ),
          );
        }
      place.replaceChildren(s);
      volume.querySelector('output').textContent = `${T} K`;
      const litres = (V) => `${(V * 1000).toPrecision(3)} L/mol`;
      const steps = (r) => `in ${r.tried.length - 1} steps`;
      if (l.V && v.V && Math.abs(l.V / v.V - 1) > 1e-6) {
        const stable = lnPhi(T, l.V) < lnPhi(T, v.V) ? 'liquid' : 'vapour';
        said.textContent = `Liquid at ${litres(l.V)} ${steps(l)}, vapour at ${litres(v.V)} ${steps(v)}. The ${stable} has the lower Gibbs energy, so that’s what propane is.`;
      } else if (l.V || v.V) {
        const r = v.V ? v : l;
        said.textContent = `Only one volume gives 10 bar: ${litres(r.V)}, found ${steps(r)}. The other search runs out of curve and says so.`;
      }
    };
    keep(place, draw);
    slider.addEventListener('input', () => draw(place.clientWidth));
  }

  // ---- A column's matrix: for four compounds, nine unknowns a stage.
  const matrix = document.getElementById('matrix-figure');
  if (matrix) {
    const canvas = matrix.querySelector('canvas');
    const slider = document.getElementById('matrix-n');
    const said = matrix.querySelector('.status');
    const m = 9;
    const spaced = (n) =>
      Math.round(n)
        .toString()
        .replace(/\B(?=(\d{3})+$)/g, '\u2009');
    const draw = () => {
      const n = Number(slider.value);
      const css = getComputedStyle(document.documentElement);
      const side = canvas.clientWidth;
      if (!side) return;
      const dpr = Math.min(devicePixelRatio || 1, 2.5);
      canvas.width = canvas.height = Math.round(side * dpr);
      const g = canvas.getContext('2d');
      g.scale(dpr, dpr);
      g.fillStyle = css.getPropertyValue('--grid-minor');
      g.fillRect(0, 0, side, side);
      const c = side / n;
      const gap = c > 6 ? 1 : 0;
      for (let i = 0; i < n; i++)
        for (const [j, key] of [
          [i - 1, '--vapour'],
          [i, '--text-2'],
          [i + 1, '--liquid'],
        ])
          if (j >= 0 && j < n) {
            // A stage's own block, the stage above's in liquid and the one below's in vapour.
            g.fillStyle = css.getPropertyValue(key === '--vapour' ? '--liquid' : key === '--liquid' ? '--vapour' : key);
            g.fillRect(j * c, i * c, c - gap, c - gap);
          }
      g.strokeStyle = css.getPropertyValue('--rule-strong');
      g.strokeRect(0.5, 0.5, side - 1, side - 1);
      const N = n * m;
      const full = (2 / 3) * N ** 3;
      const banded = (14 / 3) * n * m ** 3;
      const share = ((3 * n - 2) / (n * n)) * 100;
      matrix.querySelector('output').textContent = n;
      said.textContent = `${N} equations. ${share.toFixed(share < 10 ? 1 : 0)}% of the matrix can be other than zero, and solving only that takes ${spaced(full / banded)} times fewer operations than solving all of it.`;
    };
    keep(matrix, draw);
    slider.addEventListener('input', draw);
  }

  // ---- Ten thousand flashes, a dot each.
  const dots = document.getElementById('dots');
  if (dots) {
    const counts = dots.dataset.counts.split(' ').map(Number);
    const keys = ['--quiet-3', '--liquid', '--accent', '--vapour', '--text'];
    keep(dots.parentElement, (W) => {
      const css = getComputedStyle(document.documentElement);
      const rows = W < 620 ? 100 : 50;
      const total = counts.reduce((a, b) => a + b, 0);
      const c = W / Math.ceil(total / rows);
      const dpr = Math.min(devicePixelRatio || 1, 2.5);
      dots.width = Math.round(W * dpr);
      dots.height = Math.round(rows * c * dpr);
      const g = dots.getContext('2d');
      g.scale(dpr, dpr);
      let i = 0;
      counts.forEach((n, k) => {
        g.fillStyle = css.getPropertyValue(keys[k]);
        for (let j = 0; j < n; j++, i++) {
          g.beginPath();
          g.arc((Math.floor(i / rows) + 0.5) * c, ((i % rows) + 0.5) * c, c * (k === 4 ? 0.5 : 0.36), 0, 7);
          g.fill();
        }
      });
    });
  }
})();
