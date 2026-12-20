import { describe, expect, it } from 'vitest';
import { Rpc, RpcError, requestCancelled, serviceStopped } from '../src/lib/rpc';

const make = () => {
  const sent: Record<string, unknown>[] = [];
  const rpc = new Rpc((l) => sent.push(JSON.parse(l) as Record<string, unknown>));
  return { rpc, sent };
};

describe('JSON-RPC', () => {
  it('numbers its requests and gives each its own answer, in any order', async () => {
    const { rpc, sent } = make();
    const a = rpc.request<number>('a', { x: 1 });
    const b = rpc.request<number>('b', null);
    expect(sent).toEqual([
      { jsonrpc: '2.0', id: 1, method: 'a', params: { x: 1 } },
      { jsonrpc: '2.0', id: 2, method: 'b', params: null },
    ]);
    expect(rpc.inFlight).toBe(2);
    rpc.receive('{"jsonrpc":"2.0","id":2,"result":20}');
    rpc.receive('{"jsonrpc":"2.0","id":1,"result":10}');
    expect([await a.result, await b.result]).toEqual([10, 20]);
    expect(rpc.inFlight).toBe(0);
  });
  it('fails a request with its error, code, message and data', async () => {
    const { rpc } = make();
    const a = rpc.request('solve', {});
    rpc.receive(
      `{"jsonrpc":"2.0","id":1,"error":{"code":${requestCancelled},"message":"cancelled, after 2 passes","data":{"report":{}}}}`,
    );
    const e = await a.result.catch((x: unknown) => x);
    expect(e).toBeInstanceOf(RpcError);
    expect((e as RpcError).code).toBe(requestCancelled);
    expect((e as RpcError).message).toBe('cancelled, after 2 passes');
    expect((e as RpcError).data).toEqual({ report: {} });
  });
  it("hands a request's progress to it, and notifications to their handlers", () => {
    const { rpc } = make();
    const seen: unknown[] = [];
    rpc.request('solve', {}, (p) => seen.push(p.kind));
    rpc.on('textDocument/publishDiagnostics', (p) => seen.push(p));
    rpc.receive('{"jsonrpc":"2.0","method":"reflux/progress","params":{"id":1,"kind":"pass"}}');
    rpc.receive('{"jsonrpc":"2.0","method":"reflux/progress","params":{"id":9,"kind":"lost"}}');
    rpc.receive('{"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"u"}}');
    rpc.receive('{"jsonrpc":"2.0","method":"window/unknown","params":{}}');
    expect(seen).toEqual(['pass', { uri: 'u' }]);
  });
  it('cancels only what still waits', () => {
    const { rpc, sent } = make();
    rpc.request('solve', {});
    rpc.cancel(1);
    rpc.cancel(7);
    expect(sent.slice(1)).toEqual([{ jsonrpc: '2.0', method: '$/cancelRequest', params: { id: 1 } }]);
  });
  it('says what a bad line was, and goes on', () => {
    const { rpc } = make();
    const bad: string[] = [];
    rpc.onBadLine = (_l, why) => bad.push(why);
    rpc.receive('not json');
    rpc.receive('{"id":1,"result":2}');
    rpc.receive('{"jsonrpc":"2.0","params":{}}');
    rpc.receive('');
    rpc.receive('   ');
    rpc.receive('{"jsonrpc":"2.0","id":99,"result":1}');
    expect(bad.length).toBe(3);
    expect(bad[1]).toBe('not a JSON-RPC 2.0 message');
    expect(bad[2]).toBe('no method');
  });
  it("refuses the service's requests, so it isn't left waiting", () => {
    const { rpc, sent } = make();
    rpc.receive('{"jsonrpc":"2.0","id":"s1","method":"workspace/configuration","params":{}}');
    expect(sent).toEqual([
      { jsonrpc: '2.0', id: 's1', error: { code: -32601, message: 'no method workspace/configuration' } },
    ]);
  });
  it('fails everything waiting when the service goes', async () => {
    const { rpc } = make();
    const a = rpc.request('a', null);
    const b = rpc.request('b', null);
    rpc.fail('The service stopped (exit 1)');
    for (const p of [a, b]) {
      const e = (await p.result.catch((x: unknown) => x)) as RpcError;
      expect(e.code).toBe(serviceStopped);
      expect(e.message).toBe('The service stopped (exit 1)');
    }
    expect(rpc.inFlight).toBe(0);
  });
  it('has the error codes docs/service.md gives', () => {
    expect(requestCancelled).toBe(-32800);
    expect(serviceStopped).toBe(-32099);
  });
  it('says why a line is no message: not JSON, null, another version', () => {
    const { rpc } = make();
    const bad: string[] = [];
    rpc.onBadLine = (_l, why) => bad.push(why);
    rpc.receive('{oops');
    rpc.receive('null');
    rpc.receive('5');
    rpc.receive('{"jsonrpc":"1.0","id":1,"result":2}');
    expect(bad[0]).toMatch(/JSON/);
    expect(bad[0], "the parser's own reason").not.toBe('not a JSON-RPC 2.0 message');
    expect(bad.slice(1)).toEqual([
      'not a JSON-RPC 2.0 message',
      'not a JSON-RPC 2.0 message',
      'not a JSON-RPC 2.0 message',
    ]);
  });
  it('takes progress for a request that asked for none', async () => {
    const { rpc, sent } = make();
    const r = rpc.request('reflux/solve', {});
    expect(() =>
      rpc.receive(JSON.stringify({ jsonrpc: '2.0', method: 'reflux/progress', params: { id: r.id, kind: 'pass' } })),
    ).not.toThrow();
    rpc.receive(JSON.stringify({ jsonrpc: '2.0', id: sent[0]?.id, result: 1 }));
    expect(await r.result).toBe(1);
  });
});
