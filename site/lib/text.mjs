// Text as HTML: code in colour, the repository's Markdown as pages, and Python's
// docstrings.
import path from 'node:path';
import { Marked } from 'marked';
import { blob, file, has, read, repository } from './source.mjs';

export const esc = (s) =>
  String(s).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/** Things worth a person's look that don't stop a build. */
export const notes = [];

// ---- Code ----------------------------------------------------------------------

const kinds = {
  toml: [
    ['c', /#[^\n]*/y],
    ['h', /^\[[^\n#]*\]/my],
    ['k', /^[ \t]*[\w."-]+(?=[ \t]*=)/my],
    ['s', /"(?:\\.|[^"\\\n])*"|'[^'\n]*'/y],
    ['n', /\b\d[\d_.]*(?:e[+-]?\d+)?\b|\btrue\b|\bfalse\b/y],
  ],
  python: [
    ['c', /#[^\n]*/y],
    ['s', /"""[\s\S]*?"""|f?"(?:\\.|[^"\\\n])*"|f?'(?:\\.|[^'\\\n])*'/y],
    [
      'h',
      /\b(?:and|as|class|def|else|except|for|from|if|import|in|is|lambda|not|or|raise|return|try|while|with|yield|None|True|False)\b/y,
    ],
    ['n', /\b\d[\d_.]*(?:e[+-]?\d+)?\b/y],
    ['', /\w+/y],
  ],
  shell: [
    ['c', /#[^\n]*/y],
    ['s', /"[^"\n]*"|'[^'\n]*'/y],
    ['k', /(?<=\s)--?[\w-]+/y],
    ['', /\w+/y],
  ],
  json: [
    ['k', /"(?:\\.|[^"\\\n])*"(?=\s*:)/y],
    ['s', /"(?:\\.|[^"\\\n])*"/y],
    ['n', /-?\b\d[\d.]*(?:e[+-]?\d+)?\b|\b(?:true|false|null)\b/y],
  ],
};
kinds.bash = kinds.powershell = kinds.sh = kinds.shell;

/** Code as HTML, its parts in the application's own colours. */
export function code(text, language) {
  const rules = kinds[language];
  if (!rules) return esc(text);
  let out = '';
  for (let at = 0; at < text.length;) {
    let took = false;
    for (const [kind, rule] of rules) {
      rule.lastIndex = at;
      const m = rule.exec(text);
      if (!m || !m[0]) continue;
      out += kind ? `<span class="${kind}">${esc(m[0])}</span>` : esc(m[0]);
      at += m[0].length;
      took = true;
      break;
    }
    if (!took) out += esc(text[at++]);
  }
  return out;
}

export const block = (text, language = '') =>
  `<pre class="code" tabindex="0"><code>${code(text.replace(/\n$/, ''), language)}</code></pre>`;

// ---- Plain words ----------------------------------------------------------------

// The repository's documents name the plans they came from, "(M8's D5)", which say
// nothing to a reader of the site. Those in brackets are taken out here.
const mark = String.raw`(?:(?:M\d+[a-z]?|ABI \d+)(?:'s)?|D[1-4]?\d\b|(?:exit )?criterion \d+|steps? \d+(?:(?: to | and |–)\d+)?)`;
const marks = String.raw`${mark}(?:(?:,| and| to|, and|;)?\s+${mark})*`;
const planned = [
  [new RegExp(String.raw`[ \n]*\((?:since |from |in |until )?${marks}(?:,? as amended[^()]*)?\)`, 'g'), ''],
  [new RegExp(String.raw`(\([^()]*?)[,;]\s+${marks}\)`, 'g'), '$1)'],
  [new RegExp(String.raw`\(${marks}[,;:]\s+`, 'g'), '('],
  [/\b(?:one|two|some) of M12's (models|equations)/g, 'the models beyond the cubics'],
  [/\bM12's equations of state/g, 'Equations of state beyond the cubics'],
  [/\bM12 equation's/g, "equation beyond the cubics'"],
  [/\bM12's (models|equations)/g, 'the $1 beyond the cubics'],
  [/\bM\d+[a-z]?'s (?=\[|")/g, ''],
  [/ \(\[m\d+[a-z]?-plan\.md\]\([^)]*\), D[1-4]?\d\)/g, ''],
  [/ \(D[1-4]?\d in \[m\d+[a-z]?-plan\.md\]\([^)]*\)\)/g, ''],
];
export function plain(text) {
  for (const [what, by] of planned) text = text.replace(what, by);
  return text;
}
const left = /\bM\d+[a-z]?\b(?!\.)|\bD[1-4]?\d\b/; // not D86, a distillation's standard

/** Notes a document that still names a plan, once cleaned, with the line to put right. */
export function checkPlain(name, text) {
  let fenced = false;
  for (const line of plain(text).split('\n')) {
    if (line.startsWith('```')) fenced = !fenced;
    if (!fenced && left.test(line)) notes.push(`${name} still names a plan: "${line.trim().slice(0, 90)}"`);
  }
}

// ---- Markdown --------------------------------------------------------------------

/** A heading's address, as GitHub makes it, so the documents' own links work. */
export function slugger() {
  const seen = new Map();
  return (text) => {
    const s = text
      .toLowerCase()
      .replace(/<[^>]*>/g, '')
      .replace(/[^\p{L}\p{N}\p{M}\s_-]/gu, '')
      .trim()
      .replace(/\s/g, '-');
    const n = seen.get(s) ?? 0;
    seen.set(s, n + 1);
    return n ? `${s}-${n}` : s;
  };
}

/**
 * A Markdown document of the repository as a page's body.
 * site: { page(path): the site's page for a document, or undefined; called(path): what to
 *         call it in a sentence; picture(path, alt): a picture of the repository's, as HTML }
 * swaps: [from, to] pairs of words this page puts another way; drop: headings left out.
 */
export function document(source, { site, swaps = [], drop = [] }) {
  let text = read(source);
  for (const [a, b] of swaps) text = text.replace(a, b);
  for (const h of drop) text = without(text, h);
  checkPlain(source, text);
  text = plain(text);
  // "[ui.md](ui.md) has the keys" names a file. The site says which page that is.
  text = text.replace(
    /(^|\n\n|[.!?]\s+)?\[(?:docs\/)?[\w-]+\.md\]\(([^)#\s]+)(#[^)\s]*)?\)/g,
    (all, start, to, hash = '') => {
      const called = site.called(path.posix.normalize(path.posix.join(path.posix.dirname(source), to)));
      if (!called) return all;
      return `${start ?? ''}[${start === undefined ? called : called[0].toUpperCase() + called.slice(1)}](${to}${hash})`;
    },
  );

  const slug = slugger();
  const headings = [];
  let title = '';
  const folder = path.posix.dirname(source);
  const inside = (href) => path.posix.normalize(path.posix.join(folder, href));
  const link = (href) => {
    if (/^[a-z]+:/.test(href) || href.startsWith('#')) return href;
    const [p, hash] = href.split('#');
    const target = inside(p);
    const page = site.page(target);
    if (page !== undefined) return `${page}${hash ? `#${hash}` : ''}`;
    if (!has(target)) notes.push(`${source} links to ${href}, which isn't there`);
    return `${blob(target)}${hash ? `#${hash}` : ''}`;
  };
  const md = new Marked({
    gfm: true,
    renderer: {
      heading({ tokens, depth }) {
        const inner = this.parser.parseInline(tokens);
        const words = inner.replace(/<[^>]*>/g, '');
        const id = slug(
          tokens
            .map((t) => t.text ?? t.raw)
            .join('')
            .replaceAll('`', ''),
        );
        if (depth === 1) {
          title = words;
          return '';
        }
        headings.push({
          id,
          depth,
          html: inner,
          words: words
            .replaceAll('&quot;', '"')
            .replaceAll('&#39;', "'")
            .replaceAll('&amp;', '&')
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>'),
        });
        return `<h${depth} id="${esc(id)}"><a class="here" href="#${esc(id)}">${inner}</a></h${depth}>\n`;
      },
      code({ text: t, lang }) {
        return block(t, lang);
      },
      table(token) {
        const row = (cells, tag) =>
          `<tr>${cells.map((c) => `<${tag}${c.align ? ` class="${c.align}"` : ''}>${this.parser.parseInline(c.tokens)}</${tag}>`).join('')}</tr>`;
        const head = token.header.some((c) => c.text) ? `<thead>${row(token.header, 'th')}</thead>` : '';
        return `<div class="scroll" tabindex="0"><table>${head}<tbody>${token.rows.map((r) => row(r, 'td')).join('')}</tbody></table></div>\n`;
      },
      link({ href, tokens }) {
        return `<a href="${esc(link(href))}">${this.parser.parseInline(tokens)}</a>`;
      },
      image({ href, text: alt }) {
        return site.picture(inside(href), alt);
      },
      paragraph({ tokens }) {
        const inner = this.parser.parseInline(tokens);
        return tokens.length === 1 && tokens[0].type === 'image' ? inner : `<p>${inner}</p>\n`;
      },
    },
  });
  const html = md.parse(text);
  return { title, html, headings };
}

/** A document without one of its sections. */
function without(text, heading) {
  const lines = text.split('\n');
  const at = lines.findIndex((l) => l.replace(/^#+ /, '') === heading && /^#+ /.test(l));
  if (at < 0) return text;
  const depth = /^#+/.exec(lines[at])[0].length;
  let end = at + 1;
  for (let fenced = false; end < lines.length; end++) {
    if (lines[end].startsWith('```')) fenced = !fenced;
    if (!fenced && (/^(#+) /.exec(lines[end])?.[1].length ?? 9) <= depth) break;
  }
  return [...lines.slice(0, at), ...lines.slice(end)].join('\n');
}

// ---- Docstrings -------------------------------------------------------------------

/** A docstring as HTML: paragraphs, code where it's indented, and names as links. */
export function docstring(text, link = (s) => s) {
  const parts = plain(text)
    .trim()
    .split(/\n[ \t]*\n/);
  let out = '';
  for (let i = 0; i < parts.length; i++) {
    if (/^ {4}/.test(parts[i])) {
      const lines = [parts[i]];
      while (i + 1 < parts.length && /^ {4}/.test(parts[i + 1])) lines.push(parts[++i]);
      const text = lines.join('\n\n').replace(/^ {4}/gm, '');
      out += block(text, /^\[|^\w+ = "/m.test(text) && !/^(import|def|class) /m.test(text) ? 'toml' : 'python');
      continue;
    }
    const inline = esc(parts[i])
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/(<code>.*?<\/code>)|((?<![\w.])[\w.]*\w(?:\(\))?)/gs, (all, c, word) => c ?? link(word));
    out += `<p>${inline}</p>`;
  }
  return out;
}

export { blob, file, repository };
