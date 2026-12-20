// The editor's language (step 8, D11): a Monarch grammar that colours a
// flowsheet's TOML at once, before the service answers, and the theme that
// colours both it and the service's semantic tokens from the design's
// tokens. Pure, so it's tested without Monaco; src/editor/ hands it to
// Monaco.

import type { languages, editor } from 'monaco-editor';
import type { Position, Range } from './lsp';

export const languageId = 'reflux';

/**
 * The grammar. TOML's structure (headers, keys, strings, numbers, comments),
 * and inside a string what reflux's expressions hold that's plain to see:
 * numbers, a bracketed unit, `in` and the unit after it. The service's
 * tokens then say what each name is.
 */
export const grammar: languages.IMonarchLanguage = {
  defaultToken: '',
  tokenPostfix: '',
  tokenizer: {
    root: [
      [/^\s*\[\[[^\]]*\]\]/, 'namespace'],
      [/^\s*\[[^\]]*\]/, 'namespace'],
      { include: '@whitespace' },
      // A key, or a part of a dotted one (`a."b c".d`).
      [/"(?:[^"\\]|\\.)*"(?=\s*[.=])/, 'property'],
      [/'[^']*'(?=\s*[.=])/, 'property'],
      [/[A-Za-z0-9_-]+(?=\s*(?:\.\s*[A-Za-z0-9_"'-][^=]*)?=)/, 'property'],
      [/\./, 'delimiter'],
      [/=/, 'delimiter', '@value'],
    ],
    // A key's value, one token or one string, array or inline table: its
    // last token leaves for the root, so the next line's key is a key.
    // Monarch tries no rule once a line's characters are spent (a `$` rule
    // never matches), so a value can't wait for its line's end to go.
    value: [
      [/[ \t\r]+/, ''],
      [/"""/, { token: 'string', switchTo: '@multi' }],
      [/'''/, { token: 'string', switchTo: '@multiLiteral' }],
      [/"/, { token: 'string', switchTo: '@basic' }],
      [/'/, { token: 'string', switchTo: '@literal' }],
      [/(?:true|false)\b/, 'keyword', '@pop'],
      [/[+-]?(?:inf|nan)\b/, 'number', '@pop'],
      [/\d{4}-\d{2}-\d{2}(?:[T ][\d:.]+(?:Z|[+-]\d{2}:\d{2})?)?/, 'number', '@pop'],
      [/[+-]?(?:0x[0-9A-Fa-f_]+|0o[0-7_]+|0b[01_]+|\d[\d_]*(?:\.[\d_]+)?(?:[eE][+-]?\d+)?)/, 'number', '@pop'],
      [/\[/, { token: 'delimiter.bracket', switchTo: '@array' }],
      [/\{/, { token: 'delimiter.curly', switchTo: '@inline' }],
      [/[^\s#]+/, '', '@pop'],
    ],
    array: [
      { include: '@whitespace' },
      [/\]/, 'delimiter.bracket', '@pop'],
      [/,/, 'delimiter'],
      [/"""/, 'string', '@multi'],
      [/'''/, 'string', '@multiLiteral'],
      [/"/, 'string', '@basic'],
      [/'/, 'string', '@literal'],
      [/\b(?:true|false)\b/, 'keyword'],
      [/[+-]?(?:inf|nan)\b/, 'number'],
      [/[+-]?\d[\d_]*(?:\.[\d_]+)?(?:[eE][+-]?\d+)?/, 'number'],
      [/\[/, 'delimiter.bracket', '@array'],
      [/\{/, 'delimiter.curly', '@inline'],
      [/[^\s#,\]]+/, ''],
    ],
    inline: [
      { include: '@whitespace' },
      [/\}/, 'delimiter.curly', '@pop'],
      [/,/, 'delimiter'],
      [/"(?:[^"\\]|\\.)*"(?=\s*[.=])/, 'property'],
      [/[A-Za-z0-9_-]+(?=\s*(?:\.[^=]*)?=)/, 'property'],
      [/\./, 'delimiter'],
      [/=/, 'delimiter', '@inlineValue'],
    ],
    inlineValue: [
      { include: '@whitespace' },
      [/"/, 'string', '@basic'],
      [/'/, 'string', '@literal'],
      [/\b(?:true|false)\b/, 'keyword'],
      [/[+-]?\d[\d_]*(?:\.[\d_]+)?(?:[eE][+-]?\d+)?/, 'number'],
      [/\[/, 'delimiter.bracket', '@array'],
      [/\{/, 'delimiter.curly', '@inline'],
      [/[,}]/, { token: '@rematch', next: '@pop' }],
      [/[^\s#,}]+/, ''],
    ],
    // A string holds an expression or a quantity: its numbers, a bracketed
    // unit, `in` and what follows it are coloured here; the rest is the
    // service's to say.
    basic: [
      [/\\(?:u[0-9A-Fa-f]{4}|U[0-9A-Fa-f]{8}|.)/, 'string.escape'],
      [/"/, 'string', '@pop'],
      ...expression('string', 'string'),
      [/[A-Za-z_]\w*/, 'string'],
      [/[^"\\\s\w[]+/, 'string'],
      [/./, 'string'],
    ],
    literal: [
      [/'/, 'string', '@pop'],
      ...expression('string', 'string'),
      [/[A-Za-z_]\w*/, 'string'],
      [/[^'\s\w[]+/, 'string'],
      [/./, 'string'],
    ],
    multi: [
      [/"""/, 'string', '@pop'],
      [/\\(?:u[0-9A-Fa-f]{4}|U[0-9A-Fa-f]{8}|.)/, 'string.escape'],
      ...expression('string', 'string'),
      [/[A-Za-z_]\w*/, 'string'],
      [/[^"\\\s\w[]+/, 'string'],
      [/./, 'string'],
    ],
    multiLiteral: [
      [/'''/, 'string', '@pop'],
      ...expression('string', 'string'),
      [/[A-Za-z_]\w*/, 'string'],
      [/[^'\s\w[]+/, 'string'],
      [/./, 'string'],
    ],
    whitespace: [
      [/[ \t\r\n]+/, ''],
      [/#.*$/, 'comment'],
    ],
  },
};

/** An expression alone (a rate typed whole): the rules a string holds. */
export const expressionLanguageId = 'reflux-expression';
export const expressionGrammar: languages.IMonarchLanguage = {
  defaultToken: '',
  tokenPostfix: '',
  tokenizer: {
    root: [
      // A subscript's name: a partial pressure, fugacity, concentration,
      // mole fraction or K, `p[CH4]`; another, a definition's.
      ...expression('', { cases: { '~[pfcy]|Keq': 'variable', '@default': 'definition' } }),
      [/[A-Za-z_][\w]*(?=\s*\()/, 'function'],
      // π isn't a word's character to \b.
      [/(?:R|pi)\b|π/, 'constant'],
      [/[A-Za-z_][\w]*/, 'definition'],
      // A quoted name, `'let down'.T`, is one name.
      [/'[^']*'/, 'definition'],
      [/[-+*/^=<>]/, 'operator'],
      [/[()[\],]/, 'delimiter'],
    ],
  },
};

/**
 * The rules every string shares: numbers, `[unit]`, `in unit`. A name's
 * subscript, `p[CH4]`, is the name's and no unit: `name` is how the name
 * is coloured. A string then takes a word whole, so that `in` is a word of
 * its own (not the end of `main`) and a name's digits (`H2O`) aren't
 * numbers.
 */
function expression(
  plain: string,
  name: string | languages.IExpandedMonarchLanguageAction,
): languages.IMonarchLanguageRule[] {
  return [
    [/\s+/, plain],
    [/([A-Za-z_]\w*)(\[)([^\]"']*)(\])/, [name, plain || 'delimiter', plain, plain || 'delimiter']],
    [/\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?/, 'number'],
    // `(T in degC)`: the keyword, then its unit up to the closing
    // parenthesis, comma or semicolon, a unit's own brackets kept
    // (`in J/(mol*K)`).
    [/(\bin)(\s+)([^()"'\s,;]+(?:\([^()"'\s,;]*\)[^()"'\s,;]*)*)/, ['keyword', plain, 'unitOfMeasure']],
    // `5 [in]`: a unit in brackets, `in` there being inches. No unit holds
    // a bracket, so `[ 5 p[CH4]` is a stray bracket and a name's subscript.
    [/\[[^[\]"']*\]/, 'unitOfMeasure'],
  ];
}

export const languageConfiguration: languages.LanguageConfiguration = {
  comments: { lineComment: '#' },
  brackets: [
    ['[', ']'],
    ['{', '}'],
    ['(', ')'],
  ],
  autoClosingPairs: [
    { open: '[', close: ']' },
    { open: '{', close: '}' },
    { open: '(', close: ')' },
    { open: '"', close: '"', notIn: ['string'] },
  ],
  surroundingPairs: [
    { open: '"', close: '"' },
    { open: '[', close: ']' },
    { open: '(', close: ')' },
  ],
  // A word for completion and double-click: a key, a name, a unit (`kJ/mol`).
  wordPattern: /[A-Za-z_][\w-]*|\d[\d.]*(?:[eE][+-]?\d+)?/,
};

/** A rate typed whole: its brackets matched and closed, no strings. */
export const expressionConfiguration: languages.LanguageConfiguration = {
  brackets: [
    ['(', ')'],
    ['[', ']'],
  ],
  autoClosingPairs: [
    { open: '(', close: ')' },
    { open: '[', close: ']' },
  ],
};

/** Each colour the editor uses, by its design token. */
export const codeTokens = [
  '--bg',
  '--text',
  '--text-2',
  '--text-3',
  '--bg-hover',
  '--bg-chrome',
  '--accent',
  '--accent-bg',
  '--rule',
  '--error',
  '--warn',
  '--code-comment',
  '--code-key',
  '--code-number',
  '--code-unit',
  '--code-name',
] as const;
export type CodeToken = (typeof codeTokens)[number];

/**
 * What each grammar token and each of the service's semantic token types is
 * drawn as: a design token, and a style. The service's legend (docs/service.md)
 * is property, number, unitOfMeasure, keyword, variable, constant, definition,
 * function, family, species, namespace, operator, stream, enumMember, with
 * one modifier, reading.
 */
export const tokenStyles: Record<string, { color: CodeToken; style?: 'bold' | 'italic' | 'underline' }> = {
  comment: { color: '--code-comment', style: 'italic' },
  namespace: { color: '--text', style: 'bold' },
  property: { color: '--code-key' },
  string: { color: '--text' },
  'string.escape': { color: '--code-unit' },
  number: { color: '--code-number' },
  keyword: { color: '--code-unit', style: 'bold' },
  unitOfMeasure: { color: '--code-unit' },
  variable: { color: '--code-name' },
  constant: { color: '--code-name', style: 'italic' },
  definition: { color: '--code-name' },
  function: { color: '--text' },
  family: { color: '--code-name', style: 'bold' },
  species: { color: '--code-name' },
  stream: { color: '--code-name' },
  enumMember: { color: '--code-name' },
  operator: { color: '--text-2' },
  delimiter: { color: '--text-2' },
  'delimiter.bracket': { color: '--text-2' },
  'delimiter.curly': { color: '--text-2' },
  // A name an expression reads, an `in` binding's: underlined.
  'variable.reading': { color: '--code-name', style: 'underline' },
};

/** Monaco wants #rrggbb without the #: each value is hexColour's, #rrggbb. */
const hex = (c: string) => c.replace(/^#/, '');

/** The editor's theme from the tokens' values (each a #rrggbb). */
export function themeFrom(t: Record<CodeToken, string>, dark: boolean): editor.IStandaloneThemeData {
  return {
    base: dark ? 'vs-dark' : 'vs',
    inherit: false,
    rules: [
      { token: '', foreground: hex(t['--text']), background: hex(t['--bg']) },
      ...Object.entries(tokenStyles).map(([token, s]) => ({
        token,
        foreground: hex(t[s.color]),
        ...(s.style ? { fontStyle: s.style } : {}),
      })),
    ],
    colors: {
      'editor.background': t['--bg'],
      'editor.foreground': t['--text'],
      'editorLineNumber.foreground': t['--text-3'],
      'editorLineNumber.activeForeground': t['--text'],
      'editor.lineHighlightBackground': t['--bg-hover'],
      'editor.lineHighlightBorder': t['--bg-hover'],
      'editor.selectionBackground': t['--accent-bg'],
      'editor.inactiveSelectionBackground': t['--accent-bg'],
      'editorCursor.foreground': t['--text'],
      'editorIndentGuide.background1': t['--rule'],
      'editorWhitespace.foreground': t['--rule'],
      'editorError.foreground': t['--error'],
      'editorWarning.foreground': t['--warn'],
      'editorGutter.background': t['--bg'],
      'editorWidget.background': t['--bg-chrome'],
      'editorWidget.border': t['--rule'],
      'editorHoverWidget.background': t['--bg-chrome'],
      'editorHoverWidget.border': t['--rule'],
      'editorSuggestWidget.background': t['--bg-chrome'],
      'editorSuggestWidget.border': t['--rule'],
      'editorSuggestWidget.selectedBackground': t['--accent-bg'],
      'editorSuggestWidget.highlightForeground': t['--accent'],
      'editorSuggestWidget.foreground': t['--text'],
      'editorSuggestWidget.selectedForeground': t['--text'],
      'editorSuggestWidget.focusHighlightForeground': t['--accent'],
      'editorWidget.foreground': t['--text'],
      'editorHoverWidget.foreground': t['--text'],
      'list.hoverBackground': t['--bg-hover'],
      'list.hoverForeground': t['--text'],
      'list.activeSelectionBackground': t['--accent-bg'],
      'list.activeSelectionForeground': t['--text'],
      'list.inactiveSelectionBackground': t['--accent-bg'],
      'list.inactiveSelectionForeground': t['--text'],
      'list.focusBackground': t['--accent-bg'],
      'list.focusForeground': t['--text'],
      'list.highlightForeground': t['--accent'],
      'list.focusHighlightForeground': t['--accent'],
      'list.focusOutline': t['--accent'],
      descriptionForeground: t['--text-2'],
      'textLink.foreground': t['--accent'],
      'textCodeBlock.background': t['--bg'],
      focusBorder: t['--accent'],
      'scrollbarSlider.background': `${t['--rule']}`,
      'scrollbarSlider.hoverBackground': `${t['--text-3']}`,
      'scrollbarSlider.activeBackground': `${t['--text-2']}`,
      'editorOverviewRuler.border': t['--bg'],
      'editorBracketMatch.background': t['--accent-bg'],
      'editorBracketMatch.border': t['--rule'],
      // Brackets are structure: grey, never a rainbow.
      ...Object.fromEntries([1, 2, 3, 4, 5, 6].map((i) => [`editorBracketHighlight.foreground${i}`, t['--text-2']])),
      'editorBracketHighlight.unexpectedBracket.foreground': t['--error'],
    },
  };
}

/** An LSP range as Monaco's: lines and columns from 1. */
export function toMonacoRange(r: Range): {
  startLineNumber: number;
  startColumn: number;
  endLineNumber: number;
  endColumn: number;
} {
  return {
    startLineNumber: r.start.line + 1,
    startColumn: r.start.character + 1,
    endLineNumber: r.end.line + 1,
    endColumn: r.end.character + 1,
  };
}

/** A Monaco position as LSP's. */
export const fromMonacoPosition = (p: { lineNumber: number; column: number }): Position => ({
  line: p.lineNumber - 1,
  character: p.column - 1,
});

/** LSP's diagnostic severity (1 error … 4 hint) as Monaco's MarkerSeverity (8 error, 4 warning, 2 info, 1 hint). */
export const markerSeverity = (s: number | undefined): number => ({ 1: 8, 2: 4, 3: 2, 4: 1 })[s ?? 1] ?? 8;

/**
 * LSP's completion kinds (docs/service.md: 3 function, 6 variable, 10
 * property, 11 unit, 12 value, 14 keyword, 18 reference, 20 enum member, 21
 * constant) as Monaco's CompletionItemKind.
 */
export function completionKind(lsp: number | undefined): number {
  // Monaco's: Method 0, Function 1, Constructor 2, Field 3, Variable 4,
  // Class 5, Struct 6, Interface 7, Module 8, Property 9, Event 10, Operator
  // 11, Unit 12, Value 13, Constant 14, Enum 15, EnumMember 16, Keyword 17,
  // Text 18, Color 19, File 20, Reference 21, …
  const map: Record<number, number> = { 3: 1, 6: 4, 10: 9, 11: 12, 12: 13, 14: 17, 18: 21, 20: 16, 21: 14 };
  return map[lsp ?? 0] ?? 18;
}
