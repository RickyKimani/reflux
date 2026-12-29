// Times of a run through time, in words and on an axis (M13 step 17). reflux
// counts them in seconds from the run's start.

/** A time in words: `45 s`, `3 min 40 s`, `1 h 5 min`. Tenths of a second only where a run is that short. */
export function clock(seconds: number): string {
  const s = Math.max(0, seconds);
  if (s < 60) return `${Number(s.toFixed(s < 10 ? 1 : 0))} s`;
  const whole = Math.round(s);
  const [big, small, one, two] = whole < 3600 ? [60, 1, 'min', 's'] : [3600, 60, 'h', 'min'];
  const n = Math.round(whole / small);
  const per = big / small;
  const rest = n % per;
  return `${Math.floor(n / per)} ${one}${rest ? ` ${rest} ${two}` : ''}`;
}

/** The unit a run of this many seconds is best read in, and how many seconds it is. */
export function timeUnit(lasts: number): { unit: string; seconds: number } {
  if (lasts <= 180) return { unit: 's', seconds: 1 };
  return lasts <= 3 * 3600 ? { unit: 'min', seconds: 60 } : { unit: 'h', seconds: 3600 };
}

const seconds: Record<string, number> = { s: 1, min: 60, h: 3600 };

/** A time as the form has it, in seconds; null where it's in no unit of a clock's, or no number. */
export function inSeconds(a: { text: string; unit: string }): number | null {
  const per = seconds[a.unit];
  const n = a.text.trim() === '' ? NaN : Number(a.text);
  return per !== undefined && Number.isFinite(n) ? n * per : null;
}

/**
 * The place of the time kept nearest one asked for; −1 where none is. A time
 * at which something's changed at once is kept twice, just before and just
 * after: its second.
 */
export function nearest(times: readonly number[], at: number): number {
  let best = -1;
  for (const [i, t] of times.entries()) {
    const b = times[best];
    if (b === undefined || t === b || Math.abs(t - at) < Math.abs(b - at)) best = i;
  }
  return best;
}

/** A moment in words: its time, and of the two at one time which it is. */
export function momentWords(times: readonly number[], i: number): string {
  const t = times[i] ?? 0;
  return clock(t) + (times[i + 1] === t ? ', just before the change' : '');
}
