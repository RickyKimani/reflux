// Monaco's own Monarch compiler and lexer, which code.test.ts runs on the
// grammars in Node: the parts it uses. Monaco ships no types for them.
declare module 'monaco-editor/editor/standalone/common/monarch/monarchCompile.js' {
  import type { languages } from 'monaco-editor';
  export function compile(languageId: string, json: languages.IMonarchLanguage): unknown;
}

declare module 'monaco-editor/editor/standalone/common/monarch/monarchLexer.js' {
  export interface LineState {
    stack: { state: string; depth: number };
  }
  export class MonarchTokenizer {
    constructor(
      languageService: unknown,
      themeService: unknown,
      languageId: string,
      lexer: unknown,
      configuration: unknown,
    );
    getInitialState(): LineState;
    tokenize(
      line: string,
      hasEOL: boolean,
      state: LineState,
    ): { tokens: { offset: number; type: string }[]; endState: LineState };
  }
}
