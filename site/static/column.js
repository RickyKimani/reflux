// The home page's column. It draws reflux's logo as a working column: vapour
// leaves the top, a condenser turns it to liquid, a drum collects it, and the
// liquid goes back in above the first tray.
//
// Nothing here is simulated in the browser. column-data.js, written as the site is
// built (pages/home.mjs), holds reflux's solution at each of the slider's settings, and
// the drawing shows it:
//   - each molecule on a tray is one of the four compounds, in the
//     proportions of that stage's liquid (or vapour);
//   - how many there are, and how thick each pipe is, follows the flows;
//   - the bars are how much of each compound is in each product.
'use strict';
(() => {
  const data = window.COLUMN;
  const cases = data.cases;
  const names = data.compounds;
  const stages = cases[0].T.length;
  const trays = stages - 2; // the first stage is the condenser, the last the reboiler
  const feedStage = 10;
  const top = 40; // mol/s, the top product: 100 of feed less the file's 60 of bottoms
  const $ = (id) => document.getElementById(id);
  const canvas = $('column');
  const g = canvas.getContext('2d');
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const dark = matchMedia('(prefers-color-scheme: dark)');

  // ---- What's shown: the case the slider is on, and the drawing easing to it.
  const indexOf = (r) => Math.round((r - cases[0].R) * 10);
  let shown = cases[indexOf(2.5)];
  const copy = (c) => ({ L: [...c.L], V: [...c.V], x: c.x.map((r) => [...r]), y: c.y.map((r) => [...r]) });
  let now = copy(shown);

  function ease(k) {
    for (let j = 0; j < stages; j++) {
      now.L[j] += (shown.L[j] - now.L[j]) * k;
      now.V[j] += (shown.V[j] - now.V[j]) * k;
      for (let i = 0; i < names.length; i++) {
        now.x[j][i] += (shown.x[j][i] - now.x[j][i]) * k;
        now.y[j][i] += (shown.y[j][i] - now.y[j][i]) * k;
      }
    }
  }

  const fixed = (v, d) => v.toFixed(d);
  const spaced = (v) =>
    Math.round(v)
      .toString()
      .replace(/\B(?=(\d{3})+$)/g, '\u2009');

  function show(r) {
    shown = cases[indexOf(r)];
    $('ratio-value').textContent = fixed(shown.R, 1);
    $('r-butane').textContent = fixed(shown.top[2] * 100, 2);
    $('r-recovery').textContent = fixed(((shown.top[1] * top) / 30) * 100, 1);
    $('r-reboiler').textContent = spaced(shown.reboiler);
    $('r-condenser').textContent = spaced(shown.condenser);
    $('r-top').textContent = fixed(shown.T[0], 1);
    $('r-bottom').textContent = fixed(shown.T[stages - 1], 1);
    const m = $('toml').querySelector('mark');
    if (m) m.textContent = String(shown.R);
    status();
    if (!running) {
      now = copy(shown);
      draw();
    }
  }

  // ---- Molecules. A compound is its carbon skeleton, as chemists draw it.
  // Each molecule keeps two numbers between 0 and 1: `kind` picks its
  // compound from a stage's composition, `rank` whether the flow there is
  // large enough to show it. Spread evenly, they give each stage its own mix.
  const R1 = 0.7548776662466927; // the R2 sequence: evenly spread pairs
  const R2 = 0.5698402909980532;
  const part = (v) => v - Math.floor(v);
  const most = { liquid: 330, vapour: 270 }; // mol/s that shows every molecule
  function molecules(count) {
    return Array.from({ length: count }, (_, i) => ({
      at: ((i + 0.5) / count) * trays,
      kind: part(0.5 + i * R1),
      rank: part(0.5 + i * R2),
      side: part(i * 0.6180339887),
      alpha: 1,
    }));
  }
  let liquid = [];
  let vapour = [];

  function pick(mix, u) {
    let sum = 0;
    for (let i = 0; i < mix.length; i++) {
      sum += mix[i];
      if (u < sum) return i;
    }
    return mix.length - 1;
  }

  const step = { x: 4.7, y: 3.6 };
  function skeleton(c, carbons, x, y, scale = 1) {
    const w = (carbons - 1) * step.x * scale;
    c.beginPath();
    for (let k = 0; k < carbons; k++) {
      const px = x - w / 2 + k * step.x * scale;
      const py = y + (k % 2 ? -0.5 : 0.5) * step.y * scale;
      if (k) c.lineTo(px, py);
      else c.moveTo(px, py);
    }
    c.stroke();
  }

  // Each skeleton is drawn once, then stamped.
  let stamps = {};
  function makeStamps() {
    stamps = {};
    for (const phase of ['liquid', 'vapour']) {
      stamps[phase] = names.map((_, i) => {
        const s = document.createElement('canvas');
        s.width = Math.ceil(28 * dpr);
        s.height = Math.ceil(10 * dpr);
        const c = s.getContext('2d');
        c.scale(dpr, dpr);
        c.lineWidth = 1.6;
        c.lineCap = c.lineJoin = 'round';
        c.strokeStyle = colour[phase];
        skeleton(c, i + 2, 14, 5);
        return s;
      });
    }
  }
  const stamp = (phase, i, x, y) => g.drawImage(stamps[phase][i], x - 14, y - 5, 28, 10);

  // ---- The place of everything, from the canvas's size.
  let dpr = 1;
  let W = 0;
  let H = 0;
  let at = {};
  let colour = {};

  function layout() {
    const box = canvas.getBoundingClientRect();
    if (!box.width) return false;
    dpr = Math.min(window.devicePixelRatio || 1, 2.5);
    W = box.width;
    H = box.height;
    canvas.width = Math.round(W * dpr);
    canvas.height = Math.round(H * dpr);
    const css = getComputedStyle(document.documentElement);
    for (const k of ['bg', 'text', 'text-2', 'vapour', 'liquid', 'grid-minor', 'grid-major', 'rule-strong']) {
      colour[k] = css.getPropertyValue('--' + k).trim();
    }
    const narrow = W < 560;
    const left = narrow ? 34 : Math.max(76, W * 0.12);
    const width = narrow ? Math.min(130, W * 0.36) : Math.min(230, W * 0.3);
    const head = 88;
    const first = head + 26;
    const foot = H - 56;
    const gap = (foot - 18 - first) / trays;
    const right = left + width;
    const pipe = 30;
    const drumW = narrow ? 74 : 112;
    const drumX = narrow ? W - drumW - 14 : Math.max(right + 130, W * 0.62);
    at = {
      narrow,
      left,
      right,
      width,
      head,
      first,
      foot,
      gap,
      pipe,
      drumW,
      drumX,
      mid: left + width / 2,
      drumY: 66,
      drumH: narrow ? 34 : 42,
      row: 22,
      cond: { x: (left + width / 2 + drumX + drumW * 0.72) / 2 + (narrow ? 6 : 20), y: pipe, r: narrow ? 14 : 18 },
      reb: { x: right + (narrow ? 34 : 74), y: H - 26, r: narrow ? 13 : 16 },
    };
    at.down = drumX + drumW * 0.72; // the pipe into the drum, and out of it
    at.back = at.drumY + at.drumH + 22; // the reflux line
    const per = width / 19;
    liquid = molecules(Math.round(trays * per));
    vapour = molecules(Math.round(trays * per * 0.85));
    makeStamps();
    return true;
  }

  const trayY = (t) => at.first + (t + 1) * at.gap;

  // ---- Drawing.
  const thick = (flow) => 2 + flow * 0.034;

  function pipe(points, width, color, arrow) {
    g.strokeStyle = color;
    g.fillStyle = color;
    g.lineWidth = width;
    g.lineJoin = 'miter';
    g.lineCap = 'butt';
    const p = points.map((q) => [...q]);
    const n = p.length;
    if (arrow) {
      const [x, y] = p[n - 1];
      const [px, py] = p[n - 2];
      const d = Math.hypot(x - px, y - py) || 1;
      const ux = (x - px) / d;
      const uy = (y - py) / d;
      const half = width / 2 + 4;
      const long = half * 1.7;
      g.beginPath();
      g.moveTo(x, y);
      g.lineTo(x - ux * long - uy * half, y - uy * long + ux * half);
      g.lineTo(x - ux * long + uy * half, y - uy * long - ux * half);
      g.fill();
      p[n - 1] = [x - ux * (long - 0.5), y - uy * (long - 0.5)];
    }
    g.beginPath();
    p.forEach(([x, y], i) => (i ? g.lineTo(x, y) : g.moveTo(x, y)));
    g.stroke();
  }

  /** Marks moving along a pipe, so its flow has a direction. */
  function flow(points, width, clock) {
    if (width < 2.5) return;
    g.strokeStyle = colour.bg;
    g.globalAlpha = 0.45;
    g.lineWidth = Math.max(1, width * 0.3);
    g.setLineDash([5, 17]);
    g.lineDashOffset = -clock * 26;
    g.beginPath();
    points.forEach(([x, y], i) => (i ? g.lineTo(x, y) : g.moveTo(x, y)));
    g.stroke();
    g.setLineDash([]);
    g.globalAlpha = 1;
  }

  function exchanger({ x, y, r }) {
    g.fillStyle = colour.bg;
    g.strokeStyle = colour.text;
    g.lineWidth = 1.75;
    g.beginPath();
    g.arc(x, y, r, 0, 2 * Math.PI);
    g.fill();
    g.stroke();
    g.beginPath();
    g.moveTo(x - r, y);
    g.lineTo(x - r * 0.38, y);
    g.lineTo(x - r * 0.18, y - r * 0.5);
    g.lineTo(x + r * 0.18, y + r * 0.5);
    g.lineTo(x + r * 0.38, y);
    g.lineTo(x + r, y);
    g.stroke();
  }

  function label(text, x, y, align = 'left', color = colour['text-2'], weight = 400) {
    g.font = `${weight} 13px "IBM Plex Sans", "Segoe UI", sans-serif`;
    g.textAlign = align;
    g.textBaseline = 'alphabetic';
    g.fillStyle = color;
    g.fillText(text, x, y);
  }

  const percent = (v) => (v < 0.00005 ? '0%' : v < 0.01 ? `${fixed(v * 100, 2)}%` : `${fixed(v * 100, 1)}%`);

  /** A product's composition: a row for each compound, its skeleton, name, bar and share. */
  function composition(title, eased, exact, x, y, w) {
    label(title, x, y, 'left', colour.text, 600);
    const from = x + 88;
    const long = w - 88 - 48;
    names.forEach((name, i) => {
      const middle = y + 20 + i * at.row;
      g.strokeStyle = colour['text-2'];
      g.lineWidth = 1.6;
      g.lineCap = g.lineJoin = 'round';
      skeleton(g, i + 2, x + 11, middle);
      label(name, x + 30, middle + 4);
      g.fillStyle = colour['grid-major'];
      g.fillRect(from, middle - 4, long, 8);
      g.fillStyle = colour.liquid;
      g.fillRect(from, middle - 4, long * eased[i], 8);
      label(percent(exact[i]), x + w, middle + 4, 'right', colour.text);
    });
  }

  function grid() {
    g.fillStyle = colour.bg;
    g.fillRect(0, 0, W, H);
    for (const [size, key] of [
      [16, 'grid-minor'],
      [80, 'grid-major'],
    ]) {
      g.strokeStyle = colour[key];
      g.lineWidth = 1;
      g.beginPath();
      for (let x = size; x < W; x += size) {
        g.moveTo(x + 0.5, 0);
        g.lineTo(x + 0.5, H);
      }
      for (let y = size; y < H; y += size) {
        g.moveTo(0, y + 0.5);
        g.lineTo(W, y + 0.5);
      }
      g.stroke();
    }
  }

  function shell() {
    const { left, right, head, foot, width } = at;
    const r = 20;
    g.beginPath();
    g.moveTo(left, foot - r);
    g.lineTo(left, head + r);
    g.quadraticCurveTo(left, head + 4, left + r, head);
    g.quadraticCurveTo(left + width / 2, head - 14, right - r, head);
    g.quadraticCurveTo(right, head + 4, right, head + r);
    g.lineTo(right, foot - r);
    g.quadraticCurveTo(right, foot - 4, right - r, foot);
    g.quadraticCurveTo(left + width / 2, foot + 14, left + r, foot);
    g.quadraticCurveTo(left, foot - 4, left, foot - r);
    g.closePath();
  }

  let clock = 0;
  let hovered = -1; // the tray under the pointer

  function draw() {
    const a = at;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    grid();

    const boil = now.V[stages - 1];
    const over = now.V[1];
    const back = now.L[1] > 0 ? over - top : 0;

    // Pipes, behind the equipment they join.
    const overhead = [
      [a.mid, a.head],
      [a.mid, a.pipe],
      [a.cond.x, a.pipe],
    ];
    const condensed = [
      [a.cond.x, a.pipe],
      [a.down, a.pipe],
      [a.down, a.drumY],
    ];
    pipe(overhead, thick(over), colour.vapour);
    flow(overhead, thick(over), clock);
    pipe(condensed, thick(over), colour.liquid);
    flow(condensed, thick(over), clock);
    const drain = [
      [a.down, a.drumY + a.drumH],
      [a.down, a.back],
    ];
    pipe(drain, thick(over), colour.liquid);
    const productY = a.back;
    pipe(
      [
        [a.down, productY],
        [W - (a.narrow ? 6 : 18), productY],
      ],
      thick(top),
      colour.liquid,
      true,
    );
    const reflux = [
      [a.down + thick(over) / 2, a.back],
      [a.right - 2, a.back],
    ];
    pipe(reflux, thick(back), colour.liquid, true);
    flow(reflux, thick(back), clock);

    const feedY = trayY(feedStage - 2) - a.gap / 2;
    pipe(
      [
        [a.narrow ? 4 : 18, feedY],
        [a.left - 1, feedY],
      ],
      thick(100),
      colour.liquid,
      true,
    );

    const sump = [
      [a.mid, a.foot],
      [a.mid, a.reb.y],
      [a.reb.x, a.reb.y],
    ];
    pipe(sump, thick(boil + 60), colour.liquid);
    flow(sump, thick(boil + 60), clock);
    pipe(
      [
        [a.reb.x, a.reb.y],
        [W - (a.narrow ? 6 : 18), a.reb.y],
      ],
      thick(60),
      colour.liquid,
      true,
    );
    const vapourY = trayY(trays - 1) + 8;
    const rising = [
      [a.reb.x, a.reb.y],
      [a.reb.x, vapourY],
      [a.right + 1, vapourY],
    ];
    pipe(rising, thick(boil), colour.vapour, true);
    flow(rising.slice(0, 2), thick(boil), clock);

    // The column.
    shell();
    g.fillStyle = colour.bg;
    g.fill();
    g.save();
    shell();
    g.clip();
    g.fillStyle = colour.liquid;
    g.globalAlpha = 0.28;
    g.fillRect(a.left, a.foot - 7, a.width, 30);
    g.globalAlpha = 1;
    if (hovered >= 0) {
      g.fillStyle = colour['rule-strong'];
      g.globalAlpha = 0.3;
      g.fillRect(a.left, trayY(hovered) - a.gap, a.width, a.gap);
      g.globalAlpha = 1;
    }
    const lip = a.width * 0.16;
    g.strokeStyle = colour.text;
    g.globalAlpha = 0.55;
    g.lineWidth = 1.25;
    g.beginPath();
    for (let t = 0; t < trays; t++) {
      const y = trayY(t);
      g.moveTo(t % 2 ? a.left : a.left + lip, y);
      g.lineTo(t % 2 ? a.right - lip : a.right, y);
    }
    g.stroke();
    g.globalAlpha = 1;

    // Vapour rises through the trays.
    for (const m of vapour) {
      const t = Math.min(trays - 1, Math.floor(m.at));
      if (m.alpha < 0.02) continue;
      const x = a.left + 14 + m.side * (a.width - 28) + Math.sin(clock * 0.9 + m.kind * 40) * 4;
      g.globalAlpha = m.alpha * 0.9;
      stamp('vapour', pick(now.y[t + 1], m.kind), x, trayY(trays - 1) - (trays - 1 - m.at) * a.gap - 4);
    }
    // Liquid crosses a tray, then falls to the next, which runs the other way.
    for (const m of liquid) {
      const t = Math.min(trays - 1, Math.floor(m.at));
      if (m.alpha < 0.02) continue;
      const f = m.at - t;
      const across = Math.min(1, f / 0.9);
      const fall = Math.max(0, (f - 0.9) / 0.1);
      const from = t % 2 ? a.left + 13 : a.right - 13;
      const to = t % 2 ? a.right - 13 : a.left + 13;
      g.globalAlpha = m.alpha;
      stamp('liquid', pick(now.x[t + 1], m.kind), from + (to - from) * across, trayY(t) - 5 + fall * a.gap);
    }
    g.globalAlpha = 1;
    g.restore();
    shell();
    g.strokeStyle = colour.text;
    g.lineWidth = 2;
    g.stroke();

    // The drum and its liquid, the condenser and the reboiler.
    const r = a.drumH / 2;
    g.beginPath();
    g.roundRect(a.drumX, a.drumY, a.drumW, a.drumH, r);
    g.fillStyle = colour.bg;
    g.fill();
    g.save();
    g.clip();
    g.fillStyle = colour.liquid;
    g.fillRect(a.drumX, a.drumY + a.drumH * 0.5, a.drumW, a.drumH);
    g.restore();
    g.strokeStyle = colour.text;
    g.lineWidth = 1.75;
    g.stroke();
    exchanger(a.cond);
    exchanger(a.reb);

    // Words, and what's in each product.
    const sx = a.narrow ? a.right + 22 : Math.max(a.right + 110, W - 264);
    const sw = W - sx - (a.narrow ? 10 : 22);
    if (!a.narrow) {
      label('feed', 18, feedY - 10);
      label('condenser', a.cond.x, a.cond.y + a.cond.r + 17, 'center');
      label('drum', a.drumX + a.drumW + 10, a.drumY + a.drumH / 2 + 4);
      label('reboiler', a.reb.x + a.reb.r + 9, a.reb.y - 13);
      label('reflux', a.right + 16, a.back - thick(back) / 2 - 8, 'left', colour.liquid, 600);
    }
    composition('Top product', now.x[0], shown.top, sx, a.back + 32, sw);
    // Its last row sits above the bottom line, or on a phone above the reboiler's vapour.
    const last = a.narrow ? vapourY - 20 : a.reb.y - 36;
    composition('Bottom product', now.x[stages - 1], shown.bottom, sx, last - 20 - (names.length - 1) * a.row, sw);
  }

  // ---- Time.
  let running = false;
  let visible = true;
  let last = 0;

  function advance(dt) {
    clock += dt;
    ease(1 - Math.exp(-dt * 4));
    for (const m of liquid) m.at = (m.at + dt * 0.16) % trays;
    for (const m of vapour) m.at = (m.at - dt * 0.42 + trays) % trays;
    settle(1 - Math.exp(-dt * 5));
  }
  function settle(k) {
    for (const [set, flows, full] of [
      [liquid, now.L, most.liquid],
      [vapour, now.V, most.vapour],
    ]) {
      for (const m of set) {
        const t = Math.min(trays - 1, Math.floor(m.at));
        const want = m.rank < flows[t + 1] / full ? 1 : 0;
        m.alpha += (want - m.alpha) * k;
      }
    }
  }
  function frame(t) {
    if (!running) return;
    const dt = Math.min(0.05, (t - last) / 1000);
    last = t;
    if (visible) {
      if (glide) glide(dt);
      advance(dt);
      draw();
    }
    requestAnimationFrame(frame);
  }
  function run(on) {
    if (on === running) return;
    running = on;
    $('pause').textContent = on ? 'Pause' : 'Play';
    $('pause').setAttribute('aria-pressed', String(!on));
    if (on) {
      last = performance.now();
      requestAnimationFrame(frame);
    } else {
      glide = null;
    }
  }

  // It opens at a low reflux and turns itself up, once, to show what it does.
  let glide = null;
  function opening() {
    let r = 0.5;
    let wait = 1.2;
    const slider = $('ratio');
    slider.value = r;
    show(r);
    now = copy(shown);
    glide = (dt) => {
      if ((wait -= dt) > 0) return;
      r = Math.min(2.5, r + dt * 0.55);
      const value = Math.round(r * 10) / 10;
      if (value !== shown.R) {
        slider.value = value;
        show(value);
      }
      if (r >= 2.5) glide = null;
    };
  }

  // ---- The window's controls.
  const tabs = [...document.querySelectorAll('[role=tab]')];
  function open(tab) {
    for (const t of tabs) {
      const on = t === tab;
      t.setAttribute('aria-selected', String(on));
      t.tabIndex = on ? 0 : -1;
      $(t.getAttribute('aria-controls')).hidden = !on;
    }
    $('pause').hidden = tab !== tabs[0];
    // The line the slider changes is the text's last: open with it in view.
    if (tab === tabs[1]) $('view-text').scrollTop = $('view-text').scrollHeight;
    if (tab === tabs[0] && layout()) {
      settle(1);
      draw();
    }
  }
  tabs.forEach((t, i) => {
    t.addEventListener('click', () => open(t));
    t.addEventListener('keydown', (e) => {
      const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
      if (!d) return;
      const next = tabs[(i + d + tabs.length) % tabs.length];
      open(next);
      next.focus();
    });
  });
  $('ratio').addEventListener('input', (e) => {
    glide = null;
    show(Number(e.target.value));
  });
  $('pause').addEventListener('click', () => run(!running));

  // A stage under the pointer says what's on it, in the status bar.
  function status() {
    if (hovered < 0) {
      $('hover').textContent = `Peng–Robinson, ${names.length} components, ${stages} stages`;
      return;
    }
    const s = hovered + 1;
    const mix = shown.x[s].map((v, i) => [v, names[i]]).sort((p, q) => q[0] - p[0]);
    $('hover').textContent =
      `Stage ${s + 1}: ${fixed(shown.T[s], 1)} K, liquid ` +
      mix
        .slice(0, 2)
        .map(([v, n]) => `${fixed(v * 100, 0)}% ${n}`)
        .join(' and ');
  }
  function point(e) {
    const box = canvas.getBoundingClientRect();
    const x = e.clientX - box.left;
    const t = Math.floor((e.clientY - box.top - at.first) / at.gap);
    const over = x > at.left && x < at.right && t >= 0 && t < trays ? t : -1;
    if (over === hovered) return;
    hovered = over;
    status();
    if (!running) draw();
  }
  canvas.addEventListener('pointermove', point);
  canvas.addEventListener('pointerdown', point);
  canvas.addEventListener('pointerleave', () => {
    hovered = -1;
    status();
    if (!running) draw();
  });

  // ---- Start.
  const redraw = () => {
    if (!layout()) return;
    settle(1);
    draw();
  };
  new ResizeObserver(redraw).observe(canvas);
  dark.addEventListener('change', redraw);
  new IntersectionObserver(([e]) => (visible = e.isIntersecting)).observe(canvas);
  still.addEventListener('change', () => run(!still.matches));
  layout();
  show(2.5);
  now = copy(shown);
  settle(1);
  draw();
  document.fonts?.ready.then(redraw);
  if (!still.matches) {
    opening();
    run(true);
  } else {
    $('pause').textContent = 'Play';
    $('pause').setAttribute('aria-pressed', 'true');
  }
})();
