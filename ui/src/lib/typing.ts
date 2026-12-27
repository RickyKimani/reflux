// What Esc puts back (the owner, 2026-12-25): the field being typed in, and
// what it held before. A form tells it of each key typed, and that a field is
// done with: once it's written, or left.
export class Typing {
  private of: { field: HTMLInputElement; before: string } | null = null;

  /** A field is about to change by what's typed. */
  begins(e: Event): void {
    const f = e.target;
    if (f instanceof HTMLInputElement && this.of?.field !== f) this.of = { field: f, before: f.value };
  }
  over(): void {
    this.of = null;
  }
  /** What was typed put back to what was there, and that said; null where nothing was typed. */
  back(): string | null {
    const t = this.of;
    if (!t || t.field.value === t.before) return null;
    const lost = t.field.value.trim();
    t.field.value = t.before;
    t.field.dispatchEvent(new Event('input', { bubbles: true }));
    return `${lost ? `“${lost}”` : 'The change'} wasn't kept: Esc puts back what was there.`;
  }
}
