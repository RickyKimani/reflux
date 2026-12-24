// Matching for Go to anything and the commands: the query's characters in
// order in the name, case ignored, scored so a prefix beats a word's start,
// which beats a run, which beats a scatter.

export interface Match {
  score: number;
  /** The name's characters that matched, for highlighting. */
  at: number[];
}

const isWordStart = (s: string, i: number): boolean => {
  if (i === 0) return true;
  const p = s[i - 1] ?? '';
  const c = s[i] ?? '';
  return /[\s._\-/›:[\]()]/.test(p) || (p === p.toLowerCase() && c !== c.toLowerCase());
};

/** The best match of `query` in `name`, or null if its letters aren't there in order. */
export function match(query: string, name: string): Match | null {
  const q = query.trim().toLowerCase();
  if (q === '') return { score: 0, at: [] };
  const n = name.toLowerCase();
  // A whole substring first: it's what was meant when it's there.
  const sub = n.indexOf(q);
  if (sub >= 0) {
    const at = [...Array(q.length).keys()].map((k) => k + sub);
    return { score: 1000 - sub + (sub === 0 ? 500 : 0) + (isWordStart(name, sub) ? 200 : 0) - name.length, at };
  }
  // Else in order, each letter at the next word's start where it can be.
  const at: number[] = [];
  let score = 0;
  let from = 0;
  for (const c of q) {
    if (c === ' ') continue;
    let best = -1;
    for (let i = from; i < n.length; i++) {
      if (n[i] !== c) continue;
      if (best < 0) best = i;
      if (isWordStart(name, i)) {
        best = i;
        break;
      }
    }
    if (best < 0) return null;
    const last = at[at.length - 1];
    score += isWordStart(name, best) ? 30 : last !== undefined && best === last + 1 ? 20 : 1;
    at.push(best);
    from = best + 1;
  }
  return { score: score - name.length, at };
}

/** The items whose names match, best first, ties in their own order. */
export function rank<T>(query: string, items: readonly T[], name: (t: T) => string): { item: T; match: Match }[] {
  const out: { item: T; match: Match }[] = [];
  for (const item of items) {
    const m = match(query, name(item));
    if (m) out.push({ item, match: m });
  }
  // Ties keep their order (sort is stable), and an empty query's are all 0.
  return out.sort((a, b) => b.match.score - a.match.score);
}
