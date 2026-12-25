// The application's version is reflux's (M14's D21): v.mod's, in every
// place the application's build reads one.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { root } from './root';

const ui = join(__dirname, '..');
const read = (path: string) => readFileSync(path, 'utf8');

describe("the application's version", () => {
  it("is v.mod's in package.json, Tauri's config, Cargo.toml and its lock", () => {
    const v = /^\s*version:\s*'([^']+)'/m.exec(read(join(root, 'v.mod')))?.[1];
    expect(v).toMatch(/^\d+\.\d+\.\d+$/);
    expect((JSON.parse(read(join(ui, 'package.json'))) as { version: string }).version).toBe(v);
    expect((JSON.parse(read(join(ui, 'src-tauri', 'tauri.conf.json'))) as { version: string }).version).toBe(v);
    expect(/^\[package\][^[]*?^version = "([^"]+)"/m.exec(read(join(ui, 'src-tauri', 'Cargo.toml')))?.[1]).toBe(v);
    expect(/^name = "reflux-app"\nversion = "([^"]+)"/m.exec(read(join(ui, 'src-tauri', 'Cargo.lock')))?.[1]).toBe(v);
  });
});
