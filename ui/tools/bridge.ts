// The browser's stand-in for Tauri (criterion 10): a Vite plugin putting a
// WebSocket at /shell on the dev and preview servers. Each page that connects
// gets its own `reflux serve`, its lines carried each way, and reads and writes
// files, only under the bridge's root (the repository, or REFLUX_UI_ROOT), and
// only for a page of the server's own origin. src/shell.ts is its other end.

import { spawn, type ChildProcess } from 'node:child_process';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { readFile, stat } from 'node:fs/promises';
import type { IncomingMessage } from 'node:http';
import type { Duplex } from 'node:stream';
import { dirname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import type { Plugin } from 'vite';
import { WebSocketServer, type WebSocket } from 'ws';
import { save } from '../src/lib/save.ts';
import { nodeFiles } from './files.ts';

const ui = resolve(dirname(fileURLToPath(import.meta.url)), '..');

/** The service the bridge starts: REFLUX_SERVE_EXE, else the sidecar `pnpm sidecar` built. */
export function serviceExe(): string {
  if (process.env.REFLUX_SERVE_EXE) return process.env.REFLUX_SERVE_EXE;
  const host = execFileSync('rustc', ['-vV'], { encoding: 'utf8' })
    .split('\n')
    .find((l) => l.startsWith('host:'))
    ?.slice(5)
    .trim();
  return join(ui, 'src-tauri', 'binaries', `reflux-${host}${process.platform === 'win32' ? '.exe' : ''}`);
}

/**
 * The browser tests' record of what the application sends the service (D19,
 * the parity table through the application: e2e/app.test.ts): each message,
 * when the test has put an array at globalThis.__refluxSent. The config is
 * bundled apart from the test, so a module's own variable wouldn't be shared.
 */
function tap(text: string) {
  const sent = (globalThis as { __refluxSent?: unknown[] }).__refluxSent;
  const i = text.indexOf('{');
  if (!Array.isArray(sent) || i < 0) return;
  try {
    sent.push(JSON.parse(text.slice(i)));
  } catch {
    // Not a whole message: nothing a test asks about.
  }
}

export function bridge(): Plugin {
  const root = resolve(process.env.REFLUX_UI_ROOT ?? join(ui, '..'));
  let exe: string | undefined;
  const wss = new WebSocketServer({ noServer: true });
  const inside = (p: string): string => {
    const r = resolve(p);
    const base = root.endsWith(sep) ? root : root + sep;
    if (!(process.platform === 'win32' ? r.toLowerCase().startsWith(base.toLowerCase()) : r.startsWith(base))) {
      throw new Error(`${p} is outside the bridge's root, ${root}`);
    }
    return r;
  };

  // As the application saves (src/lib/save.ts), on Node's files.
  const write = (path: string | undefined, bytes: Uint8Array) =>
    save(nodeFiles, inside(path ?? ''), bytes, randomUUID().slice(0, 8));

  wss.on('connection', (ws: WebSocket) => {
    let child: ChildProcess | undefined;
    const send = (m: unknown) => {
      if (ws.readyState === ws.OPEN) ws.send(JSON.stringify(m));
    };
    ws.on('message', (raw) => {
      void (async () => {
        const m = JSON.parse(String(raw)) as { id: number; op: string; text?: string; path?: string; base64?: string };
        try {
          let ok: unknown = null;
          switch (m.op) {
            case 'spawn': {
              child?.kill();
              exe ??= serviceExe();
              const c = spawn(exe, ['serve'], { stdio: ['pipe', 'pipe', 'pipe'] });
              child = c;
              let buf = '';
              c.stdout?.setEncoding('utf8');
              // A child's events only while it's the one served: an old one
              // killed as a new one starts (a restart that gave up waiting
              // for it) would otherwise end the new one's session, and each
              // restart that followed killed the one before it.
              const mine = () => child === c;
              c.stdout?.on('data', (d: string) => {
                if (!mine()) return;
                buf += d;
                for (let i = buf.indexOf('\n'); i >= 0; i = buf.indexOf('\n')) {
                  send({ ev: 'line', text: buf.slice(0, i).replace(/\r$/, '') });
                  buf = buf.slice(i + 1);
                }
              });
              c.stderr?.setEncoding('utf8');
              c.stderr?.on('data', (d: string) => mine() && send({ ev: 'stderr', text: d }));
              // A write to a service that has just died fails here, not in Vite.
              c.stdin?.on('error', (e) => send({ ev: 'stderr', text: String(e) }));
              c.on('exit', (code) => {
                if (mine()) send({ ev: 'exit', code });
              });
              c.on('error', (e) => send({ ev: 'stderr', text: String(e) }));
              break;
            }
            case 'write':
              tap(m.text ?? '');
              child?.stdin?.write(`${m.text ?? ''}\n`);
              break;
            case 'kill':
              child?.kill();
              break;
            case 'read':
              ok = await readFile(inside(m.path ?? ''), 'utf8');
              break;
            case 'writeFile':
              await write(m.path, Buffer.from(m.text ?? '', 'utf8'));
              break;
            case 'writeBytes':
              await write(m.path, Buffer.from(m.base64 ?? '', 'base64'));
              break;
            case 'modified':
              try {
                ok = (await stat(inside(m.path ?? ''))).mtimeMs;
              } catch (e) {
                if ((e as NodeJS.ErrnoException).code !== 'ENOENT') throw e;
                ok = null;
              }
              break;
            default:
              throw new Error(`no op ${m.op}`);
          }
          send({ id: m.id, ok });
        } catch (e) {
          send({ id: m.id, error: e instanceof Error ? e.message : String(e) });
        }
      })();
    });
    ws.on('close', () => child?.kill());
  });

  const upgrade = (req: IncomingMessage, socket: Duplex, head: Buffer) => {
    if (req.url !== '/shell') return;
    const origin = req.headers.origin ?? '';
    const host = req.headers.host ?? '';
    if (origin !== `http://${host}` && origin !== `https://${host}`) {
      socket.destroy();
      return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, req));
  };
  return {
    name: 'reflux-bridge',
    configureServer(server) {
      server.httpServer?.on('upgrade', upgrade);
    },
    configurePreviewServer(server) {
      server.httpServer.on('upgrade', upgrade);
    },
  };
}
