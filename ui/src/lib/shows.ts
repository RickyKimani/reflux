// A field that shows what the file has (`use:shows={text}`). The file is read
// again a moment after each change, so what it says can come back while the
// next change is already being typed: the field shows it once it's done with,
// and never over what's typed.
export function shows(field: HTMLInputElement, text: string) {
  let now = text;
  let typing = false;
  const types = () => (typing = field.value !== now);
  // Written, or refused and still there to be put right.
  const given = () => (typing = false);
  // Left with nothing to write: what was typed was put back as it had been.
  const left = () => {
    if (typing) field.value = now;
    typing = false;
  };
  field.value = text;
  field.addEventListener('input', types);
  field.addEventListener('change', given);
  field.addEventListener('blur', left);
  return {
    update(next: string) {
      // Read again and no different: what's there may be a refused change.
      if (next === now) return;
      now = next;
      if (!typing) field.value = next;
    },
    destroy() {
      field.removeEventListener('input', types);
      field.removeEventListener('change', given);
      field.removeEventListener('blur', left);
    },
  };
}
