import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// A field never offers what was typed in another flowsheet, as a browser's
// autofill does (the owner's notes of 2026-12-23): each text field says so
// itself, and the windows turn the web view's autofill off.
const ui = join(__dirname, '..');
const components = join(ui, 'src', 'components');

describe('the fields', () => {
  const fields = readdirSync(components)
    .filter((f) => f.endsWith('.svelte'))
    .flatMap((f) =>
      [...readFileSync(join(components, f), 'utf8').matchAll(/<input\b[\s\S]*?\/>/g)].map((m) => ({ f, tag: m[0] })),
    )
    .filter(({ tag }) => !/type="(checkbox|radio)"/.test(tag));
  it('are read from every component', () => {
    expect(fields.length).toBeGreaterThan(20);
  });
  it("ask for no autofill, each by its own attribute, and underline no compound's name as a misspelling", () => {
    expect(fields.filter(({ tag }) => !tag.includes('autocomplete="off"')).map(({ f, tag }) => `${f}: ${tag}`)).toEqual(
      [],
    );
    expect(readFileSync(join(ui, 'index.html'), 'utf8')).toContain('<body spellcheck="false">');
  });
});

describe('the windows', () => {
  it("have the web view's autofill off, the first and each one opened after it", () => {
    const conf = JSON.parse(readFileSync(join(ui, 'src-tauri', 'tauri.conf.json'), 'utf8')) as {
      app: { windows: { generalAutofillEnabled?: boolean }[] };
    };
    expect(conf.app.windows.map((w) => w.generalAutofillEnabled)).toEqual([false]);
    expect(readFileSync(join(ui, 'src', 'shell.ts'), 'utf8')).toContain('generalAutofillEnabled: false');
  });
  it('may zoom their page', () => {
    const cap = readFileSync(join(ui, 'src-tauri', 'capabilities', 'default.json'), 'utf8');
    expect((JSON.parse(cap) as { permissions: unknown[] }).permissions).toContain(
      'core:webview:allow-set-webview-zoom',
    );
  });
});
