// JSON-RPC 2.0 over lines (D4): requests with their answers, notifications,
// and a request's progress and cancelling (docs/service.md). It knows nothing of
// processes: `send` writes a line, and `receive` is given each line read.

export interface RpcErrorShape {
  code: number;
  message: string;
  data?: unknown;
}

/** An error answer, or the service gone before it answered. */
export class RpcError extends Error {
  readonly code: number;
  readonly data: unknown;
  constructor(e: RpcErrorShape) {
    super(e.message);
    this.code = e.code;
    this.data = e.data;
  }
}

export const requestCancelled = -32800;
/** Not JSON-RPC's: the service stopped before answering. */
export const serviceStopped = -32099;

/** A request in flight: its id, to cancel it, and its answer. */
export interface Pending<T> {
  readonly id: number;
  readonly result: Promise<T>;
}

interface Waiting {
  resolve(v: unknown): void;
  reject(e: RpcError): void;
  progress?: (p: Record<string, unknown>) => void;
}

type Handler = (params: unknown) => void;

export class Rpc {
  private next = 0;
  private readonly waiting = new Map<number, Waiting>();
  private readonly handlers = new Map<string, Handler>();
  /** A line that isn't JSON-RPC, said once each. */
  onBadLine: (line: string, why: string) => void = () => {};

  constructor(private readonly send: (line: string) => void) {}

  /** Calls `fn` with each notification `method`'s params. */
  on(method: string, fn: Handler): void {
    this.handlers.set(method, fn);
  }

  request<T>(method: string, params: unknown, progress?: (p: Record<string, unknown>) => void): Pending<T> {
    const id = ++this.next;
    const result = new Promise<T>((resolve, reject) => {
      this.waiting.set(id, { resolve: resolve as (v: unknown) => void, reject, progress });
    });
    this.send(JSON.stringify({ jsonrpc: '2.0', id, method, params }));
    return { id, result };
  }

  notify(method: string, params: unknown): void {
    this.send(JSON.stringify({ jsonrpc: '2.0', method, params }));
  }

  /** Asks the service to stop request `id`; its answer still comes. */
  cancel(id: number): void {
    if (this.waiting.has(id)) this.notify('$/cancelRequest', { id });
  }

  /** How many requests wait for their answers. */
  get inFlight(): number {
    return this.waiting.size;
  }

  receive(line: string): void {
    if (line.trim() === '') return;
    let m: Record<string, unknown>;
    try {
      m = JSON.parse(line) as Record<string, unknown>;
    } catch (e) {
      this.onBadLine(line, e instanceof Error ? e.message : String(e));
      return;
    }
    // A number, string or list parsed has no jsonrpc either.
    if (m === null || m.jsonrpc !== '2.0') {
      this.onBadLine(line, 'not a JSON-RPC 2.0 message');
      return;
    }
    if ('id' in m && !('method' in m)) {
      const w = this.waiting.get(m.id as number);
      if (!w) return;
      this.waiting.delete(m.id as number);
      if (m.error) w.reject(new RpcError(m.error as RpcErrorShape));
      else w.resolve(m.result);
      return;
    }
    if (typeof m.method !== 'string') {
      this.onBadLine(line, 'no method');
      return;
    }
    if (m.method === 'reflux/progress') {
      const p = m.params as Record<string, unknown>;
      this.waiting.get(p.id as number)?.progress?.(p);
      return;
    }
    if ('id' in m) {
      // The service sends no requests; answer one so it isn't left waiting.
      this.send(
        JSON.stringify({ jsonrpc: '2.0', id: m.id, error: { code: -32601, message: `no method ${m.method}` } }),
      );
      return;
    }
    this.handlers.get(m.method)?.(m.params);
  }

  /** The service is gone: every request still waiting fails with `why`. */
  fail(why: string): void {
    const w = [...this.waiting.values()];
    this.waiting.clear();
    for (const x of w) x.reject(new RpcError({ code: serviceStopped, message: why }));
  }
}
