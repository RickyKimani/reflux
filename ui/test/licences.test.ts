import { describe, expect, it } from 'vitest';
import { packageOf } from '../tools/bundled.ts';
import { notices, satisfied, type Package } from '../tools/licences.ts';

const mit = 'MIT License\n\nPermission is hereby granted, free of charge, to any person';
const pkg = (name: string, licence: string, ...texts: string[]): Package => ({
  name,
  licence,
  url: `https://example.org/${name}`,
  texts,
});

describe('which package a bundled file is of', () => {
  it('is the folder below the last node_modules, scope and all', () => {
    const store = 'C:/ui/node_modules/.pnpm/@scope+a@1.0.0/node_modules/@scope/a';
    expect(packageOf(`${store}/dist/index.js`)).toBe(store);
    expect(packageOf('C:\\ui\\node_modules\\d3-path\\src\\path.js')).toBe('C:/ui/node_modules/d3-path');
    expect(packageOf('\0/ui/node_modules/svelte/internal.js')).toBe('/ui/node_modules/svelte');
  });
  it('is none for our own', () => {
    expect(packageOf('C:/ui/src/main.ts')).toBeNull();
    expect(packageOf('\0vite/preload-helper.js')).toBeNull();
  });
});

describe('the licences agreed', () => {
  it('takes either side of an OR, the first that will do', () => {
    expect(satisfied('MIT OR Apache-2.0')).toEqual(['MIT']);
    expect(satisfied('GPL-3.0-or-later OR EPL-2.0')).toEqual(['EPL-2.0']);
    expect(satisfied('MIT/Apache-2.0')).toEqual(['MIT']);
  });
  it('takes both sides of an AND, which binds tighter', () => {
    expect(satisfied('(MIT OR Apache-2.0) AND Unicode-3.0')).toEqual(['MIT', 'Unicode-3.0']);
    expect(satisfied('GPL-3.0-only OR ISC AND MIT')).toEqual(['ISC', 'MIT']);
    expect(satisfied('MIT AND GPL-3.0-only')).toBeNull();
    expect(satisfied('GPL-3.0-only AND MIT')).toBeNull();
  });
  it('knows an exception from the licence without it', () => {
    expect(satisfied('Apache-2.0 WITH LLVM-exception')).toEqual(['Apache-2.0 WITH LLVM-exception']);
    expect(satisfied('Apache-2.0 WITH Other-exception')).toBeNull();
    expect(satisfied('GPL-2.0-only WITH Classpath-exception-2.0 OR MIT')).toEqual(['MIT']);
  });
  it('is none for what it has never heard of, or nothing', () => {
    expect(satisfied('SEE LICENSE IN LICENSE.md')).toBeNull();
    expect(satisfied('')).toBeNull();
  });
});

describe('the file', () => {
  const file = notices(
    '1.2.3',
    `${mit}\r\n`,
    'What reflux is built with\r\n',
    [pkg('b 1', 'MIT', mit), pkg('a 1', 'ISC', 'ISC words')],
    [pkg('c 1', 'MIT')],
  );
  it('lists each package by name, with its licence and where it is from', () => {
    expect(file).toContain("Licences for reflux 1.2.3's installers");
    expect(file).toContain('in the window\n  a 1  [ISC]\n      https://example.org/a 1\n  b 1  [MIT]');
    expect(file).toContain('Linux or both)\n  c 1  [MIT]');
  });
  it('has one text once, under everyone who ships it, whatever its line ends', () => {
    expect(file.split('Permission is hereby granted').length).toBe(2);
    expect(file).toContain(`${'='.repeat(78)}\nreflux 1.2.3\nb 1\n${'='.repeat(78)}\n\n${mit}\n`);
    expect(file).not.toContain('\r');
  });
  it('says which ship no text, and ends with what reflux is built with', () => {
    expect(file).toContain('whose text is below under other packages\n  c 1 (MIT)\n');
    expect(file.endsWith('\nWhat reflux is built with\n')).toBe(true);
  });
  it('leaves that list out when every package ships its own', () => {
    expect(notices('1', mit, '', [pkg('b 1', 'MIT', mit)], [])).not.toContain('ship no licence file');
  });
  it('is laid out so, every byte of it below the introduction', () => {
    const rule = '='.repeat(78);
    const whole = notices(
      '1',
      '\uFEFFMIT one\r\nMIT two\r\n\r\n',
      'built one\r\nbuilt two\r\n',
      [pkg('c 1', 'ISC', 'ISC words'), pkg('a 1', 'MIT', mit), pkg('b 1', 'MIT')],
      [pkg('f 1', 'MIT', 'MIT one\nMIT two', 'F words'), pkg('d 1', 'MIT'), pkg('e 1', 'MIT', mit, 'E words')],
    );
    const row = (name: string, licence = 'MIT') => `  ${name}  [${licence}]\n      https://example.org/${name}\n`;
    expect(whole.slice(whole.indexOf('JavaScript libraries'))).toBe(
      `JavaScript libraries and fonts, in the window\n${row('a 1')}${row('b 1')}${row('c 1', 'ISC')}\n` +
        `Rust libraries, in the window's program (for Windows, Linux or both)\n${row('d 1')}${row('e 1')}${row('f 1')}\n` +
        'Packages that ship no licence file of their own; each names the licence shown\n' +
        'in the lists above, whose text is below under other packages\n  b 1 (MIT)\n  d 1 (MIT)\n\n' +
        `${rule}\nreflux 1\nf 1\n${rule}\n\nMIT one\nMIT two\n\n` +
        `${rule}\na 1\ne 1\n${rule}\n\n${mit}\n\n` +
        `${rule}\nc 1\n${rule}\n\nISC words\n\n` +
        `${rule}\ne 1\n${rule}\n\nE words\n\n` +
        `${rule}\nf 1\n${rule}\n\nF words\n\n` +
        `${rule}\nbuilt one\nbuilt two\n`,
    );
    const none = notices('1', mit, 'built', [pkg('b 1', 'MIT', mit)], [pkg('c 1', 'MIT', mit)]);
    expect(none).toContain(`${row('c 1')}\n${rule}\nreflux 1\nb 1\nc 1\n`);
  });
  it.each([
    ['0BSD', 'Permission to use, copy, modify, and/or distribute this software'],
    ['BSD-2-Clause', 'Redistribution and use in source and binary forms, with or without'],
    ['BSD-3-Clause', 'Neither the name of the author nor the names of its contributors'],
    ['BSD-3-Clause', 'The names of its contributors may not be used to endorse'],
    ['BSD-3-Clause', 'the name of the author may be used'],
    ['ISC', 'Permission to use, copy, modify, and distribute this software'],
    ['ISC', 'Permission to use, copy, modify, and/or distribute this software'],
    ['OFL-1.1', 'SIL Open Font License Version 1.1'],
    ['Zlib', "This software is provided 'as-is', without any"],
  ])('knows the text of %s by its words: %s', (licence, words) => {
    expect(() => notices('1', words, '', [pkg('x 1', licence)], [])).not.toThrow();
    expect(() => notices('1', 'other words', '', [pkg('x 1', licence)], [])).toThrow(`x 1 ships no text of ${licence}`);
  });
  it('is refused, naming every package at fault, when a licence is not agreed or has no text', () => {
    const bad = () =>
      notices('1', mit, '', [pkg('x 1', 'GPL-3.0-only', 'GPL')], [pkg('y 2', 'MPL-2.0'), pkg('z 3', '')]);
    expect(bad).toThrow(/x 1 is under GPL-3\.0-only/);
    expect(bad).toThrow(/y 2 ships no text of MPL-2\.0/);
    expect(bad).toThrow(/z 3 is under no licence it names/);
    expect(bad).toThrow(/^these can't go into the installers as they are:(\n {2}[xyz] \d .*){3}$/);
  });
});
