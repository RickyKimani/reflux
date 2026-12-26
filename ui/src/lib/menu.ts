// A right-click menu's rows (the owner's review of 2026-12-23): what can be
// done with the thing under the pointer, in groups, a rule between them.

export interface MenuItem {
  label: string;
  /** What it does, in words under it. */
  about?: string;
  /** Its key, as the menu bar writes it. */
  key?: string;
  /** On or off, for a setting; none for an action. */
  checked?: boolean;
  disabled?: boolean;
  run: () => void;
}

export interface ContextMenu {
  /** What it's about: its name, and what that is. */
  title: string;
  what: string;
  groups: MenuItem[][];
  /** Where it opens, px on the window. */
  x: number;
  y: number;
}

/** The next row a key moves to among `items`, past the disabled ones and round the ends; `from` −1 for none yet. */
export function nextItem(items: readonly { disabled?: boolean }[], from: number, dir: 1 | -1): number {
  const n = items.length;
  // Backwards from none yet is from past the end, as from the first.
  const start = dir === -1 ? Math.max(from, 0) : from;
  for (let k = 1; k <= n; k++) {
    const i = (((start + dir * k) % n) + n) % n;
    if (!(items[i] as { disabled?: boolean }).disabled) return i;
  }
  return -1;
}
