// An equation or a rate typeset where it's shown (Svelte's action): Temml
// builds the MathML into the element itself, its text escaped as DOM text,
// so no HTML is ever taken as a string.
import temml from 'temml';
import 'temml/dist/Temml-Local.css';

export function typeset(el: HTMLElement, latex: string) {
  const draw = (l: string) => {
    try {
      temml.render(l, el, { displayMode: true, throwOnError: false });
    } catch {
      el.textContent = l;
    }
  };
  draw(latex);
  return { update: draw };
}
