// The editor as the App sees it (step 8): Monaco lives in src/editor/, loaded
// after the window is up, and the App holds it through these, so that the
// App and its tests never load Monaco.

import type { TextChange } from './edits';
import type { Diagnostic, Position } from './lsp';

/** What the editor asks of the App. */
export interface HostApp {
  /** A request to the service, its answer or why not. */
  request<T>(method: string, params: Record<string, unknown>): Promise<T>;
  /** The service's semantic-token legend. */
  legend(): { tokenTypes: string[]; tokenModifiers: string[] };
  /** The text changed in the editor (typing, undo, an edit made through it), by these changes. */
  edited(uri: string, text: string, changes: readonly TextChange[]): void;
  /** Show a document at a position: a definition in another file. */
  open(uri: string, at: Position): void;
}

/** One editor on a document's model. */
export interface EditorView {
  reveal(p: Position): void;
  focus(): void;
  /** What a screen reader calls it: the document's name changes as it's saved under another. */
  label(text: string): void;
  position(): Position | null;
  dispose(): void;
}

/** The documents' models, and editors on them. */
export interface EditorHost {
  /**
   * A document opened: its model, holding its undo history while it's open.
   * `before` are the texts it had before this one, oldest first, each a step
   * to undo.
   */
  opened(uri: string, text: string, before?: readonly string[]): void;
  closed(uri: string): void;
  /** Saved under another name: the same model, history and all. */
  renamed(from: string, to: string): void;
  /** The model's text, or null when it has none. */
  text(uri: string): string | null;
  /**
   * The text made `text` as one step to undo, the cursor put at `cursor`
   * if given. False when the document has no model.
   */
  replace(uri: string, text: string, cursor?: Position): boolean;
  undo(uri: string): boolean;
  redo(uri: string): boolean;
  /** The service's diagnostics, as the editor's markers. */
  markers(uri: string, diagnostics: Diagnostic[]): void;
  /** A new service: ask for tokens again. */
  restarted(): void;
  /**
   * A small editor of an expression alone (a rate), with its own model:
   * `commit` is called with its text on Ctrl+Enter and when it loses the
   * focus, if changed.
   */
  snippet(
    el: HTMLElement,
    text: string,
    events: { label: string; commit(text: string): void },
  ): { set(text: string): void; dispose(): void };
  /** An editor in `el` on the document's model; `moved` hears its caret's line. */
  mount(el: HTMLElement, uri: string, moved: (line: number) => void): EditorView;
}
