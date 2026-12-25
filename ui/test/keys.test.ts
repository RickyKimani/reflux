import { describe, expect, it } from 'vitest';
import { belongsToText, isFieldsKey, shortcutOf, webViewTakes } from '../src/lib/keys';

const k = (
  key: string,
  m: Partial<{ ctrlKey: boolean; metaKey: boolean; shiftKey: boolean; altKey: boolean }> = {},
) => ({
  key,
  ctrlKey: false,
  metaKey: false,
  shiftKey: false,
  altKey: false,
  ...m,
});

describe('isFieldsKey', () => {
  it("keeps the diagram's keys and what's typed in a form, and lets the application's go on", () => {
    for (const x of ['a', '5', 'Delete', 'Backspace', 'ArrowUp', '[', ' ', 'Tab', 'Enter', 'Escape', 'F', 'XF5', 'F5x'])
      expect(isFieldsKey(k(x)), x).toBe(true);
    expect(isFieldsKey(k('A', { shiftKey: true }))).toBe(true);
    for (const x of ['F5', 'F8', 'F12']) expect(isFieldsKey(k(x)), x).toBe(false);
    expect(isFieldsKey(k('F5', { shiftKey: true }))).toBe(false);
    for (const m of [{ ctrlKey: true }, { metaKey: true }, { altKey: true }]) {
      for (const x of ['s', 'z', 'F5', 'Enter', 'Tab', 'xArrowUp']) expect(isFieldsKey(k(x, m)), x).toBe(false);
      for (const x of ['a', 'A', 'ArrowLeft', 'Escape']) expect(isFieldsKey(k(x, m)), x).toBe(true);
    }
  });
});

describe('shortcutOf', () => {
  it('writes shortcuts as the menus do', () => {
    expect(shortcutOf(k('p', { ctrlKey: true }))).toBe('Ctrl+P');
    expect(shortcutOf(k('P', { ctrlKey: true, shiftKey: true }))).toBe('Ctrl+Shift+P');
    expect(shortcutOf(k('F8'))).toBe('F8');
    expect(shortcutOf(k('F8', { shiftKey: true }))).toBe('Shift+F8');
    expect(shortcutOf(k(',', { ctrlKey: true }))).toBe('Ctrl+,');
    expect(shortcutOf(k('\\', { ctrlKey: true }))).toBe('Ctrl+\\');
    expect(shortcutOf(k('PageDown', { ctrlKey: true }))).toBe('Ctrl+PageDown');
    expect(shortcutOf(k('s', { metaKey: true }))).toBe('Ctrl+S');
    expect(shortcutOf(k('Escape'))).toBe('Esc');
    expect(shortcutOf(k('x', { altKey: true }))).toBe('Alt+X');
  });
  it('says nothing for a modifier alone', () => {
    for (const m of ['Control', 'Shift', 'Alt', 'Meta']) expect(shortcutOf(k(m))).toBe('');
  });
  it("leaves Shift out of a character it's part of", () => {
    expect(shortcutOf(k('?', { shiftKey: true }))).toBe('?');
    expect(shortcutOf(k('A', { shiftKey: true }))).toBe('Shift+A');
    // Ctrl+Shift+, arrives as <, the shifted comma; typed alone it stays <.
    expect(shortcutOf(k('<', { ctrlKey: true, shiftKey: true }))).toBe('Ctrl+Shift+,');
    expect(shortcutOf(k('<', { metaKey: true, shiftKey: true }))).toBe('Ctrl+Shift+,');
    expect(shortcutOf(k(',', { ctrlKey: true, shiftKey: true }))).toBe('Ctrl+Shift+,');
    expect(shortcutOf(k('<', { shiftKey: true }))).toBe('<');
    expect(shortcutOf(k('<', { ctrlKey: true }))).toBe('Ctrl+<');
    // The diagram's grid and snap: Ctrl+' and Ctrl+Shift+', the quote shifted.
    expect(shortcutOf(k("'", { ctrlKey: true }))).toBe("Ctrl+'");
    expect(shortcutOf(k('"', { ctrlKey: true, shiftKey: true }))).toBe("Ctrl+Shift+'");
    expect(shortcutOf(k("'", { ctrlKey: true, shiftKey: true }))).toBe("Ctrl+Shift+'");
    expect(shortcutOf(k('"', { shiftKey: true }))).toBe('"');
  });
});

describe("the interface's zoom keys", () => {
  it('are Ctrl + and Ctrl − however a layout types them, on the number pad too', () => {
    // US: + is Shift and =; German: + unshifted; the number pad: + and -.
    for (const e of [
      k('=', { ctrlKey: true }),
      k('+', { ctrlKey: true, shiftKey: true }),
      k('+', { ctrlKey: true }),
      k('+', { metaKey: true }),
    ])
      expect(shortcutOf(e)).toBe('Ctrl+Plus');
    for (const e of [k('-', { ctrlKey: true }), k('_', { ctrlKey: true, shiftKey: true }), k('-', { metaKey: true })])
      expect(shortcutOf(e)).toBe('Ctrl+Minus');
    expect(shortcutOf(k('0', { ctrlKey: true }))).toBe('Ctrl+0');
  });
  it('are plain characters without Ctrl, and AltGr is not Ctrl', () => {
    expect(shortcutOf(k('+'))).toBe('+');
    expect(shortcutOf(k('-'))).toBe('-');
    expect(shortcutOf(k('=', { altKey: true }))).toBe('Alt+=');
    expect(shortcutOf(k('+', { ctrlKey: true, altKey: true }))).toBe('Ctrl+Alt++');
  });
});

describe('webViewTakes', () => {
  it("names the web view's own keys: reload, print, find, zoom, back and forward", () => {
    for (const s of [
      'F5',
      'Ctrl+F5',
      'Shift+F5',
      'Ctrl+Shift+F5',
      'Ctrl+R',
      'Ctrl+Shift+R',
      'Ctrl+P',
      'Ctrl+Shift+P',
      'Ctrl+F',
      'F3',
      'Shift+F3',
      'Ctrl+G',
      'Ctrl+Shift+G',
      'F7',
      'Ctrl+U',
      'Ctrl+S',
      'Ctrl+O',
      'Ctrl+Plus',
      'Ctrl+Minus',
      'Ctrl+0',
      'Alt+Left',
      'Alt+Right',
      'BrowserBack',
      'BrowserRefresh',
      'Shift+BrowserRefresh',
    ])
      expect(webViewTakes(s), s).toBe(true);
  });
  it('leaves typing, editing, moving and the developer tools alone', () => {
    for (const s of [
      'R',
      'Shift+R',
      'Ctrl+C',
      'Ctrl+V',
      'Ctrl+X',
      'Ctrl+A',
      'Ctrl+Z',
      'F12',
      'Ctrl+Shift+I',
      'Left',
      'Alt+Up',
      'Ctrl+Left',
      'Tab',
      'Ctrl+Alt+R',
      'Ctrl+RR',
      'F55',
      'xF5',
      'Browser',
      'Ctrl+1',
      '0',
    ])
      expect(webViewTakes(s), s).toBe(false);
  });
});

describe('belongsToText', () => {
  it("keeps typing and a text field's own keys for it", () => {
    for (const s of [
      'A',
      'Shift+A',
      '?',
      'Ctrl+Z',
      'Ctrl+Y',
      'Ctrl+A',
      'Ctrl+Shift+Left',
      'Enter',
      'Shift+Tab',
      'Backspace',
      'Space',
    ])
      expect(belongsToText(s), s).toBe(true);
  });
  it('lets the application have its own shortcuts in a text field', () => {
    for (const s of ['Ctrl+S', 'Ctrl+P', 'Ctrl+Shift+P', 'F5', 'F8', 'Shift+F8', 'Ctrl+N', 'Ctrl+W'])
      expect(belongsToText(s), s).toBe(false);
  });
  it('names the keys a menu writes, Shift on a letter, a digit or a named key only', () => {
    const k = (
      key: string,
      m: Partial<{ ctrlKey: boolean; shiftKey: boolean; altKey: boolean; metaKey: boolean }> = {},
    ) => shortcutOf({ key, ctrlKey: false, metaKey: false, shiftKey: false, altKey: false, ...m });
    expect(k(' ', { ctrlKey: true })).toBe('Ctrl+Space');
    expect(['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].map((x) => k(x, { altKey: true }))).toEqual([
      'Alt+Up',
      'Alt+Down',
      'Alt+Left',
      'Alt+Right',
    ]);
    expect(k('F8', { shiftKey: true })).toBe('Shift+F8');
    expect(k('P', { ctrlKey: true, shiftKey: true })).toBe('Ctrl+Shift+P');
    expect(k('1', { shiftKey: true })).toBe('Shift+1');
    expect(k('?', { shiftKey: true })).toBe('?');
  });
  it("a shortcut is the text's only whole", () => {
    expect(belongsToText('Ctrl+Alt+P')).toBe(false);
    expect(belongsToText('Alt+Ctrl+Z')).toBe(false);
    expect(belongsToText('Ctrl+Enter')).toBe(false);
    expect(belongsToText('Ctrl+Home')).toBe(true);
  });
});
