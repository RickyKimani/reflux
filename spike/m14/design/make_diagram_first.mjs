// M14 bundle E, after the owner's review of 2026-12-23: mockups of the diagram
// that never needs the text. Static, the application's own symbols and tokens,
// every number from the golden reports. Node 24 runs it, reading the .ts:
//
//   node make_diagram_first.mjs  ->  first_new_unit.html, first_solved.html,
//                                    first_details.html
import fs from 'node:fs';
import { cell, palette, shapeSvg, symbolOf, tagOf, typeNames, typicalPorts } from '../../../ui/src/lib/symbols.ts';

const read = (p) => fs.readFileSync(new URL(p, import.meta.url), 'utf8');
const ref = JSON.parse(read('../../../testdata/flowsheets/golden/reference.json'));
const S = Object.fromEntries(ref.streams.map((s) => [s.name, s]));
const tokens = read('../../../ui/src/tokens.css');

// ---------- small parts
const icon = (d) => `<svg class="i" viewBox="0 0 16 16" aria-hidden="true">${d}</svg>`;
const I = {
  open: icon('<path d="M1.5 4.5v8h11l2-6h-11l-2 6M1.5 4.5v-2h4l1 1.5h6v2.5"/>'),
  save: icon('<path d="M2.5 2.5h9l2 2v9h-11z M5 2.5v3.5h5v-3.5 M5 13.5v-4h6v4"/>'),
  undo: icon('<path d="M5.5 3.5l-3 3 3 3 M2.5 6.5h7a4 4 0 0 1 0 8h-3"/>'),
  redo: icon('<path d="M10.5 3.5l3 3-3 3 M13.5 6.5h-7a4 4 0 0 0 0 8h3"/>'),
  solve: icon('<path d="M4.5 2.5v11l9-5.5z" class="f"/>'),
  stop: icon('<path d="M3.5 3.5h9v9h-9z"/>'),
  auto: icon('<path d="M13 8a5 5 0 1 1-1.5-3.5 M13 2.5v3h-3"/>'),
  grid: icon('<path d="M1.5 5.5h13 M1.5 10.5h13 M5.5 1.5v13 M10.5 1.5v13 M1.5 1.5h13v13h-13z"/>'),
  layout: icon('<path d="M1.5 3.5h4v3h-4z M10.5 1.5h4v3h-4z M10.5 9.5h4v3h-4z M5.5 5h2.5v-2h2.5 M8 5v6h2.5"/>'),
  fit: icon('<path d="M1.5 5.5v-4h4 M10.5 1.5h4v4 M14.5 10.5v4h-4 M5.5 14.5h-4v-4"/>'),
  chevron: icon('<path d="M6 4l4 4-4 4"/>'),
  down: icon('<path d="M4 6l4 4 4-4"/>'),
  search: icon('<circle cx="7" cy="7" r="4.5"/><path d="M10.5 10.5l4 4"/>'),
  close: icon('<path d="M4 4l8 8 M12 4l-8 8"/>'),
  check: icon('<path d="M3 8.5l3 3 7-7"/>'),
  collapse: icon('<path d="M8 4l-4 4 4 4 M13 4l-4 4 4 4"/>'),
};
const ring = '<svg class="mk" viewBox="0 0 8 8"><circle cx="4" cy="4" r="3" fill="var(--bg)" stroke="var(--unsolved)" stroke-width="1.25"/></svg>';
const dot = '<svg class="mk" viewBox="0 0 8 8"><circle cx="4" cy="4" r="3.5" fill="var(--ok)"/></svg>';
const kbd = (k) => (k ? `<kbd>${k}</kbd>` : '');
const num = (x, sig = 5) => {
  const a = Math.abs(x);
  if (x === 0) return '0';
  if (a >= 1e-3 && a < 1e6) return x.toFixed(Math.max(0, sig - 1 - Math.floor(Math.log10(a)))).replace('-', '−');
  const e = Math.floor(Math.log10(a));
  return `${(x / 10 ** e).toFixed(sig - 1).replace('-', '−')}×10<sup>${String(e).replace('-', '−')}</sup>`;
};

// ---------- symbols, as Symbol.svelte draws them
const unit = (type, ins, outs) => symbolOf(type, ins ?? typicalPorts[type]?.[0] ?? ['in'], outs ?? typicalPorts[type]?.[1] ?? ['out']);
const drawn = (d, x, y) => `<g transform="translate(${x},${y})">${d.shapes.map(shapeSvg).join('')}</g>`;
const small = (type) => {
  const d = type === 'feed' ? tagOf('', 'feed') : unit(type);
  return `<svg class="pfd sym" viewBox="-2 -2 ${d.w * cell + 4} ${d.h * cell + 4}">${drawn(d, 0, 0)}</svg>`;
};

// ---------- the palette, by name
// What a newcomer calls each: shown, and found by the search field too.
const said = { heater: 'Heater or cooler', expander: 'Expander, turbine', python: 'Python unit' };
const paletteList = (armed = '') => `
<div class="palette2">
  <div class="find">${I.search}<span>Find a unit</span><button title="Symbols only">${I.collapse}</button></div>
  <div class="plist">
    ${[{ group: 'Streams', types: ['feed'] }, ...palette]
      .map(
        (g) => `<div class="pgroup">${g.group}</div>${g.types
          .map((t) => `<div class="pitem${t === armed ? ' armed' : ''}">${small(t)}<span>${t === 'feed' ? 'Feed' : (said[t] ?? typeNames[t])}</span></div>`)
          .join('')}`,
      )
      .join('')}
  </div>
</div>`;

// ---------- forms
const field = (v, cls = '', ph = '') => `<span class="in ${cls}">${v || `<i>${ph}</i>`}</span>`;
const select = (v, cls = '') => `<span class="sel ${cls}">${v}${I.down}</span>`;
const row = (label, control, note = '', need = false) =>
  `<span class="lab">${label}</span><span class="ctl">${control}${need ? ring : ''}</span>${note ? `<span class="note">${note}</span>` : ''}`;
const choice = (name) => select(name, 'choice');
const part = (t) => `<div class="part">${t}</div>`;
const form = (name, type, body, foot = '', style = '') => `
<div class="form" style="${style}">
  <div class="fhead"><span class="fname">${name}</span><span class="ftype">${type}</span><button title="Close (Esc)">${I.close}</button></div>
  <div class="fbody">${body}</div>
  ${foot ? `<div class="ffoot">${foot}</div>` : ''}
</div>`;

// ---------- the window
const top = (file, basis, solveOff = false) => `
  <nav class="menu"><span>File</span><span>Edit</span><span>View</span><span>Flowsheet</span><span>Basis</span><span>Run</span><span>Tools</span><span>Help</span>
    <span class="grow"></span><span class="goto">${I.search}<span>Go to anything</span><kbd>Ctrl+P</kbd></span><span class="grow"></span><span class="t">${file}</span></nav>
  <div class="toolbar"><button>${I.open}</button><button>${I.save}</button><span class="sep"></span><button>${I.undo}</button><button>${I.redo}</button><span class="sep"></span>
    <button class="text primary"${solveOff ? '' : ''}>${I.solve}Solve</button><button disabled>${I.stop}</button><button class="text on">${I.auto}Auto-solve</button><span class="sep"></span>
    <button class="text primary">${basis}${I.down}</button></div>`;
const treeRow = (o) =>
  `<div class="tr${o.sel ? ' chosen' : ''}" style="padding-left:${8 + 16 * o.at}px">${o.open === undefined ? '<span class="i"></span>' : `<span class="i${o.open ? ' turned' : ''}">${I.chevron}</span>`}${o.mark ?? ''}<span>${o.label}</span>${o.detail ? `<span class="t">${o.detail}</span>` : ''}${o.count === undefined ? '' : `<span class="n">${o.count}</span>`}</div>`;
const docBar = (zoom) => `<div class="docbar"><button class="on">${I.grid}</button><span class="sep"></span><button class="text">${I.layout}Lay out</button><span class="grow"></span><span class="t">${zoom}</span><button>${I.fit}</button></div>`;
const gridDefs = `<defs><pattern id="mi" width="8" height="8" patternUnits="userSpaceOnUse"><path d="M8 0H0V8" fill="none" stroke="var(--grid-minor)"/></pattern><pattern id="ma" width="40" height="40" patternUnits="userSpaceOnUse"><rect width="40" height="40" fill="url(#mi)"/><path d="M40 0H0V40" fill="none" stroke="var(--grid-major)"/></pattern><marker id="ar" viewBox="0 0 8 6" refX="8" refY="3" markerWidth="8" markerHeight="6" orient="auto"><path d="M0 0L8 3L0 6z" fill="var(--ink)"/></marker></defs><rect width="100%" height="100%" fill="url(#ma)"/>`;
const line = (d) => `<path d="${d}" class="stream" marker-end="url(#ar)"/>`;
const text = (x, y, t, c = 'sname', a = 'middle') => `<text x="${x}" y="${y}" class="${c}" text-anchor="${a}">${t}</text>`;
const port = (x, y) => `<circle cx="${x}" cy="${y}" r="3" class="oport"/>`;
const tag = (name, x, y, dir) => {
  const d = tagOf(name, dir);
  return drawn(d, x, y) + text(x + (d.w * cell - 6) / 2, y + (d.h * cell) / 2 + 4, name, 'tag');
};

const page = (title, body, extra = '') => `<!doctype html>
<html lang="en" data-theme="light"><meta charset="utf-8"><title>${title}</title>
${['ibm-plex-sans/400', 'ibm-plex-sans/500', 'ibm-plex-sans/600', 'ibm-plex-mono/400'].map((f) => `<link rel="stylesheet" href="node_modules/@fontsource/${f}.css">`).join('')}
<style>${tokens}</style><link rel="stylesheet" href="first.css">${extra}
<body>${body}</body></html>
`;

// ---------- 1. an expander just dropped on a new flowsheet
{
  const d = unit('expander');
  const x = 168;
  const y = 152;
  const w = d.w * cell;
  const h = d.h * cell;
  const drawing = `<svg class="pfd canvas">${gridDefs}
    ${drawn(d, x, y)}<rect x="${x - 6}" y="${y - 6}" width="${w + 12}" height="${h + 12}" class="selbox"/>
    ${d.ports.map((p) => port(x + p.x * cell, y + p.y * cell)).join('')}
    <g transform="translate(${x + w + 2},${y - 12})"><circle cx="4" cy="4" r="3" fill="var(--bg)" stroke="var(--unsolved)" stroke-width="1.25"/></g>
    ${text(x + w / 2, y + h + 16, 'expander1', 'uname')}</svg>`;
  const body = `${part('Connections')}<div class="g">
      ${row('Inlet', select('Not joined yet', 'dim'), '', true)}
      ${row('Outlet', field('', '', 'name its stream'), '', true)}</div>
    ${part('Settings')}<div class="g">
      ${row(choice('Outlet pressure'), field('', 'num') + select('bar', 'u'), '', true)}
      ${row('Efficiency', field('', 'num', '0 to 1') + '<span class="u"></span>', '', true)}</div>`;
  fs.writeFileSync(
    new URL('first_new_unit.html', import.meta.url),
    page(
      'A unit just dropped',
      `<div class="window">${top('flowsheet-1.toml', 'Peng–Robinson · 2 components')}
  <div class="main two">
    <aside class="tree"><div class="ptitle">flowsheet-1.toml</div><div class="shead">Flowsheet ${ring}</div>
      ${treeRow({ at: 1, label: 'Diagram' })}${treeRow({ at: 0, open: undefined, label: 'Feeds', count: 0 })}
      ${treeRow({ at: 0, open: true, mark: ring, label: 'Units', count: 1 })}${treeRow({ at: 2, mark: ring, label: 'expander1', detail: 'expander', sel: true })}
      ${treeRow({ at: 0, label: 'Streams', count: 0 })}${treeRow({ at: 0, label: 'Specifications', count: 0 })}
      <div class="shead">Analysis</div>${['Studies', 'Optimisations', 'Fits', 'Plots'].map((l) => treeRow({ at: 0, label: l, count: 0 })).join('')}</aside>
    <section class="centre"><div class="tabs"><span class="tab">Simulation</span><span class="tab active">flowsheet-1.toml •</span></div>${docBar('100%')}
      <div class="doc">${paletteList()}<div class="canvasbox">${drawing}${form('expander1', 'Expander', body, `<span class="say t">${ring}Needed before it solves</span>`, `left:${x + w + 24}px;top:${y - 30}px`)}</div></div></section>
  </div>
  <section class="bottom"><div class="tabs"><span class="tab">Streams</span><span class="tab active">Messages <b>4</b></span><span class="tab">Convergence</span><span class="tab">Plots</span></div>
    <table class="msgs"><tbody>
      ${[
        ['Join expander1’s inlet to a stream: drag from its left port.', 'expander1'],
        ['Name expander1’s outlet: drag from its right port, or type a name.', 'expander1'],
        ['Give expander1 an outlet pressure or a pressure drop.', 'expander1'],
        ['Give expander1 an efficiency, from 0 to 1.', 'expander1'],
      ]
        .map(([m, u]) => `<tr><td class="sev">${ring} To do</td><td>${m}</td><td class="t">${u}</td></tr>`)
        .join('')}</tbody></table></section>
  <footer class="status"><span class="st">${ring}4 things to do before it solves</span><span>Peng–Robinson · 2 components · 1 unit</span></footer></div>`,
    ),
  );
}

// ---------- 2. the reference flowsheet solved, its cooler clicked
{
  const k = 0.9;
  // The places are the application's own drawing's (ui/e2e/screens/diagram.png).
  const at = (type, x, y, ins, outs) => `<g transform="translate(${x},${y}) scale(${k})">${drawn(unit(type, ins, outs), 0, 0)}</g>`;
  const t = (name, x, y, dir) => `<g transform="translate(${x},${y}) scale(${k})">${tag(name, 0, 0, dir)}</g>`;
  const ok = (x, y) => `<circle cx="${x}" cy="${y}" r="3" fill="var(--ok)"/>`;
  const drawing = `<svg class="pfd canvas">${gridDefs}<g transform="translate(-236,-206) scale(0.86)">
    ${line('M363 315H435')}${line('M464 322H535')}${line('M565 322H636')}${line('M651 286V265H1039')}${line('M651 358V380H737')}
    ${line('M766 372H830V322H837')}${line('M866 322H874V279H428V329H435')}${line('M766 387H837')}${line('M867 387H938')}${line('M953 351V329H1039')}${line('M953 423V444H1039')}
    ${t('feed', 320, 308, 'feed')}${at('mixer', 435, 307, ['in1', 'in2'], ['out'])}${at('heater', 535.6, 307.6)}${at('flash_drum', 636.5, 286)}
    ${at('splitter', 737, 365, ['in'], ['out1', 'out2'])}${at('pump', 837.6, 307.6)}${at('valve', 837.6, 380)}${at('flash_drum', 938.6, 351)}
    ${t('gas', 1039, 257, 'product')}${t('flash gas', 1039, 322, 'product')}${t('product', 1039, 437, 'product')}
    ${[[468, 303], [569, 303], [669, 282], [770, 361], [871, 303], [871, 376], [972, 346]].map(([x, y]) => ok(x, y)).join('')}
    <rect x="530" y="302" width="40" height="40" class="selbox"/>
    ${text(562, 275, 'recycle')}${text(500, 319, 'mixed')}${text(600, 319, 'cold')}${text(694, 377, 'liquid')}${text(798, 369, 'back')}${text(802, 384, 'on')}${text(902, 384, 'let down')}
    ${text(450, 349, 'mixer', 'uname')}${text(550, 349, 'cooler', 'uname')}${text(671, 326, 'drum', 'uname', 'start')}${text(752, 408, 'split', 'uname')}${text(852, 349, 'pump', 'uname')}${text(852, 408, 'valve', 'uname')}${text(973, 390, 'second', 'uname', 'start')}
  </g></svg>`;
  const body = `${part('Connections')}<div class="g">
      ${row('Inlet', select('mixed') + '<span class="at end">from mixer</span>')}${row('Outlet', field('cold') + '<span class="at end">to drum</span>')}</div>
    ${part('Settings')}<div class="g">
      ${row(choice('Outlet temperature'), field('230', 'num') + select('K', 'u'))}
      ${row('Pressure drop', field('', 'num', 'none') + select('bar', 'u'))}</div>`;
  const pair = (label, u, f) => `<tr><td>${label}</td><td class="t">${u}</td><td>${f(S.mixed)}</td><td>${f(S.cold)}</td></tr>`;
  const energy = ref.units.flatMap((u) => u.energy.filter((e) => e.rate !== 0).map((e) => ({ u: u.name, what: e.name, kw: e.rate / 1000 })));
  const results = `<aside class="results-pane"><div class="ptitle">Results</div>
      <div class="rhead">${dot}<b>cooler</b><span class="t">Heater or cooler</span></div>
      <div class="big"><span>Heat removed</span><span class="v">${num(-energy.find((e) => e.u === 'cooler').kw)}</span><span class="t">kW</span></div>
      <table class="io"><thead><tr><th></th><th></th><th>mixed</th><th>cold</th></tr></thead><tbody>
      ${pair('Temperature', 'K', (s) => s.T.toFixed(2))}${pair('Pressure', 'bar', (s) => num(s.P / 1e5))}${pair('Vapour fraction', '', (s) => s.vapour_fraction.toFixed(4))}
      ${pair('Molar flow', 'mol/s', (s) => num(s.molar_flow))}${pair('Enthalpy', 'kJ/mol', (s) => num(s.H / 1000))}</tbody></table>
      <div class="shead">Energy of the flowsheet</div>
      <table class="io"><tbody>${energy.map((e) => `<tr${e.u === 'cooler' ? ' class="on"' : ''}><td>${e.u}</td><td class="t">${e.what === 'duty' ? 'heat' : 'work'}, kW</td><td>${num(e.kw)}</td></tr>`).join('')}
</tbody></table></aside>`;
  const cols = ['feed', 'mixed', 'cold', 'gas', 'liquid', 'back', 'on', 'recycle', 'let down', 'flash gas', 'product'];
  const tr = (l, u, f) => `<tr><td>${l}</td><td class="t">${u}</td>${cols.map((c) => `<td class="num">${f(S[c])}</td>`).join('')}</tr>`;
  fs.writeFileSync(
    new URL('first_solved.html', import.meta.url),
    page(
      'A unit clicked in a solved flowsheet',
      `<div class="window">${top('reference.toml', 'Peng–Robinson · 5 components')}
  <div class="main three">
    <aside class="tree"><div class="ptitle">reference.toml</div><div class="shead">Flowsheet ${dot}</div>
      ${treeRow({ at: 1, label: 'Diagram' })}${treeRow({ at: 0, open: false, mark: dot, label: 'Feeds', count: 1 })}${treeRow({ at: 0, open: true, mark: dot, label: 'Units', count: 7 })}
      ${ref.units.map((u) => treeRow({ at: 2, mark: dot, label: u.name, detail: u.type.replace('_', ' '), sel: u.name === 'cooler' })).join('')}
      ${treeRow({ at: 0, open: false, mark: dot, label: 'Streams', count: 11 })}${treeRow({ at: 0, label: 'Specifications', count: 0 })}
      <div class="shead">Analysis</div>${['Studies', 'Optimisations', 'Fits', 'Plots'].map((l) => treeRow({ at: 0, label: l, count: 0 })).join('')}</aside>
    <section class="centre"><div class="tabs"><span class="tab">Simulation</span><span class="tab active">reference.toml</span></div>${docBar('77%')}
      <div class="doc">${paletteList()}<div class="canvasbox">${drawing}${form('cooler', 'Heater or cooler', body, '', 'left:140px;top:154px')}</div></div></section>
    ${results}
  </div>
  <section class="bottom"><div class="tabs"><span class="tab active">Streams</span><span class="tab">Messages</span><span class="tab">Convergence</span><span class="tab">Plots</span></div>
    <table class="streams"><thead><tr><th>stream</th><th></th>${cols.map((c) => `<th class="num">${c}</th>`).join('')}</tr></thead><tbody>
    ${tr('T', 'K', (s) => s.T.toFixed(2))}${tr('P', 'bar', (s) => num(s.P / 1e5))}${tr('vapour fraction', '', (s) => (s.vapour_fraction ?? 0).toFixed(4))}${tr('molar flow', 'mol/s', (s) => num(s.molar_flow))}${tr('mass flow', 'kg/s', (s) => num(s.mass_flow))}${tr('H', 'J/mol', (s) => num(s.H))}</tbody></table></section>
  <footer class="status"><span class="st">${dot}Solved in 21 ms</span><span>wegstein, 4 passes</span><span>Peng–Robinson · 5 components · 7 units</span></footer></div>`,
    ),
  );
}

// ---------- 3. the parts: menus, an inlet dragged, the larger forms, plots
{
  const menu = (head, type, items) => `<div class="ctx"><div class="chead"><b>${head}</b><span class="t">${type}</span></div>${items
    .map((i) => (i === '-' ? '<hr>' : `<div class="mi${i[2] === 'dim' ? ' dim' : ''}"><span class="tick">${i[2] === 'on' ? I.check : ''}</span><span>${i[0]}</span>${kbd(i[1])}</div>`))
    .join('')}</div>`;
  const heater = unit('heater');
  const drag = `<svg class="pfd canvas" style="height:300px">${gridDefs}
    <path d="M400 88H${312}" class="stream new"/>${drawn(heater, 400, 72)}${port(400, 88)}${port(400 + heater.w * cell, 88)}${text(416, 122, 'heater1', 'uname')}
    <g class="ghost">${drawn(tagOf('feed1', 'feed'), 312 - tagOf('feed1', 'feed').w * cell, 88 - (tagOf('feed1', 'feed').h * cell) / 2)}</g></svg>`;
  const feedBody = `<div class="g">${row('Name', field('feed1'))}${row('Temperature', field('', 'num') + select('K', 'u'))}${row('Pressure', field('', 'num') + select('bar', 'u'))}${row('Flow', field('', 'num') + select('mol/s', 'u'))}${row('Composition', select('Mole fractions'))}${row('<span class="mono dim">methane</span>', field('1', 'num'))}</div>`;
  const column = `${part('Connections')}<div class="g">
      ${row('Feed', select('column feed') + '<span class="at">stage</span>' + field('8', 'num tiny'))}${row('', '<a>Add another feed</a>')}
      ${row('Distillate', field('methanol'))}${row('Bottoms', field('bottoms'))}</div>
    ${part('The column')}<div class="g">${row('Stages', field('15', 'num') + '<span class="u"></span>', 'condenser and reboiler counted')}${row('Condenser', select('Total'))}${row('Reboiler', select('Partial'))}${row('Top pressure', field('1', 'num') + select('atm', 'u'))}</div>
    ${part('Specifications <span class="t">2 of 2</span>')}<div class="g">${row(choice('Reflux ratio'), field('1.5', 'num') + '<span class="u"></span>')}${row(choice('Bottoms’ fraction of'), select('methanol') + field('0.001', 'num small'))}</div>
    <div class="more">${I.chevron}Pressure drop, side draws, side heaters, estimates, method</div>`;
  const reactor = `${part('Connections')}<div class="g">${row('Inlet', select('syngas'))}${row('Outlet', field('product'))}</div>
    ${part('Reactions')}<div class="rx"><div class="eq">CO + 2 H<sub>2</sub> → CH<sub>3</sub>OH</div><div class="g">${row('Converts', select('carbon monoxide'))}${row('Conversion', field('0.85 − 0.0018·(T in °C)', 'mono'))}</div></div>
    <a class="add">Add a reaction</a>
    ${part('Settings')}<div class="g">${row(choice('Outlet temperature'), field('', 'num') + select('°C', 'u'), '', true)}${row('Pressure drop', field('', 'num', 'none') + select('bar', 'u'))}</div>`;
  const py = `${part('Connections')}<div class="g">${row('Inlets', select('gas'))}${row('', '<a>Add another inlet</a>')}${row('Outlet', field('cleaned'))}</div>
    ${part('The class')}<div class="g">${row('Name', field('Membrane', 'mono'))}${row('Changes the components', '<span class="box"></span>')}</div>
    ${part('Parameters')}<div class="g">${row(field('area', 'mono'), field('12', 'num') + select('m²', 'u'))}${row('', '<a>Add a parameter</a>')}</div>`;
  const kinds = [
    ['Phase envelope', 'of a stream', true],
    ['Binary diagram', 'of two components', false],
    ['Heat curves', 'needs a heat exchanger', null],
    ['Reactor profile', 'needs a PFR', null],
    ['Column profile', 'needs a column', null],
    ['Study', 'needs a study', null],
  ];
  const plots = `<div class="plotdemo"><div class="empty"><p>No plots yet.</p><span class="push default">New plot…</span></div>
    ${form('New plot', '', `<div class="kinds">${kinds.map(([n, w, on]) => `<div class="kind${on ? ' sel' : ''}${on === null ? ' dim' : ''}"><span>${n}</span><span class="t">${w}</span></div>`).join('')}</div><div class="g">${row('Stream', select('feed'))}</div>`, '<span class="push">Cancel</span><span class="push default">Add plot</span>', 'position:static')}</div>`;
  const block = (title, say, html, cls = '') => `<section class="block ${cls}"><h2>${title}</h2><p>${say}</p>${html}</section>`;
  fs.writeFileSync(
    new URL('first_details.html', import.meta.url),
    page(
      'The parts',
      `<div class="sheet">
    ${block(
      'Right-click',
      'A menu for what is under the pointer, which is chosen as it opens.',
      `<div class="menus">${menu('cooler', 'heater', [['Settings…', 'Enter'], ['Rename', 'F2'], '-', ['Flip left to right', 'Ctrl+Shift+H'], ['Flip top to bottom', 'Ctrl+Shift+V'], '-', ['Show in the text', 'Ctrl+E'], '-', ['Remove', 'Delete']])}
      ${menu('cold', 'stream, cooler to drum', [['Rename', 'F2'], ['Insert a unit…', ''], ['Plot its phase envelope', ''], '-', ['Disconnect', ''], ['Show in the text', 'Ctrl+E']])}
      ${menu('Diagram', '', [['Add a unit…', ''], ['Add a feed…', ''], '-', ['Select all', 'Ctrl+A'], ['Lay out', 'Ctrl+Shift+L'], ['Fit', 'Home'], '-', ['Grid', '', 'on'], ['Snap', '', 'on']])}</div>`,
      'wide',
    )}
    ${block('An inlet dragged to an empty place', 'The new feed opens already joined to it, as an outlet dragged out makes a product.', `<div class="canvasbox framed">${drag}${form('New feed', 'to heater1’s inlet', feedBody, '<span class="push">Cancel</span><span class="push default">Add feed</span>', 'left:24px;top:24px;width:252px')}</div>`)}
    ${block('Plots', 'The list starts empty. A plot that can’t be made yet says what it needs.', plots)}
    ${block('A column', 'Each specification is chosen by name. The rest is folded away.', form('column', 'Column', column, '', 'position:static;width:376px'), 'tall')}
    ${block('A reactor', 'Reactions are picked from the flowsheet’s own, or written here.', form('reactor', 'Conversion reactor', reactor, '', 'position:static'))}
    ${block('A Python unit', 'It can be placed and joined here, but only Python can solve it, and the form says so.', form('membrane', 'Python unit', py, `<span class="say">${ring}Solve this flowsheet from Python: the application can’t run a Python class.</span>`, 'position:static'))}
  </div>`,
    ),
  );
}
console.log('first_new_unit.html first_solved.html first_details.html');
