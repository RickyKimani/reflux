// lib/save.ts: whatever moment a save is cut short at, a whole text is left on
// the disk, the old or the new; and what in-place writing kept is kept.

import { chmodSync, existsSync, linkSync, lstatSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { save, spareOf, waits, type Files, type Look } from '../src/lib/save.ts';
import { nodeFiles } from '../tools/files.ts';

const bytes = (s: string) => new TextEncoder().encode(s);
const OLD = 'format = 9\n# the old text\n';
const NEW = 'format = 9\n# the new text, longer than the old\n';
const plain: Look = { link: false, names: null, mode: null, uid: null, gid: null };

/**
 * A disk of names and texts whose every change is one step, a write being two
 * (emptied, filled), cut short after `lives` of them as a crash would: nothing
 * after it happens. `fails` refuses an operation, as the system does.
 */
class Disk implements Files {
  names = new Map<string, string>();
  looks = new Map<string, Look>();
  done: string[] = [];
  lives = Infinity;
  fails: Partial<Record<'writable' | 'create' | 'fill' | 'write' | 'refill' | 'rename' | 'remove', string>> = {};
  private step(what: string, act: () => void) {
    if (this.lives <= 0) throw new Error('dead');
    this.lives--;
    this.done.push(what);
    act();
  }
  private refuse(op: keyof Disk['fails']) {
    const why = this.fails[op];
    if (why && this.lives > 0) throw new Error(why);
  }
  async look(path: string) {
    return this.names.has(path) ? (this.looks.get(path) ?? plain) : null;
  }
  async writable() {
    this.refuse('writable');
  }
  async create(path: string, b: Uint8Array) {
    this.refuse('create');
    if (this.names.has(path)) throw new Error('there already');
    this.step('create', () => this.names.set(path, ''));
    this.refuse('fill');
    this.step('fill', () => this.names.set(path, new TextDecoder().decode(b)));
  }
  async write(path: string, b: Uint8Array) {
    this.refuse('write');
    this.step('empty', () => this.names.set(path, ''));
    this.refuse('refill');
    this.step('refill', () => this.names.set(path, new TextDecoder().decode(b)));
  }
  async rename(from: string, to: string) {
    this.refuse('rename');
    this.step('rename', () => {
      this.names.set(to, this.names.get(from) ?? '');
      this.names.delete(from);
    });
  }
  async remove(path: string) {
    this.refuse('remove');
    this.step('remove', () => this.names.delete(path));
  }
}
const disk = (old: string | null = OLD, look = plain) => {
  const d = new Disk();
  if (old !== null) d.names.set('a.toml', old);
  d.looks.set('a.toml', look);
  return d;
};
let paused: number[] = [];
const pause = async (ms: number) => void paused.push(ms);
beforeEach(() => void (paused = []));
const go = (d: Disk) => save(d, 'a.toml', bytes(NEW), 'k', pause);
const failed = async (p: Promise<void>) => {
  const e: unknown = await p.then(
    () => null,
    (x: unknown) => x,
  );
  expect(e).toBeInstanceOf(Error);
  return e as Error;
};

describe('a save cut short', () => {
  it('leaves the file whole at its own name, wherever it was cut', async () => {
    const whole = disk();
    await go(whole);
    expect(whole.done).toEqual(['create', 'fill', 'rename']);
    for (let lives = 0; lives < 3; lives++) {
      const d = disk();
      d.lives = lives;
      await failed(go(d));
      expect(d.done).toHaveLength(lives);
      expect(d.names.get('a.toml')).toBe(OLD);
    }
  });
  it('leaves the old text or the new whole where it must write in place', async () => {
    const make = () => {
      const d = disk();
      d.fails.rename = 'held open';
      return d;
    };
    const whole = make();
    await go(whole);
    expect(whole.done).toEqual(['create', 'fill', 'empty', 'refill', 'remove']);
    expect([...whole.names]).toEqual([['a.toml', NEW]]);
    for (let lives = 0; lives < 5; lives++) {
      const d = make();
      d.lives = lives;
      await go(d).catch(() => {});
      expect(d.done).toHaveLength(lives);
      expect([OLD, NEW].some((t) => [...d.names.values()].includes(t))).toBe(true);
    }
  });
});

describe('a file held open', () => {
  it('is tried again, a little later each time, and then written in place', async () => {
    const d = disk();
    d.fails.rename = 'held open';
    await go(d);
    expect(paused).toEqual([10, 30, 100, 300]);
    expect(d.done).toContain('refill');
  });
  it('is swapped as soon as it is let go', async () => {
    const d = disk();
    d.fails.rename = 'held open';
    await save(d, 'a.toml', bytes(NEW), 'k', async (ms) => {
      paused.push(ms);
      if (paused.length === 2) d.fails.rename = undefined;
    });
    expect(paused).toEqual(waits.slice(0, 2));
    expect(d.done).toEqual(['create', 'fill', 'rename']);
  });
  it('is given that time by the clock', async () => {
    const d = disk();
    d.fails.rename = 'held open';
    const began = performance.now();
    await save(d, 'a.toml', bytes(NEW), 'k');
    // 440 ms in all; a timer can ring a little early.
    expect(performance.now() - began).toBeGreaterThan(400);
    expect(d.names.get('a.toml')).toBe(NEW);
  });
  it('waits for nothing where nothing holds it', async () => {
    await go(disk());
    expect(paused).toEqual([]);
  });
});

describe('what the new file may not replace', () => {
  const unix: Look = { link: false, names: 1, mode: 0o100644, uid: 1000, gid: 1000 };
  const swapped = async (old: Look, spare: Look) => {
    const d = disk(OLD, old);
    d.looks.set(spareOf('a.toml', 'k'), spare);
    await go(d);
    expect([...d.names]).toEqual([['a.toml', NEW]]);
    return d.done.includes('rename');
  };
  it('is told by what it would lose', async () => {
    expect(await swapped(unix, unix)).toBe(true);
    expect(await swapped({ ...unix, link: true }, unix)).toBe(false);
    expect(await swapped({ ...unix, names: 2 }, unix)).toBe(false);
    expect(await swapped({ ...unix, mode: 0o100600 }, unix)).toBe(false);
    expect(await swapped({ ...unix, uid: 0 }, unix)).toBe(false);
    expect(await swapped({ ...unix, gid: 0 }, unix)).toBe(false);
  });
  it('is written in place when it is gone before the swap', async () => {
    const d = disk();
    const look = d.look.bind(d);
    d.look = (path) => {
      if (path !== 'a.toml') d.names.delete(path);
      return look(path);
    };
    await go(d);
    expect(d.done).toEqual(['create', 'fill', 'empty', 'refill', 'remove']);
    expect([...d.names]).toEqual([['a.toml', NEW]]);
  });
  it("isn't asked of a file that's new", async () => {
    const d = disk(null);
    d.looks.set('a.toml', { ...unix, link: true });
    await go(d);
    expect(d.done).toEqual(['create', 'fill', 'rename']);
  });
});

describe('a save refused', () => {
  it('leaves a read-only file alone, and nothing beside it', async () => {
    const d = disk();
    d.fails.writable = 'read-only';
    expect((await failed(go(d))).message).toBe('read-only');
    expect(d.done).toEqual([]);
  });
  it('leaves the file alone when the disk is full, and nothing beside it', async () => {
    const d = disk();
    d.fails.fill = 'disk full';
    expect((await failed(go(d))).message).toBe('disk full');
    expect([...d.names]).toEqual([['a.toml', OLD]]);
    // Even where the part made can't be taken away again.
    const e = disk();
    e.fails = { fill: 'disk full', remove: 'no' };
    expect((await failed(go(e))).message).toBe('disk full');
    expect(e.names.get('a.toml')).toBe(OLD);
  });
  it('writes in place where the folder takes no new file, as it always did', async () => {
    const d = disk();
    d.fails.create = 'folder read-only';
    await go(d);
    expect(d.done).toEqual(['empty', 'refill']);
    expect([...d.names]).toEqual([['a.toml', NEW]]);
    // Its own refusal is the one said.
    d.fails.write = 'denied';
    expect((await failed(go(d))).message).toBe('denied');
  });
  it('says where the whole text is, when writing in place fails half way', async () => {
    const d = disk();
    d.fails = { rename: 'held open', refill: 'disk full' };
    const e = await failed(go(d));
    expect(e.message).toBe('disk full. What was being saved is whole in a.toml.saving-k');
    expect((e.cause as Error).message).toBe('disk full');
    expect(d.names.get('a.toml.saving-k')).toBe(NEW);
  });
  it('is no failure when only the file beside it stays', async () => {
    const d = disk();
    d.fails = { rename: 'held open', remove: 'no' };
    await go(d);
    expect(d.names.get('a.toml')).toBe(NEW);
  });
});

describe('on a real disk', () => {
  let dir = '';
  let file = '';
  const put = (path = file) => save(nodeFiles, path, bytes(NEW), 'k');
  const ino = (p: string) => statSync(p, { bigint: true }).ino;
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), 'reflux-save-'));
    file = join(dir, 'a.toml');
    writeFileSync(file, OLD);
  });
  afterEach(() => rmSync(dir, { recursive: true, force: true }));

  it('gives the name to another file, whole, and leaves nothing beside it', async () => {
    const before = ino(file);
    await put();
    expect(readFileSync(file, 'utf8')).toBe(NEW);
    expect(ino(file)).not.toBe(before);
    expect(readdirSync(dir)).toEqual(['a.toml']);
    const fresh = join(dir, 'new.toml');
    await put(fresh);
    expect(readFileSync(fresh, 'utf8')).toBe(NEW);
    expect(readdirSync(dir)).toEqual(['a.toml', 'new.toml']);
  });
  it('is never read half made', async () => {
    // Swapped or not saved: writing in place, where a reader can see it
    // empty, is refused here.
    const swaps: Files = { ...nodeFiles, write: () => Promise.reject(new Error('in place')) };
    let reading = true;
    let reads = 0;
    const odd: string[] = [];
    const reader = (async () => {
      while (reading) {
        try {
          const t = readFileSync(file, 'utf8');
          if (t !== OLD && t !== NEW) odd.push(t);
          reads++;
        } catch {
          // Windows can refuse a reader at the very swap: refused, not misled.
        }
        await new Promise((r) => setTimeout(r, 2));
      }
    })();
    let saved = 0;
    for (let i = 0; i < 30; i++) {
      await save(swaps, file, bytes(i % 2 ? OLD : NEW), `k${i}`).then(
        () => saved++,
        () => {},
      );
    }
    reading = false;
    await reader;
    expect(odd).toEqual([]);
    expect(reads).toBeGreaterThan(10);
    expect(saved).toBeGreaterThan(20);
  });
  it('refuses a read-only file and leaves it as it was', async () => {
    chmodSync(file, 0o444);
    // The superuser may write anything: nothing to refuse.
    if (process.getuid?.() !== 0) await failed(put());
    else return;
    expect(readFileSync(file, 'utf8')).toBe(OLD);
    expect(readdirSync(dir)).toEqual(['a.toml']);
    chmodSync(file, 0o644);
  });
  it('keeps a link a link, and a file with two names one file', async () => {
    const link = join(dir, 'link.toml');
    let linked = true;
    try {
      symlinkSync(file, link);
    } catch {
      linked = false; // Windows, without the right to make one.
    }
    if (linked) {
      await put(link);
      expect(lstatSync(link).isSymbolicLink()).toBe(true);
      expect(readFileSync(file, 'utf8')).toBe(NEW);
      writeFileSync(file, OLD);
      rmSync(link);
    }
    if (process.platform !== 'win32') {
      const other = join(dir, 'other.toml');
      linkSync(file, other);
      await put();
      expect(readFileSync(other, 'utf8')).toBe(NEW);
      rmSync(other);
    }
    expect(readdirSync(dir)).toEqual(['a.toml']);
  });
  it.skipIf(process.platform === 'win32')('keeps a file’s permissions', async () => {
    chmodSync(file, 0o600);
    await put();
    expect(statSync(file).mode & 0o777).toBe(0o600);
    expect(readFileSync(file, 'utf8')).toBe(NEW);
  });
  it('refuses to save where there is no folder', async () => {
    const lost = join(dir, 'gone', 'a.toml');
    await failed(put(lost));
    expect(existsSync(lost)).toBe(false);
  });
});
