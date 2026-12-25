// Keyboard shortcuts as the menus write them: Ctrl+Shift+P, F8, Shift+F8.

export interface KeyLike {
  key: string;
  ctrlKey: boolean;
  metaKey: boolean;
  shiftKey: boolean;
  altKey: boolean;
}

const named: Record<string, string> = {
  ' ': 'Space',
  ArrowUp: 'Up',
  ArrowDown: 'Down',
  ArrowLeft: 'Left',
  ArrowRight: 'Right',
  Escape: 'Esc',
  ',': ',',
  '\\': '\\',
};

/** A character Shift makes of a key a shortcut names unshifted. */
const shiftedOf: Record<string, string> = { '<': ',', '"': "'" };

/**
 * Ctrl + and Ctrl −, however the layout types them: + is Shift and = on some
 * keyboards, a key of its own on others and on the number pad.
 */
const zoomKeys: Record<string, string> = { '+': 'Plus', '=': 'Plus', '-': 'Minus', _: 'Minus' };

/** The shortcut a key press is, or '' for a modifier alone. */
export function shortcutOf(e: KeyLike): string {
  if (['Control', 'Shift', 'Alt', 'Meta'].includes(e.key)) return '';
  const zoom = (e.ctrlKey || e.metaKey) && !e.altKey ? zoomKeys[e.key] : undefined;
  if (zoom) return `Ctrl+${zoom}`;
  let k = named[e.key] ?? e.key;
  if (k.length === 1) k = k.toUpperCase();
  const mods: string[] = [];
  if (e.ctrlKey || e.metaKey) mods.push('Ctrl');
  if (e.altKey) mods.push('Alt');
  // Shift is part of a printed character (?, +) but a modifier of a letter, a
  // digit or a named key (each named key has a capital: F8, Up, Space).
  // Shift makes , a < and ' a " on most layouts: with Ctrl the menus still
  // write Ctrl+Shift+, (the simulation's settings) and Ctrl+Shift+' (snap).
  // Some layouts and tools send the comma itself, Shift held.
  const unshifted =
    e.shiftKey && (e.ctrlKey || e.metaKey)
      ? (shiftedOf[k] ?? (Object.values(shiftedOf).includes(k) ? k : undefined))
      : undefined;
  if (unshifted) k = unshifted;
  if (e.shiftKey && (unshifted || /[A-Z0-9]/.test(k))) mods.push('Shift');
  return [...mods, k].join('+');
}

/**
 * Whether a shortcut is one a web view acts on itself when no command takes
 * it: reload, which lost the unsaved text (the owner's notes of 2026-12-23),
 * print, find, its own zoom, back and forward. The application is a program,
 * not a page, so it never lets one through. F12 is left for development.
 */
export function webViewTakes(shortcut: string): boolean {
  return /^((Ctrl\+)?(Shift\+)?(F5|F3|F7)|Ctrl\+(Shift\+)?[RPFGUSO]|Ctrl\+(Plus|Minus|0)|Alt\+(Left|Right)|(Shift\+)?Browser.+)$/.test(
    shortcut,
  );
}

/**
 * Whether a key pressed in a form on the diagram stays in it: all but the
 * application's own (Ctrl+Z, F5, …), so the diagram's (Delete, the arrows,
 * [ and ]) never act on the block under it. Ctrl+A and the arrows are the
 * field's, Esc the form's.
 */
export function isFieldsKey(e: KeyLike): boolean {
  if (!e.ctrlKey && !e.metaKey && !e.altKey) return !/^F\d+$/.test(e.key);
  return e.key === 'Escape' || e.key.toLowerCase() === 'a' || e.key.startsWith('Arrow');
}

/** Whether a shortcut is one a text field types or edits with itself. */
export function belongsToText(shortcut: string): boolean {
  if (/^(Shift\+)?.$/.test(shortcut)) return true;
  return /^(Ctrl\+(Shift\+)?(Z|Y|A|C|X|V|Left|Right|Up|Down|Home|End|Backspace|Delete)|(Shift\+)?(Left|Right|Up|Down|Home|End|Backspace|Delete|Enter|Tab|PageUp|PageDown|Space))$/.test(
    shortcut,
  );
}
