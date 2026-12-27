// The shell: the one module that talks to Tauri (D2, criterion 10). It starts
// the service and carries its lines, opens and saves files, asks a question,
// names the window and opens another. Everything else in the application asks
// this module, so it runs in a browser too, where tools/bridge.mjs stands in for
// Tauri: it starts `reflux serve` and reads and writes files for the tests.
// Moving to vulpi is this module and the packaging.

import { save, type Files } from './lib/save.ts';

/** What the service's process says: a line of stdout, stderr's text, its exit. */
export interface ServiceHandlers {
  line(text: string): void;
  stderr(text: string): void;
  exit(code: number | null): void;
}

/** A running `reflux serve`. */
export interface ServiceProcess {
  write(line: string): Promise<void>;
  kill(): Promise<void>;
}

/** The answer to a question with three buttons. */
export type Answer = 'yes' | 'no' | 'cancel';

/** What a save dialog saves: its filter. */
export type SaveKind = 'flowsheet' | 'csv' | 'svg' | 'png';

export interface Shell {
  readonly kind: 'tauri' | 'browser';
  startService(handlers: ServiceHandlers): Promise<ServiceProcess>;
  /** A flowsheet to open, or null if none was chosen. */
  openDialog(): Promise<string | null>;
  /** Where to save, or null if no place was chosen. */
  saveDialog(suggested: string, kind?: SaveKind): Promise<string | null>;
  readText(path: string): Promise<string>;
  /** Saves the file so that a crash can't lose it (lib/save.ts), as writeBytes does. */
  writeText(path: string, text: string): Promise<void>;
  /** A file's bytes: a plot's PNG. */
  writeBytes(path: string, bytes: Uint8Array): Promise<void>;
  /** The file's modification time in ms, or null if it isn't there. */
  modified(path: string): Promise<number | null>;
  ask(message: string, buttons: { yes: string; no: string; cancel: string }): Promise<Answer>;
  setTitle(title: string): Promise<void>;
  /** The title bar, light or dark, or the system's own (null). */
  setWindowTheme(ground: 'light' | 'dark' | null): Promise<void>;
  /** The whole page drawn at `factor` of its size, as a browser's zoom does. */
  setZoom(factor: number): Promise<void>;
  /** A new window of the application, its page's query string `query`. */
  openWindow(query: string): Promise<void>;
  /** A page in the user's own browser: Tauri opens one of reflux's lessons and nothing else (capabilities/default.json). */
  openPage(url: string): Promise<void>;
  /** Before the window closes: `decide` says whether it may (unsaved work).
   *  A browser can only ask its own question, when `unsaved` says so. */
  guardClose(unsaved: () => boolean, decide: () => Promise<boolean>): void;
  closeWindow(): Promise<void>;
}

/** A save's own key, no two alike: another window may be saving the same file. */
const saveKey = (): string =>
  Array.from(crypto.getRandomValues(new Uint8Array(4)), (b) => b.toString(16).padStart(2, '0')).join('');

const tauriPresent = (): boolean => typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;

let made: Shell | undefined;

/** The shell this page runs in: Tauri's, or the browser's over the bridge. */
export async function shell(): Promise<Shell> {
  made ??= tauriPresent() ? await tauriShell() : browserShell();
  return made;
}

async function tauriShell(): Promise<Shell> {
  // Asked for together: nothing is drawn until they've come, and one after
  // another they took 40 ms of the start (M15's step 13).
  const [
    { Command },
    dialog,
    fs,
    { getCurrentWindow },
    { getCurrentWebview },
    { WebviewWindow },
    { resolveResource },
    { invoke },
  ] = await Promise.all([
    import('@tauri-apps/plugin-shell'),
    import('@tauri-apps/plugin-dialog'),
    import('@tauri-apps/plugin-fs'),
    import('@tauri-apps/api/window'),
    import('@tauri-apps/api/webview'),
    import('@tauri-apps/api/webviewWindow'),
    import('@tauri-apps/api/path'),
    import('@tauri-apps/api/core'),
  ]);
  const win = getCurrentWindow();
  const filters = [{ name: 'reflux flowsheet', extensions: ['toml'] }];
  const files: Files = {
    async look(path) {
      // The plugin's refusal is text in the system's language, so whether
      // there's no file, or one that can't be looked at, is asked apart.
      try {
        const s = await fs.lstat(path);
        return { link: s.isSymlink, names: s.nlink, mode: s.mode, uid: s.uid, gid: s.gid };
      } catch (e) {
        if (await fs.exists(path)) throw e;
        return null;
      }
    },
    writable: async (path) => (await fs.open(path, { write: true })).close(),
    create: (path, bytes) => fs.writeFile(path, bytes, { createNew: true }),
    write: (path, bytes) => fs.writeFile(path, bytes),
    // reflux's own, src-tauri/disk.
    flush: (path) => invoke('flush', { path }),
    liken: (spare, path) => invoke('liken', { new: spare, old: path }),
    rename: (from, to) => fs.rename(from, to),
    remove: (path) => fs.remove(path),
  };
  const writeBytes = (path: string, bytes: Uint8Array) => save(files, path, bytes, saveKey());
  return {
    kind: 'tauri',
    async startService(h) {
      // The data root installed beside the application (D16, step 16), named
      // to the service by REFLUX_DATA: the service's own default is the tree
      // it was built in. Windows' long-path prefix taken off, since the
      // service joins paths with /, which such a path can't hold.
      const data = await resolveResource('data').then(
        (p) => p.replace(/^\\\\\?\\/, ''),
        () => null,
      );
      const cmd = Command.sidecar('binaries/reflux', ['serve'], data ? { env: { REFLUX_DATA: data } } : {});
      // The plugin gives stdout a line an event, never a broken one (step 0).
      cmd.stdout.on('data', (line: string) => h.line(line.replace(/\r?\n$/, '')));
      cmd.stderr.on('data', (text: string) => h.stderr(text));
      cmd.on('close', (e: { code: number | null }) => h.exit(e.code));
      cmd.on('error', (e: string) => h.stderr(e));
      const child = await cmd.spawn();
      return {
        write: (line) => child.write(line + '\n'),
        kill: () => child.kill(),
      };
    },
    async openDialog() {
      const p = await dialog.open({ multiple: false, directory: false, filters });
      return typeof p === 'string' ? p : null;
    },
    async saveDialog(suggested, kind = 'flowsheet') {
      const named: Record<SaveKind, string> = { flowsheet: '', csv: 'CSV', svg: 'SVG image', png: 'PNG image' };
      const f = kind === 'flowsheet' ? filters : [{ name: named[kind], extensions: [kind] }];
      return (await dialog.save({ defaultPath: suggested, filters: f })) ?? null;
    },
    readText: (path) => fs.readTextFile(path),
    writeText: (path, text) => writeBytes(path, new TextEncoder().encode(text)),
    writeBytes,
    async modified(path) {
      try {
        return (await fs.stat(path)).mtime?.getTime() ?? null;
      } catch {
        return null;
      }
    },
    async ask(message, b) {
      const r = await dialog.message(message, { title: 'reflux', kind: 'warning', buttons: b });
      return r === b.yes ? 'yes' : r === b.no ? 'no' : 'cancel';
    },
    setTitle: (title) => win.setTitle(title),
    setWindowTheme: (ground) => win.setTheme(ground),
    setZoom: (factor) => getCurrentWebview().setZoom(factor),
    async openWindow(query) {
      const label = `w${Date.now().toString(36)}${Math.floor(Math.random() * 1e6).toString(36)}`;
      // No browser's autofill, as tauri.conf.json says for the first window.
      new WebviewWindow(label, {
        url: `index.html?${query}`,
        title: 'reflux',
        width: 1440,
        height: 900,
        generalAutofillEnabled: false,
      });
    },
    // Loaded when it's first asked for: the start waits for what's above.
    openPage: async (url) => (await import('@tauri-apps/plugin-opener')).openUrl(url),
    guardClose(_unsaved, decide) {
      void win.onCloseRequested(async (event) => {
        if (!(await decide())) event.preventDefault();
      });
    },
    closeWindow: () => win.destroy(),
  };
}

/** The bridge's answers, by request id. */
interface Waiting {
  resolve(v: unknown): void;
  reject(e: Error): void;
}

/** The test harness's answers to dialogs, set by the browser tests, and the zoom, title bar and pages asked for, read by them. */
interface Scripted {
  __refluxDialogs?: (string | null)[];
  __refluxAnswers?: Answer[];
  __refluxZoom?: number;
  __refluxWindowTheme?: 'light' | 'dark' | null;
  /** Set by a test, the pages asked for go here and none is opened; a text is why none can be. */
  __refluxPages?: string[] | string;
}

function browserShell(): Shell {
  const url = `${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/shell`;
  const socket = new WebSocket(url);
  const open = new Promise<void>((resolve, reject) => {
    socket.addEventListener('open', () => resolve(), { once: true });
    socket.addEventListener('error', () => reject(new Error(`no bridge at ${url}`)), { once: true });
  });
  const waiting = new Map<number, Waiting>();
  let next = 0;
  let service: ServiceHandlers | undefined;
  socket.addEventListener('message', (e) => {
    const m = JSON.parse(String(e.data)) as {
      id?: number;
      ok?: unknown;
      error?: string;
      ev?: string;
      text?: string;
      code?: number | null;
    };
    if (m.id !== undefined) {
      const w = waiting.get(m.id);
      waiting.delete(m.id);
      if (m.error !== undefined) w?.reject(new Error(m.error));
      else w?.resolve(m.ok);
    } else if (m.ev === 'line') service?.line(m.text ?? '');
    else if (m.ev === 'stderr') service?.stderr(m.text ?? '');
    else if (m.ev === 'exit') service?.exit(m.code ?? null);
  });
  const call = async (op: string, args: Record<string, unknown> = {}): Promise<unknown> => {
    await open;
    const id = ++next;
    return new Promise((resolve, reject) => {
      waiting.set(id, { resolve, reject });
      socket.send(JSON.stringify({ id, op, ...args }));
    });
  };
  const scripted = window as unknown as Scripted;
  return {
    kind: 'browser',
    async startService(h) {
      service = h;
      await call('spawn');
      return {
        write: async (line) => void (await call('write', { text: line })),
        kill: async () => void (await call('kill')),
      };
    },
    async openDialog() {
      if (scripted.__refluxDialogs?.length) return scripted.__refluxDialogs.shift() ?? null;
      return window.prompt('Open a flowsheet: its path');
    },
    async saveDialog(suggested) {
      if (scripted.__refluxDialogs?.length) return scripted.__refluxDialogs.shift() ?? null;
      return window.prompt('Save as: its path', suggested);
    },
    readText: async (path) => String(await call('read', { path })),
    writeText: async (path, text) => void (await call('writeFile', { path, text })),
    async writeBytes(path, bytes) {
      let bin = '';
      for (const b of bytes) bin += String.fromCharCode(b);
      await call('writeBytes', { path, base64: btoa(bin) });
    },
    modified: async (path) => (await call('modified', { path })) as number | null,
    async ask(message, b) {
      if (scripted.__refluxAnswers?.length) return scripted.__refluxAnswers.shift() ?? 'cancel';
      if (window.confirm(`${message}\n\nOK: ${b.yes}. Cancel: ${b.cancel}.`)) return 'yes';
      return 'cancel';
    },
    setTitle: async (title) => void (document.title = title),
    // A page can't zoom its browser: the tests read what was asked for, and
    // the built application's test (shell.test.ts) sees it done.
    setWindowTheme: async (ground) => void (scripted.__refluxWindowTheme = ground),
    setZoom: async (factor) => void (scripted.__refluxZoom = factor),
    openWindow: async (query) => void window.open(`/?${query}`, '_blank'),
    async openPage(url) {
      const to = scripted.__refluxPages;
      if (typeof to === 'string') throw new Error(to);
      if (to) to.push(url);
      else window.open(url, '_blank', 'noopener');
    },
    guardClose(unsaved) {
      window.addEventListener('beforeunload', (e) => {
        if (unsaved()) e.preventDefault();
      });
    },
    closeWindow: async () => window.close(),
  };
}
