// The service's lifecycle (D3): one `reflux serve` a window, started through
// the shell, initialised in the session's unit set, and every open document
// sent to it. A crash or exit no one asked for is noticed and said, what was
// waiting fails with why, and a new service is started with the open text sent
// again (criterion 9), unless it keeps crashing.

import type { ServiceProcess, Shell } from '../shell';
import { Rpc, RpcError, serviceStopped, type Pending } from './rpc';
import { inUnits } from './said';

/** A unit set's name: reflux's (SI, engineering, field) or the user's (lib/units.ts). */
export type UnitSet = string;
/** What initialize is sent for the set: reflux's name, or a set of the user's whole. */
export type UnitsOption = string | Record<string, string>;

export type ServiceState = 'starting' | 'ready' | 'restarting' | 'stopped';

/** An open document as the service must hear of it. */
export interface Opened {
  uri: string;
  text: string;
  version: number;
}

export interface ServiceEvents {
  state(s: ServiceState, why: string): void;
  /** Something to tell the user: a crash, a restart, a log message. */
  message(severity: 'error' | 'warning' | 'info', text: string): void;
  diagnostics(params: unknown): void;
}

/** How many crashes in `crashWindow` ms before it stops restarting. */
export const crashLimit = 3;
export const crashWindow = 30_000;

export class Service {
  private rpc: Rpc | undefined;
  private proc: ServiceProcess | undefined;
  private stderr = '';
  private ready: Promise<void> | undefined;
  private stopping = false;
  private gone: (() => void) | undefined;
  /** A restart under way: what's asked meanwhile waits for the new service. */
  private restarting: Promise<void> | undefined;
  private readonly crashes: number[] = [];
  state: ServiceState = 'stopped';
  version = '';
  /** The semantic tokens' legend, as the service said it at its start. */
  legend: { tokenTypes: string[]; tokenModifiers: string[] } = { tokenTypes: [], tokenModifiers: [] };
  /** Each quantity's units a set may take, as the service said them at its start. */
  unitChoices: Record<string, string[]> = {};
  /** How long a stop waits at each stage (answer, exit, kill) before the next, in ms. */
  grace = 2000;

  constructor(
    private readonly shell: Shell,
    private units: UnitsOption,
    private readonly opened: () => Opened[],
    private readonly events: ServiceEvents,
    private readonly now: () => number = Date.now,
  ) {}

  /** Starts it, or waits for the start already begun. */
  start(): Promise<void> {
    this.ready ??= this.begin();
    return this.ready;
  }

  private set(s: ServiceState, why: string): void {
    this.state = s;
    this.events.state(s, why);
  }

  private async begin(): Promise<void> {
    this.set('starting', '');
    this.stopping = false;
    this.stderr = '';
    const rpc = new Rpc((line) => void this.proc?.write(line));
    rpc.onBadLine = (line, why) =>
      this.events.message('warning', `The service wrote a line that isn't a message (${why}): ${line.slice(0, 120)}`);
    rpc.on('textDocument/publishDiagnostics', (p) => this.events.diagnostics(p));
    rpc.on('window/logMessage', (p) => {
      const m = p as { type: number; message: string };
      this.events.message(m.type === 1 ? 'error' : m.type === 2 ? 'warning' : 'info', m.message);
    });
    this.rpc = rpc;
    this.proc = await this.shell.startService({
      line: (l) => rpc.receive(l),
      stderr: (t) => void (this.stderr = (this.stderr + t).slice(-4000)),
      exit: (code) => this.exited(rpc, code),
    });
    const init = rpc.request<{
      serverInfo?: { version?: string };
      capabilities?: { semanticTokensProvider?: { legend?: { tokenTypes: string[]; tokenModifiers: string[] } } };
      reflux?: { unitChoices?: Record<string, string[]> };
    }>('initialize', {
      processId: null,
      capabilities: { general: { positionEncodings: ['utf-16'] } },
      initializationOptions: { units: this.units },
    });
    const r = await init.result;
    this.version = r.serverInfo?.version ?? '';
    this.legend = r.capabilities?.semanticTokensProvider?.legend ?? { tokenTypes: [], tokenModifiers: [] };
    this.unitChoices = r.reflux?.unitChoices ?? {};
    rpc.notify('initialized', {});
    for (const d of this.opened()) {
      rpc.notify('textDocument/didOpen', {
        textDocument: { uri: d.uri, languageId: 'toml', version: d.version, text: d.text },
      });
    }
    this.set('ready', '');
  }

  private exited(rpc: Rpc, code: number | null): void {
    if (rpc !== this.rpc) return; // an old process, already replaced
    const tail = this.stderr.trim().split('\n').slice(-3).join(' ').trim();
    const why = `The service stopped${code === null ? '' : ` (exit ${code})`}${tail ? `: ${tail}` : ''}`;
    rpc.fail(why);
    this.rpc = undefined;
    this.proc = undefined;
    this.ready = undefined;
    this.gone?.();
    this.gone = undefined;
    if (this.stopping) {
      // A restart said so as it began.
      if (!this.restarting) this.set('stopped', '');
      return;
    }
    const t = this.now();
    this.crashes.push(t);
    while (this.crashes.length && t - (this.crashes[0] ?? t) > crashWindow) this.crashes.shift();
    if (this.crashes.length > crashLimit) {
      this.events.message(
        'error',
        `${why}. It stopped ${this.crashes.length} times in ${crashWindow / 1000} s, so it isn't started again: Run › Restart the service. Your text is kept.`,
      );
      this.set('stopped', why);
      return;
    }
    this.events.message('error', `${why}. A new one was started, and your text is kept.`);
    this.set('restarting', why);
    void this.start().catch((e: unknown) =>
      this.events.message('error', `The service didn't start again: ${String(e)}`),
    );
  }

  /** A request, started once the service is ready. A run's messages are in the units shown. */
  request<T>(
    method: string,
    params: unknown,
    progress?: (p: Record<string, unknown>) => void,
  ): Pending<T> & { cancel(): void } {
    let id = -1;
    let cancelled = false;
    let rpc: Rpc | undefined;
    const result = (async () => {
      await this.restarting;
      await this.start();
      if (!this.rpc) throw new RpcError({ code: serviceStopped, message: 'The service is stopped' });
      rpc = this.rpc;
      const p = rpc.request<T>(method, params, progress);
      id = p.id;
      if (cancelled) rpc.cancel(id);
      try {
        return inUnits(await p.result);
      } catch (e) {
        // One stopped has what it had done.
        if (e instanceof RpcError) inUnits(e.data);
        throw e;
      }
    })();
    return {
      get id() {
        return id;
      },
      result,
      cancel: () => {
        cancelled = true;
        if (id >= 0) rpc?.cancel(id);
      },
    };
  }

  notify(method: string, params: unknown): void {
    if (this.state === 'ready') this.rpc?.notify(method, params);
    // Before it's ready, the open documents go with didOpen when it is.
  }

  /** Another unit set: the service is started again in it (it's fixed at initialize). */
  async setUnits(units: UnitsOption): Promise<void> {
    if (JSON.stringify(units) === JSON.stringify(this.units)) return;
    this.units = units;
    await this.restart();
  }

  /** Stops the service and starts a new one, the open text sent again. */
  async restart(): Promise<void> {
    this.crashes.length = 0;
    // Said at once, not when the old process has gone: nothing is asked of a
    // service on its way out, and a second restart isn't begun meanwhile.
    this.set('restarting', '');
    const r = (async () => {
      await this.stop();
      await this.start();
    })();
    this.restarting = r;
    try {
      await r;
    } finally {
      if (this.restarting === r) this.restarting = undefined;
    }
  }

  /** Asks it to finish, and waits for it to go. */
  async stop(): Promise<void> {
    // A start under way is let finish first, so that what it starts is what
    // stops (another unit set chosen while it starts would be lost).
    await this.ready?.catch(() => {});
    const rpc = this.rpc;
    const proc = this.proc;
    if (!rpc || !proc) return;
    this.stopping = true;
    const gone = new Promise<void>((resolve) => (this.gone = resolve));
    try {
      await Promise.race([rpc.request('shutdown', null).result, delay(this.grace)]);
      rpc.notify('exit', null);
    } catch {
      // Gone already.
    }
    await Promise.race([gone, delay(this.grace)]);
    if (this.rpc === rpc) {
      await proc.kill();
      await Promise.race([gone, delay(this.grace)]);
    }
    if (this.rpc === rpc) {
      // It never said it ended: forget it, so a new one can start.
      rpc.fail('The service was stopped');
      this.rpc = undefined;
      this.proc = undefined;
      this.ready = undefined;
      this.gone = undefined;
      this.set('stopped', '');
    }
  }

  /** For the tests of criterion 9: the process killed as a crash would. */
  async kill(): Promise<void> {
    await this.proc?.kill();
  }
}

function delay(ms: number): Promise<void> {
  return new Promise((r) => setTimeout(r, ms));
}
