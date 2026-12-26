// A drawn chart as a file (D13): its SVG with each element's computed style
// written in, so it reads the same outside the application, on the page's
// background; and a PNG of that at twice its size. The browser draws both, in
// the theme asked for, whichever is shown (M15's D13).

import type { OwnTheme } from './settings';

const styled = [
  'fill',
  'stroke',
  'stroke-width',
  'stroke-dasharray',
  'stroke-linejoin',
  'opacity',
  'font-family',
  'font-size',
  'font-weight',
  'font-variant-numeric',
] as const;

/** The chart as a standalone SVG document, in a theme's colours. */
export function svgText(svg: SVGSVGElement, theme: OwnTheme): string {
  // The chart itself wears the theme while its styles are read, all before
  // the page is drawn again, so nothing on the screen changes.
  svg.dataset.theme = theme;
  try {
    return written(svg);
  } finally {
    delete svg.dataset.theme;
  }
}

function written(svg: SVGSVGElement): string {
  const copy = svg.cloneNode(true) as SVGSVGElement;
  const from = [svg, ...svg.querySelectorAll('*')];
  const to = [copy, ...copy.querySelectorAll('*')];
  from.forEach((el, i) => {
    const c = to[i];
    if (!c) return;
    c.removeAttribute('class');
    // A clip path's shapes draw nothing: their style is never seen.
    if (el.tagName === 'defs' || el.closest('defs')) return;
    const cs = getComputedStyle(el);
    c.setAttribute('style', styled.map((p) => `${p}:${cs.getPropertyValue(p)}`).join(';'));
  });
  copy.removeAttribute('role');
  delete copy.dataset.theme;
  copy.setAttribute('style', '');
  const bg = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
  bg.setAttribute('width', '100%');
  bg.setAttribute('height', '100%');
  bg.setAttribute('fill', getComputedStyle(svg).getPropertyValue('--bg').trim() || 'Canvas');
  copy.insertBefore(bg, copy.firstChild);
  return `<?xml version="1.0" encoding="UTF-8"?>\n${new XMLSerializer().serializeToString(copy)}\n`;
}

/** The chart as PNG bytes, drawn from its SVG at `scale` times its size. */
export async function pngBytes(svg: SVGSVGElement, theme: OwnTheme, scale = 2): Promise<Uint8Array> {
  const w = svg.width.baseVal.value;
  const h = svg.height.baseVal.value;
  const img = new Image();
  img.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svgText(svg, theme))}`;
  await img.decode();
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(w * scale);
  canvas.height = Math.round(h * scale);
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('no canvas to draw on');
  ctx.scale(scale, scale);
  ctx.drawImage(img, 0, 0, w, h);
  const blob = await new Promise<Blob | null>((ok) => canvas.toBlob(ok, 'image/png'));
  if (!blob) throw new Error('the PNG could not be made');
  return new Uint8Array(await blob.arrayBuffer());
}
