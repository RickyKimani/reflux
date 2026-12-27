// The application's fonts as Typst reads them. It takes no .woff, so each is
// unpacked to the .ttf inside it, in the temporary folder.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { inflateSync } from 'node:zlib';

const names = [
  'ibm-plex-sans/files/ibm-plex-sans-latin-400-normal',
  'ibm-plex-sans/files/ibm-plex-sans-latin-400-italic',
  'ibm-plex-sans/files/ibm-plex-sans-latin-600-normal',
  'ibm-plex-mono/files/ibm-plex-mono-latin-400-normal',
];

/** A WOFF's tables, inflated, under a plain font's header (W3C's WOFF 1.0). */
function unpack(woff) {
  if (woff.toString('latin1', 0, 4) !== 'wOFF') throw new Error('not a WOFF');
  const count = woff.readUInt16BE(12);
  const head = Buffer.alloc(12 + 16 * count);
  woff.copy(head, 0, 4, 8); // the font's own kind
  head.writeUInt16BE(count, 4);
  const power = Math.floor(Math.log2(count));
  head.writeUInt16BE(16 * 2 ** power, 6);
  head.writeUInt16BE(power, 8);
  head.writeUInt16BE(16 * count - 16 * 2 ** power, 10);
  const parts = [head];
  let at = head.length;
  for (let i = 0; i < count; i++) {
    const e = 44 + 20 * i;
    const [offset, packed, size] = [4, 8, 12].map((k) => woff.readUInt32BE(e + k));
    const raw = woff.subarray(offset, offset + packed);
    const table = packed < size ? inflateSync(raw) : raw;
    woff.copy(head, 12 + 16 * i, e, e + 4); // its tag
    head.writeUInt32BE(woff.readUInt32BE(e + 16), 16 + 16 * i); // its checksum
    head.writeUInt32BE(at, 20 + 16 * i);
    head.writeUInt32BE(size, 24 + 16 * i);
    const padded = Buffer.alloc(Math.ceil(size / 4) * 4);
    table.copy(padded);
    parts.push(padded);
    at += padded.length;
  }
  return Buffer.concat(parts);
}

export function fonts(repo) {
  const to = join(tmpdir(), 'reflux-examples-fonts');
  mkdirSync(to, { recursive: true });
  for (const n of names) {
    const out = join(to, `${n.split('/').at(-1)}.ttf`);
    if (!existsSync(out))
      writeFileSync(out, unpack(readFileSync(join(repo, 'ui', 'node_modules', '@fontsource', `${n}.woff`))));
  }
  return to;
}
