// Monaco (D7, step 8): one model a document, living as long as it's open, so
// one undo history holds the text's typing and the basis editors' edits
// alike; the language from src/lib/code.ts; and the service's tokens,
// markers, hovers, completions, definitions and references. Nothing outside
// src/editor/ imports Monaco: the App talks to it through EditorHost.

import './features';
import * as monaco from 'monaco-editor/editor/editor.api';
import EditorWorker from 'monaco-editor/editor/editor.worker?worker';
import {
  codeTokens,
  completionKind,
  expressionConfiguration,
  expressionGrammar,
  expressionLanguageId,
  fromMonacoPosition,
  grammar,
  languageConfiguration,
  languageId,
  markerSeverity,
  themeFrom,
  toMonacoRange,
  type CodeToken,
} from '../lib/code';
import { hexColour, minimalEdit } from '../lib/edits';
import type { Diagnostic, Position, Range } from '../lib/lsp';
import type { EditorHost, EditorView, HostApp } from '../lib/host';
import { groundOf } from '../lib/settings';
import { nameOf } from '../lib/uri';

(self as unknown as { MonacoEnvironment: monaco.Environment }).MonacoEnvironment = {
  getWorker: () => new EditorWorker(),
};

interface Location {
  uri: string;
  range: Range;
}

/** The tokens' colours as the page has them now. */
function colours(): Record<CodeToken, string> {
  const css = getComputedStyle(document.documentElement);
  const out = {} as Record<CodeToken, string>;
  for (const t of codeTokens) out[t] = hexColour(css.getPropertyValue(t)) ?? '#ff00ff';
  return out;
}

export function createHost(app: HostApp): EditorHost {
  const models = new Map<string, monaco.editor.ITextModel>();
  const uriOf = new WeakMap<monaco.editor.ITextModel, string>();
  /** How many models there have been: each one's address has its number, so none is had twice. */
  let made = 0;
  const tokensChanged = new monaco.Emitter<void>();

  monaco.languages.register({ id: languageId, extensions: ['.toml'], aliases: ['reflux flowsheet'] });
  monaco.languages.setMonarchTokensProvider(languageId, grammar);
  monaco.languages.setLanguageConfiguration(languageId, languageConfiguration);
  monaco.languages.register({ id: expressionLanguageId });
  monaco.languages.setMonarchTokensProvider(expressionLanguageId, expressionGrammar);
  monaco.languages.setLanguageConfiguration(expressionLanguageId, expressionConfiguration);

  const theme = () => {
    const dark = groundOf(document.documentElement.dataset.theme) === 'dark';
    monaco.editor.defineTheme('reflux', themeFrom(colours(), dark));
    monaco.editor.setTheme('reflux');
  };
  theme();
  new MutationObserver(theme).observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
  // Monaco measures its font once; the bundled one may load after.
  void document.fonts.ready.then(() => monaco.editor.remeasureFonts());

  const ask = async <T>(
    method: string,
    model: monaco.editor.ITextModel,
    extra: Record<string, unknown> = {},
  ): Promise<T | null> => {
    const uri = uriOf.get(model);
    if (!uri) return null;
    try {
      return await app.request<T>(method, { textDocument: { uri }, ...extra });
    } catch {
      return null; // a stopped service is said elsewhere
    }
  };
  const at = (p: monaco.Position) => ({ position: fromMonacoPosition(p) });

  monaco.languages.registerDocumentSemanticTokensProvider(languageId, {
    onDidChange: tokensChanged.event,
    getLegend: () => app.legend(),
    provideDocumentSemanticTokens: async (model) => {
      const version = model.getVersionId();
      const r = await ask<{ data: number[] }>('textDocument/semanticTokens/full', model);
      // Tokens for another text than this would colour the wrong bytes.
      if (!r || model.isDisposed() || model.getVersionId() !== version) return null;
      return { data: new Uint32Array(r.data) };
    },
    releaseDocumentSemanticTokens: () => {},
  });

  monaco.languages.registerHoverProvider(languageId, {
    provideHover: async (model, p) => {
      const r = await ask<{ contents: { kind: string; value: string }; range?: Range } | null>(
        'textDocument/hover',
        model,
        at(p),
      );
      if (!r) return null;
      return {
        contents: [{ value: r.contents.value, isTrusted: false, supportHtml: false }],
        ...(r.range ? { range: toMonacoRange(r.range) } : {}),
      };
    },
  });

  monaco.languages.registerCompletionItemProvider(languageId, {
    triggerCharacters: ['"', ' ', '.', '['],
    provideCompletionItems: async (model, p) => {
      const r = await ask<{ isIncomplete: boolean; items: { label: string; kind?: number; detail?: string }[] } | null>(
        'textDocument/completion',
        model,
        at(p),
      );
      // Its document closed while the service answered (moved to a new window, say).
      if (model.isDisposed()) return { suggestions: [] };
      const w = model.getWordUntilPosition(p);
      const range = new monaco.Range(p.lineNumber, w.startColumn, p.lineNumber, w.endColumn);
      return {
        incomplete: r?.isIncomplete ?? false,
        suggestions: (r?.items ?? []).map((it) => ({
          label: it.label,
          kind: completionKind(it.kind),
          insertText: it.label,
          range,
          ...(it.detail ? { detail: it.detail } : {}),
        })),
      };
    },
  });

  const location = (l: Location): monaco.languages.Location => ({
    uri: models.get(l.uri)?.uri ?? monaco.Uri.parse(l.uri),
    range: toMonacoRange(l.range),
  });
  monaco.languages.registerDefinitionProvider(languageId, {
    provideDefinition: async (model, p) => {
      const r = await ask<Location | Location[] | null>('textDocument/definition', model, at(p));
      if (!r) return null;
      return (Array.isArray(r) ? r : [r]).map(location);
    },
  });
  monaco.languages.registerReferenceProvider(languageId, {
    provideReferences: async (model, p, context) => {
      const r = await ask<Location[] | null>('textDocument/references', model, {
        ...at(p),
        context: { includeDeclaration: context.includeDeclaration },
      });
      return (r ?? []).map(location);
    },
  });
  // A definition in another document: the App opens it.
  monaco.editor.registerEditorOpener({
    openCodeEditor: (_source, resource, selection) => {
      let uri: string | undefined;
      for (const [u, m] of models) if (m.uri.toString() === resource.toString()) uri = u;
      uri ??= resource.toString(true);
      const s = selection && 'startLineNumber' in selection ? selection : null;
      app.open(uri, s ? { line: s.startLineNumber - 1, character: s.startColumn - 1 } : { line: 0, character: 0 });
      return true;
    },
  });

  const model = (uri: string): monaco.editor.ITextModel | undefined => {
    const m = models.get(uri);
    return m && !m.isDisposed() ? m : undefined;
  };

  /** A model's text made `text`, by the least that differs, one step to undo. */
  const step = (m: monaco.editor.ITextModel, text: string, cursor?: Position) => {
    const r = minimalEdit(m.getValue(), text);
    if (!r) return;
    const a = m.getPositionAt(r.start);
    const b = m.getPositionAt(r.end);
    m.pushStackElement();
    m.pushEditOperations(
      [],
      [
        {
          range: new monaco.Range(a.lineNumber, a.column, b.lineNumber, b.column),
          text: r.text,
          forceMoveMarkers: true,
        },
      ],
      () => {
        if (!cursor) return null;
        return [new monaco.Selection(cursor.line + 1, cursor.character + 1, cursor.line + 1, cursor.character + 1)];
      },
    );
    m.pushStackElement();
  };

  const host: EditorHost = {
    opened(uri, text, before = []) {
      if (model(uri)) return;
      // Monaco's URI rewrites a file URI (its drive letter, its colon), so
      // the model's is its own, and the map knows ours. It keeps it when it's
      // saved under another name. It ends in the file's name: Monaco heads the
      // problem F8 opens with it.
      const m = monaco.editor.createModel(
        before[0] ?? text,
        languageId,
        monaco.Uri.from({ scheme: 'reflux', path: `/${made++}/${encodeURIComponent(uri)}/${nameOf(uri)}` }),
      );
      m.updateOptions({ tabSize: 4, insertSpaces: true, trimAutoWhitespace: true });
      models.set(uri, m);
      uriOf.set(m, uri);
      // The service has heard of these already.
      for (const t of [...before.slice(1), text]) step(m, t);
      // Typing, undo and the basis editors' edits alike: the service hears. By
      // the name it has now: it may have been saved under another since.
      m.onDidChangeContent((e) =>
        app.edited(
          uriOf.get(m) ?? uri,
          m.getValue(),
          e.changes.map((c) => ({
            range: {
              start: { line: c.range.startLineNumber - 1, character: c.range.startColumn - 1 },
              end: { line: c.range.endLineNumber - 1, character: c.range.endColumn - 1 },
            },
            offset: c.rangeOffset,
            length: c.rangeLength,
            text: c.text,
          })),
        ),
      );
    },
    closed(uri) {
      model(uri)?.dispose();
      models.delete(uri);
    },
    renamed(from, to) {
      const m = models.get(from);
      if (!m) return;
      models.delete(from);
      models.set(to, m);
      uriOf.set(m, to);
    },
    text(uri) {
      return model(uri)?.getValue() ?? null;
    },
    replace(uri, text, cursor) {
      const m = model(uri);
      if (!m) return false;
      step(m, text, cursor);
      return true;
    },
    undo(uri) {
      const m = model(uri);
      if (!m || !m.canUndo()) return false;
      void m.undo();
      return true;
    },
    redo(uri) {
      const m = model(uri);
      if (!m || !m.canRedo()) return false;
      void m.redo();
      return true;
    },
    markers(uri, diagnostics) {
      const m = model(uri);
      if (!m) return;
      monaco.editor.setModelMarkers(
        m,
        'reflux',
        diagnostics.map((d: Diagnostic) => ({
          ...toMonacoRange(d.range),
          severity: markerSeverity(d.severity),
          message: d.message,
          ...(d.code ? { code: d.code } : {}),
          source: d.source ?? 'reflux',
        })),
      );
      // The service has the text these markers are for: its tokens too.
      tokensChanged.fire();
    },
    restarted() {
      tokensChanged.fire();
    },
    snippet(el, text, events) {
      const m = monaco.editor.createModel(text, expressionLanguageId);
      let last = text;
      const ed = monaco.editor.create(el, {
        model: m,
        theme: 'reflux',
        automaticLayout: true,
        ariaLabel: events.label,
        fontFamily: getComputedStyle(document.documentElement).getPropertyValue('--font-mono').trim() || 'monospace',
        fontSize: 13,
        lineHeight: 20,
        wordWrap: 'on',
        lineNumbers: 'off',
        glyphMargin: false,
        folding: false,
        lineDecorationsWidth: 4,
        minimap: { enabled: false },
        scrollBeyondLastLine: false,
        renderLineHighlight: 'none',
        overviewRulerLanes: 0,
        scrollbar: { vertical: 'auto', horizontal: 'hidden' },
        fixedOverflowWidgets: true,
      });
      const commit = () => {
        const t = m.getValue();
        if (t !== last) {
          last = t;
          events.commit(t);
        }
      };
      ed.addCommand(monaco.KeyMod.CtrlCmd | monaco.KeyCode.Enter, commit);
      ed.onDidBlurEditorText(commit);
      return {
        set(t: string) {
          if (t === m.getValue()) return;
          last = t;
          m.setValue(t);
        },
        dispose() {
          ed.dispose();
          m.dispose();
        },
      };
    },
    mount(el, uri, moved) {
      const m = model(uri);
      if (!m) throw new Error(`${uri} has no model`);
      const ed = monaco.editor.create(el, {
        model: m,
        theme: 'reflux',
        automaticLayout: true,
        fontFamily: getComputedStyle(document.documentElement).getPropertyValue('--font-mono').trim() || 'monospace',
        fontSize: 13,
        lineHeight: 20,
        fontLigatures: false,
        minimap: { enabled: false },
        scrollBeyondLastLine: false,
        renderLineHighlight: 'line',
        'semanticHighlighting.enabled': true,
        stickyScroll: { enabled: true, maxLineCount: 1 },
        quickSuggestions: { strings: true, other: true, comments: false },
        suggestOnTriggerCharacters: true,
        wordBasedSuggestions: 'off',
        hover: { delay: 400 },
        fixedOverflowWidgets: true,
        padding: { top: 4 },
        // Always shown, as a desktop application's are: not faded out a
        // moment after a scroll (and so the same in every screenshot).
        scrollbar: { vertical: 'visible', horizontal: 'auto', useShadows: false },
        guides: { indentation: false },
        renderWhitespace: 'none',
        occurrencesHighlight: 'singleFile',
        contextmenu: true,
        unicodeHighlight: { ambiguousCharacters: false },
        bracketPairColorization: { enabled: false },
      });
      // The tree follows the user's caret, not a place shown from the tree
      // (a group's row would give way to its first child's).
      let revealing = false;
      ed.onDidChangeCursorPosition((e) => {
        // An edit made elsewhere (the diagram, a form) carries the caret along
        // with the text: nobody moved it, and it chooses nothing.
        if (!revealing && (ed.hasWidgetFocus() || e.source === 'mouse')) moved(e.position.lineNumber - 1);
      });
      const view: EditorView = {
        reveal(p: Position) {
          const pos = { lineNumber: p.line + 1, column: p.character + 1 };
          revealing = true;
          try {
            ed.setPosition(pos);
          } finally {
            revealing = false;
          }
          ed.revealPositionInCenterIfOutsideViewport(pos);
          ed.focus();
        },
        focus: () => ed.focus(),
        label: (text) => ed.updateOptions({ ariaLabel: text }),
        position: () => {
          const p = ed.getPosition();
          return p ? fromMonacoPosition(p) : null;
        },
        dispose: () => ed.dispose(),
      };
      return view;
    },
  };
  return host;
}
