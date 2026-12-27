/** What of a form takes the keys: its fields, and a button that chooses what a field would hold. */
const fields = 'input:not(:disabled), select:not(:disabled), button[data-at]';

/**
 * The keys taken to one of a form's fields: the one called `at`, else its first
 * with a ring, else its first. Whether there was one.
 */
export function goToField(form: HTMLElement, at: string): boolean {
  const own = at ? form.querySelector<HTMLElement>(`[data-at="${CSS.escape(at)}"]`) : null;
  const f =
    (own?.matches(fields) ? own : own?.querySelector<HTMLElement>(fields)) ?? form.querySelector<HTMLElement>(fields);
  if (!f) return false;
  f.focus({ preventScroll: true });
  f.scrollIntoView({ block: 'nearest' });
  return true;
}
