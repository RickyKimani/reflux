import { describe, expect, it } from 'vitest';
import { shows } from '../src/lib/shows';

// A field is a value that hears its events here: the browser's tests type in
// real ones ("solves and saves with what is typed…").
class Field extends EventTarget {
  value = '';
  type(text: string) {
    this.value = text;
    this.dispatchEvent(new Event('input'));
  }
  says(what: 'change' | 'blur') {
    this.dispatchEvent(new Event(what));
  }
}
const showing = (text: string) => {
  const f = new Field();
  return { f, file: shows(f as unknown as HTMLInputElement, text) };
};

describe('a field that shows what the file has', () => {
  it('shows it, and each change of it', () => {
    const { f, file } = showing('340');
    expect(f.value).toBe('340');
    file.update('350');
    expect(f.value).toBe('350');
  });
  it("keeps what's typed when the change before it is read back", () => {
    const { f, file } = showing('340');
    f.type('345');
    f.says('change');
    f.type('345.5');
    file.update('345');
    expect(f.value).toBe('345.5');
    // Written in its turn, it's the file's to change again.
    f.says('change');
    file.update('345.5');
    file.update('340');
    expect(f.value).toBe('340');
  });
  it("shows the file's once it's left with nothing to write", () => {
    const { f, file } = showing('340');
    f.type('34');
    file.update('350');
    f.type('340');
    expect(f.value).toBe('340');
    f.says('blur');
    expect(f.value).toBe('350');
    file.update('360');
    expect(f.value).toBe('360');
  });
  it('is not being typed in once it says what the file has', () => {
    const { f, file } = showing('340');
    f.type('34');
    f.type('340');
    file.update('350');
    expect(f.value).toBe('350');
  });
  it('leaves a refused change to be put right, however often the file is read', () => {
    const { f, file } = showing('340');
    f.type('-5');
    f.says('change');
    f.says('blur');
    file.update('340');
    expect(f.value).toBe('-5');
    file.update('330');
    expect(f.value).toBe('330');
  });
  it('hears nothing once it has gone', () => {
    const { f, file } = showing('340');
    file.destroy();
    f.type('345');
    file.update('350');
    expect(f.value).toBe('350');
    // Nor its being written or left.
    const { f: g, file: other } = showing('340');
    g.type('345');
    other.destroy();
    g.says('change');
    other.update('350');
    expect(g.value).toBe('345');
    g.says('blur');
    expect(g.value).toBe('345');
  });
});
