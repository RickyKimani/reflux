import { describe, expect, it } from 'vitest';
import { RpcError, serviceStopped } from '../src/lib/rpc';
import { crashLimit, Service, type Opened, type ServiceState } from '../src/lib/service';
import type { ServiceHandlers, Shell } from '../src/shell';

/** A shell whose service answers in process, as `reflux serve` would. */
class FakeShell {
  started = 0;
  heard: Record<string, unknown>[][] = [];
  h: ServiceHandlers | undefined;
  handlers: ServiceHandlers[] = [];
  hang = false;
  /** Ignores a kill too, as a process that never says it ended. */
  deaf = false;
  /** Answers initialize a tick late, so the start can be caught midway. */
  slow = false;
  /** Leaves serverInfo out of its answer. */
  anonymous = false;
  /** The next starts throw. */
  refuse = 0;
  kills = 0;
  async startService(h: ServiceHandlers) {
    if (this.refuse > 0 && this.started > 0) {
      this.refuse--;
      throw new Error('no such file: reflux');
    }
    this.started++;
    this.handlers.push(h);
    this.h = h;
    const mine: Record<string, unknown>[] = [];
    this.heard.push(mine);
    const n = this.started;
    return {
      write: async (line: string) => {
        if (this.started !== n) return;
        const m = JSON.parse(line) as { id?: number; method: string; params: unknown };
        mine.push(m);
        // An anonymous service gives no version, no token legend and no unit choices.
        const info = this.anonymous
          ? { capabilities: {} }
          : {
              capabilities: {
                semanticTokensProvider: { legend: { tokenTypes: ['unitOfMeasure'], tokenModifiers: ['reading'] } },
              },
              serverInfo: { name: 'reflux', version: '0.10.0' },
              reflux: { units: {}, unitChoices: { temperature: ['K', 'R'] } },
            };
        const answer = () => h.line(JSON.stringify({ jsonrpc: '2.0', id: m.id, result: info }));
        if (m.method === 'initialize') {
          if (this.slow) setTimeout(answer, 5);
          else answer();
        } else if (m.method === 'shutdown') h.line(JSON.stringify({ jsonrpc: '2.0', id: m.id, result: null }));
        // A process ends a moment after it's told to, not at once.
        else if (m.method === 'stopped')
          h.line(
            JSON.stringify({ jsonrpc: '2.0', id: m.id, error: { code: -32800, message: 'cancelled', data: m.params } }),
          );
        else if (m.method === 'exit') {
          if (!this.hang) setTimeout(() => h.exit(0), 1);
        } else if (m.method === 'echo') h.line(JSON.stringify({ jsonrpc: '2.0', id: m.id, result: m.params }));
      },
      kill: async () => {
        this.kills++;
        if (!this.deaf) queueMicrotask(() => h.exit(1));
      },
    };
  }
  /** The process dies by itself, as a panic would. */
  crash(stderr = 'V panic: index out of range', code: number | null = 1) {
    this.h?.stderr(stderr);
    this.h?.exit(code);
  }
}

const flush = () => new Promise((r) => setTimeout(r, 0));

function make(opened: Opened[] = []) {
  const shell = new FakeShell();
  const states: ServiceState[] = [];
  const whys: string[] = [];
  const messages: string[] = [];
  const diagnostics: unknown[] = [];
  // A clock like Date.now's, far from 0, so a sum of times can't pass for a difference.
  let t = 1_800_000_000_000;
  const svc = new Service(
    shell as unknown as Shell,
    'SI',
    () => opened,
    {
      state: (s, why) => {
        states.push(s);
        whys.push(why);
      },
      message: (sev, text) => messages.push(`${sev}: ${text}`),
      diagnostics: (p) => diagnostics.push(p),
    },
    () => t,
  );
  svc.grace = 20;
  return { shell, svc, states, whys, messages, diagnostics, advance: (ms: number) => (t += ms) };
}

describe('the service', () => {
  it('starts once, initialised in the unit set, the open documents sent', async () => {
    const { shell, svc, states, whys } = make([{ uri: 'file:///a', text: 'x', version: 3 }]);
    await Promise.all([svc.start(), svc.start()]);
    expect(shell.started).toBe(1);
    const h = shell.heard[0] ?? [];
    expect(h.map((m) => m.method)).toEqual(['initialize', 'initialized', 'textDocument/didOpen']);
    expect((h[0]?.params as { initializationOptions: unknown }).initializationOptions).toEqual({ units: 'SI' });
    expect((h[2]?.params as { textDocument: unknown }).textDocument).toEqual({
      uri: 'file:///a',
      languageId: 'toml',
      version: 3,
      text: 'x',
    });
    expect(states).toEqual(['starting', 'ready']);
    expect(whys).toEqual(['', '']);
    expect(svc.version).toBe('0.10.0');
    expect(svc.legend).toEqual({ tokenTypes: ['unitOfMeasure'], tokenModifiers: ['reading'] });
    expect(svc.unitChoices).toEqual({ temperature: ['K', 'R'] });
    expect((h[0]?.params as { capabilities: unknown }).capabilities).toEqual({
      general: { positionEncodings: ['utf-16'] },
    });
  });
  it("has a run's messages in the units shown, one that was stopped's too", async () => {
    const { svc } = make();
    const run = () => ({ report: { reason: 'at 300 K' }, said: { 'at 300 K': 'at 26.85 degC' } });
    const shown = { reason: 'at 26.85 degC' };
    expect((await svc.request<{ report: unknown }>('echo', run()).result).report).toEqual(shown);
    const e: unknown = await svc.request('stopped', run()).result.catch((e: unknown) => e);
    expect(e).toBeInstanceOf(RpcError);
    expect((e as RpcError).data).toMatchObject({ report: shown });
  });
  it("is stopped, with no version, until started; a version it doesn't give is none", async () => {
    const { shell, svc } = make();
    expect(svc.state).toBe('stopped');
    expect(svc.version).toBe('');
    expect(svc.legend).toEqual({ tokenTypes: [], tokenModifiers: [] });
    shell.anonymous = true;
    await svc.start();
    expect(svc.version).toBe('');
    expect(svc.legend).toEqual({ tokenTypes: [], tokenModifiers: [] });
    expect(svc.unitChoices).toEqual({});
  });
  it('passes on diagnostics, says log messages by their type, and a line that is no message', async () => {
    const { shell, svc, messages, diagnostics } = make();
    await svc.start();
    const say = (m: unknown) => shell.h?.line(JSON.stringify({ jsonrpc: '2.0', ...(m as object) }));
    say({ method: 'textDocument/publishDiagnostics', params: { uri: 'file:///a', diagnostics: [] } });
    for (const type of [1, 2, 3, 4]) say({ method: 'window/logMessage', params: { type, message: `m${type}` } });
    shell.h?.line('panic: not json at all');
    shell.h?.line(`[${'x'.repeat(200)}`);
    expect(diagnostics).toEqual([{ uri: 'file:///a', diagnostics: [] }]);
    expect(messages.slice(0, 4)).toEqual(['error: m1', 'warning: m2', 'info: m3', 'info: m4']);
    expect(messages[4]).toMatch(
      /^warning: The service wrote a line that isn't a message \(.+\): panic: not json at all$/,
    );
    expect(messages[5]).toMatch(new RegExp(`: \\[x{119}$`));
  });
  it('answers requests, starting first if need be', async () => {
    const { svc } = make();
    expect(await svc.request('echo', { a: 1 }).result).toEqual({ a: 1 });
  });
  it('drops notifications until it is ready: the open text goes with didOpen then', async () => {
    const { shell, svc } = make();
    svc.notify('textDocument/didChange', {});
    await svc.start();
    expect(shell.heard[0]?.some((m) => m.method === 'textDocument/didChange')).toBe(false);
    svc.notify('textDocument/didChange', {});
    expect(shell.heard[0]?.at(-1)?.method).toBe('textDocument/didChange');
  });
  it('says a crash, fails what waited, and starts again with the open text (criterion 9)', async () => {
    const opened = [{ uri: 'file:///a', text: 'unsaved text', version: 7 }];
    const { shell, svc, states, messages } = make(opened);
    await svc.start();
    const waiting = svc.request('never', null);
    await flush();
    shell.crash();
    const e = (await waiting.result.catch((x: unknown) => x)) as RpcError;
    expect(e.code).toBe(serviceStopped);
    expect(e.message).toBe('The service stopped (exit 1): V panic: index out of range');
    expect(messages).toEqual([
      'error: The service stopped (exit 1): V panic: index out of range. A new one was started, and your text is kept.',
    ]);
    await svc.start();
    expect(shell.started).toBe(2);
    expect(states).toEqual(['starting', 'ready', 'restarting', 'starting', 'ready']);
    const again = shell.heard[1]?.find((m) => m.method === 'textDocument/didOpen');
    expect((again?.params as { textDocument: { text: string } }).textDocument.text).toBe('unsaved text');
  });
  it('says an exit with no code, and only the last three lines of what it wrote', async () => {
    const { shell, svc, messages } = make();
    await svc.start();
    shell.crash('one\n  two\nthree\nfour\n', null);
    expect(messages).toEqual([
      'error: The service stopped: two three four. A new one was started, and your text is kept.',
    ]);
    await svc.start();
    shell.crash('');
    expect(messages[1]).toBe('error: The service stopped (exit 1). A new one was started, and your text is kept.');
  });
  it('keeps the last 4000 characters it wrote to stderr', async () => {
    const { shell, svc, messages } = make();
    await svc.start();
    shell.h?.stderr('x'.repeat(5000));
    shell.crash('y');
    expect(messages[0]).toBe(
      `error: The service stopped (exit 1): ${'x'.repeat(3999)}y. A new one was started, and your text is kept.`,
    );
  });
  /** Crashes it, then waits for it to start again by itself, if it does. */
  async function crashAndWait(shell: FakeShell, states: ServiceState[]) {
    const before = shell.started;
    shell.crash('');
    for (let i = 0; i < 20 && shell.started === before && states.at(-1) !== 'stopped'; i++) await flush();
    await flush();
  }
  it(`stops starting again after ${crashLimit + 1} crashes in 30 s, and starts over when asked`, async () => {
    const { shell, svc, states, whys, messages, advance } = make();
    await svc.start();
    for (let i = 0; i < crashLimit; i++) {
      await crashAndWait(shell, states);
      expect(states.at(-1)).toBe('ready');
      advance(10_000); // the fourth comes 30 s after the first: still inside
    }
    expect(shell.started).toBe(crashLimit + 1);
    await crashAndWait(shell, states);
    expect(states.at(-1)).toBe('stopped');
    expect(whys.at(-1)).toBe('The service stopped (exit 1)');
    expect(messages.at(-1)).toBe(
      "error: The service stopped (exit 1). It stopped 4 times in 30 s, so it isn't started again: Run › Restart the service. Your text is kept.",
    );
    expect(shell.started).toBe(crashLimit + 1);
    await svc.restart();
    expect(states.at(-1)).toBe('ready');
  });
  it('forgets crashes more than 30 s old', async () => {
    const { shell, svc, states, advance } = make();
    await svc.start();
    for (let i = 0; i < crashLimit + 3; i++) {
      await crashAndWait(shell, states);
      expect(states.at(-1), `crash ${i + 1}`).toBe('ready');
      advance(10_001);
    }
    expect(shell.started).toBe(crashLimit + 4);
  });
  it('says so when it cannot start again', async () => {
    const { shell, svc, messages } = make();
    await svc.start();
    shell.refuse = 1;
    shell.crash('');
    for (let i = 0; i < 5; i++) await flush();
    expect(messages.at(-1)).toBe("error: The service didn't start again: Error: no such file: reflux");
  });
  it('hears nothing more from a process it has replaced', async () => {
    const { shell, svc, messages, states } = make();
    await svc.start();
    const old = shell.handlers[0];
    await svc.restart();
    old?.exit(1);
    await flush();
    expect(messages).toEqual([]);
    expect(states.at(-1)).toBe('ready');
  });
  it('kill ends the process as a crash would, and it starts again; with none, it does nothing', async () => {
    const { shell, svc, states } = make();
    await svc.kill();
    expect(shell.kills).toBe(0);
    await svc.start();
    await svc.kill();
    for (let i = 0; i < 5; i++) await flush();
    expect(shell.started).toBe(2);
    expect(states.at(-1)).toBe('ready');
  });
  it('stops by shutdown and exit, saying nothing of it, killing nothing, and not waiting', async () => {
    const { shell, svc, states, whys, messages } = make();
    svc.grace = 1000;
    await svc.start();
    const t0 = Date.now();
    await svc.stop();
    expect(Date.now() - t0).toBeLessThan(500);
    expect(shell.heard[0]?.slice(-2).map((m) => m.method)).toEqual(['shutdown', 'exit']);
    expect(states.at(-1)).toBe('stopped');
    expect(whys.at(-1)).toBe('');
    expect(messages).toEqual([]);
    expect(shell.kills).toBe(0);
    await svc.stop(); // a second stop: nothing to stop
    expect(shell.kills).toBe(0);
  });
  it("kills one that won't go, and can start again after", async () => {
    const { shell, svc, states } = make();
    await svc.start();
    shell.hang = true;
    await svc.stop();
    expect(shell.kills).toBe(1);
    expect(states.at(-1)).toBe('stopped');
    shell.hang = false;
    await svc.start();
    expect(shell.started).toBe(2);
  });
  it('forgets one that never says it ended, what waited failing', async () => {
    const { shell, svc, states, whys } = make();
    await svc.start();
    const waiting = svc.request('never', null);
    await flush();
    shell.hang = true;
    shell.deaf = true;
    await svc.stop();
    expect(shell.kills).toBe(1);
    expect(states.at(-1)).toBe('stopped');
    expect(whys.at(-1)).toBe('');
    expect(((await waiting.result.catch((x: unknown) => x)) as Error).message).toBe('The service was stopped');
    shell.hang = shell.deaf = false;
    await svc.start();
    expect(shell.started).toBe(2);
    expect(states.at(-1)).toBe('ready');
  });
  it('a stop asked while it starts lets the start finish, then stops it', async () => {
    const { shell, svc, states } = make();
    shell.slow = true;
    void svc.start();
    await svc.stop();
    expect(states).toEqual(['starting', 'ready', 'stopped']);
    expect(shell.heard[0]?.map((m) => m.method)).toEqual(['initialize', 'initialized', 'shutdown', 'exit']);
  });
  it('a unit set chosen while it starts is the one the next service gets', async () => {
    const { shell, svc } = make();
    shell.slow = true;
    void svc.start();
    await svc.setUnits('field');
    expect(shell.started).toBe(2);
    expect((shell.heard[1]?.[0]?.params as { initializationOptions: unknown }).initializationOptions).toEqual({
      units: 'field',
    });
  });
  it('sends no notification while it starts', async () => {
    const { shell, svc } = make();
    shell.slow = true;
    const started = svc.start();
    await flush();
    expect(shell.heard[0]?.map((m) => m.method)).toEqual(['initialize']);
    svc.notify('textDocument/didChange', {});
    await started;
    expect(shell.heard[0]?.map((m) => m.method)).toEqual(['initialize', 'initialized']);
  });
  it('starts again in another unit set, and not for the same one', async () => {
    const { shell, svc } = make();
    await svc.start();
    await svc.setUnits('SI');
    expect(shell.started).toBe(1);
    await svc.setUnits('engineering');
    expect(shell.started).toBe(2);
    expect((shell.heard[1]?.[0]?.params as { initializationOptions: unknown }).initializationOptions).toEqual({
      units: 'engineering',
    });
  });
  it('sends what is asked during a restart to the new service, not the one going', async () => {
    const { shell, svc } = make();
    await svc.start();
    const restart = svc.setUnits('field');
    const r = svc.request('echo', 'mine');
    await restart;
    expect(await r.result).toBe('mine');
    expect(shell.heard[0]?.some((m) => m.method === 'echo')).toBe(false);
    expect(shell.heard[1]?.some((m) => m.method === 'echo')).toBe(true);
  });
  it('says it is restarting as a restart begins, not stopped, and stopped after a stop', async () => {
    const { svc, states, whys } = make();
    await svc.start();
    const r = svc.restart();
    expect(svc.state).toBe('restarting');
    await r;
    expect(states).toEqual(['starting', 'ready', 'restarting', 'starting', 'ready']);
    expect(whys, 'a restart asked for has no reason to give').toEqual(['', '', '', '', '']);
    await svc.stop();
    expect(states.at(-1)).toBe('stopped');
  });
  it('cancels a request once sent, by its id; one not cancelled is never', async () => {
    const { shell, svc } = make();
    await svc.start();
    const ok = svc.request('echo', 1);
    expect(await ok.result).toBe(1);
    const r = svc.request('slow', null);
    expect(r.id).toBe(-1);
    await flush();
    expect(r.id).toBeGreaterThanOrEqual(0);
    r.cancel();
    const h = shell.heard[0] ?? [];
    const cancels = h.filter((m) => m.method === '$/cancelRequest');
    expect(cancels.map((m) => m.params)).toEqual([{ id: r.id }]);
    expect(h.find((m) => m.method === 'slow')?.id).toBe(r.id);
  });
  it('cancels a request asked to stop before it was sent', async () => {
    const { shell, svc } = make();
    const r = svc.request('slow', null);
    r.cancel();
    await svc.start();
    await flush();
    const h = shell.heard[0] ?? [];
    const slow = h.find((m) => m.method === 'slow');
    expect(h.find((m) => m.method === '$/cancelRequest')?.params).toEqual({ id: slow?.id });
  });
});
