import { readdirSync, readFileSync } from 'node:fs';
import type { languages } from 'monaco-editor';
import { compile } from 'monaco-editor/editor/standalone/common/monarch/monarchCompile.js';
import { MonarchTokenizer } from 'monaco-editor/editor/standalone/common/monarch/monarchLexer.js';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  codeTokens,
  completionKind,
  expressionConfiguration,
  expressionGrammar,
  expressionLanguageId,
  languageId,
  fromMonacoPosition,
  grammar,
  languageConfiguration,
  markerSeverity,
  themeFrom,
  toMonacoRange,
  tokenStyles,
  type CodeToken,
} from '../src/lib/code';
import { root } from './root';

// The service's legend, read from its source (service/language.v), so a
// token type it adds without a style here fails.
const language = readFileSync(join(root, 'service', 'language.v'), 'utf8');
const list = (name: string) => {
  const m = new RegExp(`pub const ${name} = \\[([^\\]]*)\\]`).exec(language);
  return [...(m?.[1] ?? '').matchAll(/'([^']+)'/g)].map((x) => x[1] ?? '');
};
const types = list('token_types');
const modifiers = list('token_modifiers');

// Every token a grammar gives, gathered from its rules.
function tokensOf(g: { tokenizer: Record<string, unknown[]> }): Set<string> {
  const out = new Set<string>();
  for (const rules of Object.values(g.tokenizer)) {
    for (const r of rules) {
      if (!Array.isArray(r)) continue;
      const action = r[1] as unknown;
      const names = Array.isArray(action) ? action : [action];
      for (const a of names) {
        const t = typeof a === 'string' ? a : (a as { token?: string } | undefined)?.token;
        if (t && !t.startsWith('@')) out.add(t);
      }
    }
  }
  return out;
}

describe("the editor's colours", () => {
  it("read the service's legend", () => {
    expect(types).toContain('unitOfMeasure');
    expect(modifiers).toEqual(['reading']);
  });
  it('style every semantic token type, and a reading', () => {
    for (const t of types) expect(tokenStyles[t], t).toBeDefined();
    for (const m of modifiers) expect(tokenStyles[`variable.${m}`], m).toBeDefined();
    expect(tokenStyles['variable.reading']?.style).toBe('underline');
  });
  it('style every token either grammar gives', () => {
    for (const t of [...tokensOf(grammar as never), ...tokensOf(expressionGrammar as never)]) {
      expect(tokenStyles[t] ?? (t === 'string' ? tokenStyles.string : undefined), t).toBeDefined();
    }
  });
  it('are drawn plain but a header, `in` and a family bold, a constant and a comment italic, a reading underlined', () => {
    // The design's (docs/ui-design.md, "The editor's colours").
    const styled = Object.fromEntries(
      Object.entries(tokenStyles)
        .filter(([, s]) => s.style)
        .map(([k, s]) => [k, s.style]),
    );
    expect(styled).toEqual({
      comment: 'italic',
      namespace: 'bold',
      keyword: 'bold',
      constant: 'italic',
      family: 'bold',
      'variable.reading': 'underline',
    });
  });
  it('are only design tokens, every one a code token', () => {
    for (const [k, s] of Object.entries(tokenStyles)) expect(codeTokens, k).toContain(s.color);
  });
  it('are a theme made of the tokens alone, nothing inherited, brackets grey', () => {
    const t = Object.fromEntries(
      codeTokens.map((c, i) => [c, `#${(i * 0x0f0f0f + 0x101010).toString(16).slice(-6)}`]),
    ) as Record<CodeToken, string>;
    const th = themeFrom(t, false);
    expect(th.inherit).toBe(false);
    expect(th.base).toBe('vs');
    expect(themeFrom(t, true).base).toBe('vs-dark');
    const values = new Set(Object.values(t));
    for (const [k, v] of Object.entries(th.colors)) expect(values.has(v), k).toBe(true);
    for (const r of th.rules) {
      expect(r.foreground, r.token).toMatch(/^[0-9a-f]{6}$/);
      expect(values.has(`#${r.foreground ?? ''}`), r.token).toBe(true);
    }
    for (let i = 1; i <= 6; i++) expect(th.colors[`editorBracketHighlight.foreground${i}`]).toBe(t['--text-2']);
    const num = th.rules.find((r) => r.token === 'number');
    expect(num?.foreground).toBe(t['--code-number'].slice(1));
    expect(th.rules.find((r) => r.token === 'comment')?.fontStyle).toBe('italic');
    // Text with no token of its own: the text's colour on the editor's ground.
    expect(th.rules[0]).toEqual({ token: '', foreground: t['--text'].slice(1), background: t['--bg'].slice(1) });
  });
});

describe('the grammar', () => {
  // Run by Monaco's own lexer, as the editor runs it: a line at a time, each
  // starting in the state the one before ended in. Its services are wanted
  // only for embedded languages and the theme, which neither grammar has.
  const config = { getValue: () => 20000, onDidChangeConfiguration: () => ({ dispose() {} }) };
  const lexer = (id: string, g: languages.IMonarchLanguage) =>
    new MonarchTokenizer(null, null, id, compile(id, g), config);
  const lines = (name: string) => readFileSync(join(__dirname, 'fixtures', name), 'utf8').split(/\r?\n/);
  // Each line, its state as it begins and its tokens, `·` a token with no
  // colour of its own.
  function shown(t: MonarchTokenizer, text: string[]): string {
    let state = t.getInitialState();
    const out: string[] = [];
    for (const line of text) {
      const r = t.tokenize(line, true, state);
      const toks = r.tokens.map(
        (k, i) => `${k.type || '·'}‹${line.slice(k.offset, r.tokens[i + 1]?.offset ?? line.length)}›`,
      );
      out.push(`${state.stack.state.padEnd(12)}| ${line}`, `${''.padEnd(12)}| ${toks.join(' ')}`);
      state = r.endState;
    }
    return out.join('\n') + '\n';
  }

  // The corpus uses every rule; tokens.txt was read through, line by line.
  it('colours a corpus of every rule as Monaco does, held whole', async () => {
    const text = [
      '# test/fixtures/grammar.toml by the flowsheet grammar',
      shown(lexer(languageId, grammar), lines('grammar.toml')),
      '# test/fixtures/expressions.txt by the expression grammar',
      shown(lexer(expressionLanguageId, expressionGrammar), lines('expressions.txt')),
    ].join('\n');
    await expect(text).toMatchFileSnapshot('fixtures/tokens.txt');
  });

  // Every golden flowsheet and kinetics file: each line begins at the top
  // level but inside a multi-line array or string, a header is a header and
  // a key a key, and each file ends where it began. (A value once kept the
  // lexer in it for the rest of the file: a `$` rule Monarch never tries.)
  it('reads every line of every golden file from the top level', () => {
    const t = lexer(languageId, grammar);
    let count = 0;
    for (const dir of ['testdata/flowsheets', 'testdata/kinetics']) {
      for (const f of readdirSync(join(root, dir)).filter((n) => n.endsWith('.toml'))) {
        let state = t.getInitialState();
        for (const line of readFileSync(join(root, dir, f), 'utf8').split(/\r?\n/)) {
          const at = `${dir}/${f}: ${line}`;
          expect(['root', 'array', 'multi', 'multiLiteral'], at).toContain(state.stack.state);
          const r = t.tokenize(line, true, state);
          const first = r.tokens.find((k) => k.type !== '');
          if (state.stack.state === 'root' && /^\s*\[/.test(line)) expect(first?.type, at).toBe('namespace');
          if (state.stack.state === 'root' && /^\s*[^\s#[][^=]*=/.test(line)) expect(first?.type, at).toBe('property');
          state = r.endState;
          count++;
        }
        expect(state.stack.state, `${dir}/${f} ends`).toBe('root');
      }
    }
    expect(count).toBeGreaterThan(1000);
    // Thousands of lines through Monaco's lexer: 0.7 s alone, past Vitest's
    // 5 s default when every file runs at once on a loaded machine.
  }, 30_000);
});

describe("the editor's languages", () => {
  it('are two, each named', () => {
    expect(languageId).toBe('reflux');
    expect(expressionLanguageId).toBe('reflux-expression');
  });
  it('comment with #, match and close brackets, and a quote outside a string', () => {
    const pairs = [
      ['[', ']'],
      ['{', '}'],
      ['(', ')'],
    ];
    expect(languageConfiguration.comments).toEqual({ lineComment: '#' });
    expect(languageConfiguration.brackets).toEqual(pairs);
    expect(languageConfiguration.autoClosingPairs).toEqual([
      ...pairs.map(([open, close]) => ({ open, close })),
      { open: '"', close: '"', notIn: ['string'] },
    ]);
    expect(languageConfiguration.surroundingPairs).toEqual([
      { open: '"', close: '"' },
      { open: '[', close: ']' },
      { open: '(', close: ')' },
    ]);
    // A rate: brackets and parentheses, no strings or comments.
    expect(expressionConfiguration.brackets).toEqual([
      ['(', ')'],
      ['[', ']'],
    ]);
    expect(expressionConfiguration.autoClosingPairs).toEqual([
      { open: '(', close: ')' },
      { open: '[', close: ']' },
    ]);
    expect(expressionConfiguration.comments).toBeUndefined();
  });
  it("take a key, a name or a number as one word, a unit's parts apart", () => {
    const words = (s: string) => s.match(new RegExp(languageConfiguration.wordPattern?.source ?? '', 'g'));
    expect(words('mole_fractions = "K_CO-2 * p[H2O] in kJ/mol"')).toEqual([
      'mole_fractions',
      'K_CO-2',
      'p',
      'H2O',
      'in',
      'kJ',
      'mol',
    ]);
    expect(words('1.5e-3 + 12.25 - 6E+23 - 2e5x')).toEqual(['1.5e-3', '12.25', '6E+23', '2e5', 'x']);
  });
});

describe('positions between LSP and Monaco', () => {
  it('count from 1 in Monaco, from 0 in LSP, and go back', () => {
    const r = { start: { line: 0, character: 0 }, end: { line: 3, character: 7 } };
    expect(toMonacoRange(r)).toEqual({ startLineNumber: 1, startColumn: 1, endLineNumber: 4, endColumn: 8 });
    expect(fromMonacoPosition({ lineNumber: 4, column: 8 })).toEqual(r.end);
  });
  it("take a diagnostic's severity, an error when it has none", () => {
    expect([1, 2, 3, 4, undefined, 9].map(markerSeverity)).toEqual([8, 4, 2, 1, 8, 8]);
  });
  it('take each completion kind the service sends, text for any other', () => {
    expect([3, 6, 10, 11, 12, 14, 18, 20, 21].map(completionKind)).toEqual([1, 4, 9, 12, 13, 17, 21, 16, 14]);
    expect(completionKind(undefined)).toBe(18);
    expect(completionKind(99)).toBe(18);
  });
});
