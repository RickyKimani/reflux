// Numbers on screen, as docs/ui-design.md's "Numbers" and "Type" have them:
// significant figures (five by default), decimal from 10⁻³ to 10⁶ and a×10ⁿ
// outside, fractions to four decimals, U+2212 for minus, an em dash for no
// value. The clipboard and CSV take the report's own numbers, not these.

export const minus = '−';
export const noValue = '—';

const superscript: Record<string, string> = {
  '-': '⁻',
  '0': '⁰',
  '1': '¹',
  '2': '²',
  '3': '³',
  '4': '⁴',
  '5': '⁵',
  '6': '⁶',
  '7': '⁷',
  '8': '⁸',
  '9': '⁹',
};

/** An exponent written as superscripts: −16 as ⁻¹⁶. */
export function superscripted(n: number): string {
  return String(n)
    .split('')
    .map((c) => superscript[c] ?? c)
    .join('');
}

function signed(s: string): string {
  return s.replace(/-/g, minus);
}

/** A finite number: anything else (null, a string, NaN, ±∞) isn't, with no coercing. */
export const finite = (x: unknown): x is number => Number.isFinite(x);

/** A value to `figures` significant figures, or an em dash if it has none. */
export function formatNumber(x: number | null | undefined, figures = 5): string {
  if (!finite(x)) return noValue;
  const f = Math.min(Math.max(Math.round(figures), 1), 15);
  if (x === 0) return '0';
  // Rounded first, so rounding that carries it out of the decimal range
  // (999 999.7 to 1.0000×10⁶) is seen. toPrecision alone goes to an exponent
  // from 10⁵ at five figures, so the digits after the point are counted here.
  const r = Number(x.toPrecision(f));
  const exp = Number(r.toExponential().split('e')[1]);
  if (exp >= -3 && exp < 6) return signed(r.toFixed(Math.max(0, f - 1 - exp)));
  return scientific(x, f);
}

/** a×10ⁿ, `figures` significant figures in a; an exact zero is 0 (a balance met exactly, step 17). */
export function scientific(x: number, figures: number): string {
  if (x === 0) return '0';
  const [m, e] = x.toExponential(Math.max(figures - 1, 0)).split('e');
  return `${signed(m ?? '')}×10${superscripted(Number(e))}`;
}

/** A fraction (vapour, mole, mass) to four decimals, so a column lines up. */
export function formatFraction(x: number | null | undefined): string {
  if (!finite(x)) return noValue;
  const s = x.toFixed(4);
  return signed(s === '-0.0000' ? '0.0000' : s);
}

/** A time as the status bar says it: 21 ms, 1.4 s, 2 min 5 s. */
export function formatDuration(ms: number): string {
  if (!Number.isFinite(ms) || ms < 0) return noValue;
  if (ms < 1000) return `${Math.round(ms)} ms`;
  if (ms < 60_000) return `${(ms / 1000).toFixed(ms < 10_000 ? 1 : 0)} s`;
  const s = Math.round(ms / 1000);
  return `${Math.floor(s / 60)} min ${s % 60} s`;
}

/**
 * A unit as the screen writes it: degC as °C, m3 as m³, J/(mol K) as
 * J/(mol·K). The clipboard and CSV keep the report's own text.
 */
export function displayUnit(u: string): string {
  return u
    .replace(/\bdeg([CFR])\b/g, '\u00b0$1')
    .replace(/([A-Za-z)])\^(-?\d+)(?![.\d])/g, (_m, s: string, n: string) => s + superscripted(Number(n)))
    .replace(/([A-Za-z])(-?\d+)\b/g, (_m, s: string, n: string) => s + superscripted(Number(n)))
    .replace(/([A-Za-z\u00b2\u00b3\u00b9\u2070-\u2079]) (?=[A-Za-z])/g, '$1\u00b7');
}

/** A count with its noun: 1 component, 5 components, no units. */
export function counted(n: number, one: string, many = `${one}s`): string {
  return n === 0 ? `no ${many}` : `${n} ${n === 1 ? one : many}`;
}
