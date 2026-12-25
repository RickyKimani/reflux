<script lang="ts">
  // M14 step 0's pipe probe: drives serve_stub through Tauri's shell plugin
  // and writes what it measured through the stub's `report` method.
  import { onMount } from "svelte";
  import { Command, type Child } from "@tauri-apps/plugin-shell";

  const REPORT = "C:/Users/Ricky/dev/reflux/spike/m14/pipe_report.json";
  let lines: string[] = $state([]);
  function log(s: string) { lines.push(s); }

  type Pending = (msg: any) => void;
  let child: Child;
  let nextId = 1;
  let pending = new Map<number, Pending>();
  let notes: any[] = [];
  let events = 0;
  let badEvents: string[] = [];
  let closed: any = null;

  async function start() {
    closed = null;
    const cmd = Command.sidecar("binaries/serve_stub", [], { env: { SERVE_STUB_REPORT: REPORT } });
    cmd.stdout.on("data", (line: string) => {
      events++;
      let msg: any;
      try { msg = JSON.parse(line); } catch {
        badEvents.push(line.slice(0, 80) + ` (${line.length} chars)`);
        return;
      }
      if (msg.id !== undefined && pending.has(msg.id)) {
        pending.get(msg.id)!(msg);
        pending.delete(msg.id);
      } else notes.push(msg);
    });
    cmd.stderr.on("data", (l: string) => log("stderr: " + l.slice(0, 120)));
    cmd.on("close", (d) => { closed = d; });
    child = await cmd.spawn();
  }

  function call(method: string, params: any = {}): Promise<any> {
    const id = nextId++;
    return new Promise((resolve) => {
      pending.set(id, resolve);
      child.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
    });
  }

  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  const pct = (a: number[], p: number) => [...a].sort((x, y) => x - y)[Math.floor(p * (a.length - 1))];

  onMount(async () => {
    const r: any = {};
    const t0 = performance.now();
    await start();
    r.spawn_ms = performance.now() - t0;

    // 1. latency of a small round trip
    const times: number[] = [];
    for (let k = 0; k < 300; k++) {
      const t = performance.now();
      await call("echo", { k });
      times.push(performance.now() - t);
    }
    r.echo_ms = { median: pct(times, 0.5), p99: pct(times, 0.99), max: Math.max(...times) };

    // 2. big messages, each way: the reformer's report is 182 kB
    for (const n of [182_000, 2_000_000]) {
      let t = performance.now();
      const big = await call("big", { n });
      r[`from_stub_${n}`] = { ms: performance.now() - t, ok: big.result.length === n };
      const s = "y".repeat(n);
      t = performance.now();
      const back = await call("echo", { s });
      r[`to_stub_${n}`] = { ms: performance.now() - t, ok: back.result.s === s };
    }

    // 3. progress from the worker, then cancel after 3 passes
    notes = [];
    const started = await call("work", { passes: 50 });
    const done = new Promise<any>((res) => pending.set(started.id, res));
    while (notes.filter((n) => n.method === "progress").length < 3) await sleep(5);
    const tc = performance.now();
    await call("cancel");
    const end = await done;
    r.cancel = { result: end.result, ms_to_cancelled: performance.now() - tc,
                 progress_seen: notes.filter((n) => n.method === "progress").length };

    // 4. a crash: noticed, and a new service answers
    const tk = performance.now();
    child.write(JSON.stringify({ jsonrpc: "2.0", id: nextId++, method: "crash" }) + "\n");
    while (!closed) await sleep(5);
    r.crash = { close: closed, ms_to_notice: performance.now() - tk };
    pending.clear();
    const tr = performance.now();
    await start();
    const again = await call("echo", { again: true });
    r.restart = { ms: performance.now() - tr, ok: again.result.again === true };

    r.stdout_events = events;
    r.bad_events = badEvents;
    r.user_agent = navigator.userAgent;
    await call("report", r);
    log(JSON.stringify(r, null, 1));
    log("REPORTED");
  });
</script>

<main>
  <h1>pipe probe</h1>
  <pre>{lines.join("\n")}</pre>
</main>
