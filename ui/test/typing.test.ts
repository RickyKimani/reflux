import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { Typing } from '../src/lib/typing';

// Esc in a field of a form (the owner's answer of 2026-12-25). A field here
// is a value that hears its events: the browser's tests type in real ones.
class Field {
  heard: string[] = [];
  constructor(public value: string) {}
  dispatchEvent(e: Event) {
    this.heard.push(`${e.type}${e.bubbles ? ' up' : ''}`);
    return true;
  }
}
beforeEach(() => vi.stubGlobal('HTMLInputElement', Field));
afterEach(() => vi.unstubAllGlobals());
const on = (target: unknown) => ({ target }) as Event;

describe('what Esc puts back', () => {
  it('is what the field held before what was typed, and says so', () => {
    const f = new Field('240');
    const t = new Typing();
    t.begins(on(f));
    f.value = '25';
    t.begins(on(f));
    f.value = '250 ';
    expect(t.back()).toBe("“250” wasn't kept: Esc puts back what was there.");
    expect(f.value).toBe('240');
    expect(f.heard).toEqual(['input up']);
    // Once is all there is to put back.
    expect(t.back()).toBeNull();
  });
  it('says a change where nothing is left of it', () => {
    const f = new Field('240');
    const t = new Typing();
    t.begins(on(f));
    f.value = ' ';
    expect(t.back()).toBe("The change wasn't kept: Esc puts back what was there.");
  });
  it('is nothing for a field not typed in, or done with', () => {
    const t = new Typing();
    expect(t.back()).toBeNull();
    const f = new Field('1');
    t.begins(on(f));
    expect(t.back()).toBeNull();
    f.value = '2';
    t.over();
    expect(t.back()).toBeNull();
    expect(f.value).toBe('2');
    expect(f.heard).toEqual([]);
  });
  it("is the last field's typed in, and never a list's", () => {
    const [a, b] = [new Field('a'), new Field('b')];
    const t = new Typing();
    t.begins(on(a));
    a.value = 'aa';
    t.begins(on(b));
    b.value = 'bb';
    t.begins(on({ value: 'x' }));
    t.back();
    expect([a.value, b.value]).toEqual(['aa', 'b']);
  });
});
