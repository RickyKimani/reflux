// A file's path and its URI as the service takes them (docs/service.md):
// file:///C:/… on Windows, file:///home/… elsewhere.

export function uriOf(path: string): string {
  const p = path.replace(/\\/g, '/').replace(/^\/+/, '');
  return (
    'file:///' +
    p
      .split('/')
      .map(encodeURIComponent)
      .join('/')
      .replace(/^([A-Za-z])%3A/, '$1:')
  );
}

export function pathOf(uri: string, windows: boolean): string | null {
  if (!uri.startsWith('file:///')) return null;
  const p = decodeURIComponent(uri.slice('file:///'.length));
  return windows ? p.replace(/\//g, '\\') : '/' + p;
}

/** The name a path's file goes by: its last part. */
export function baseName(path: string): string {
  return path.split(/[\\/]/).pop() ?? path;
}

/** The name a document's URI goes by: its file's, or an unsaved one's. */
export function nameOf(uri: string): string {
  return baseName(pathOf(uri, false) ?? uri.replace(/^\w+:/, ''));
}

/** A URI for a document with no file yet. */
export function untitledUri(n: number): string {
  return `untitled:flowsheet-${n}.toml`;
}
