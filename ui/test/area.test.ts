import { describe, expect, it } from 'vitest';
import {
  activate,
  activeTab,
  close,
  closeEvery,
  keyOf,
  maxGroups,
  move,
  newArea,
  open,
  rename,
  split,
  uris,
  type Area,
  type Tab,
} from '../src/lib/area';

const text = (uri: string): Tab => ({ kind: 'text', uri });
const start: Tab = { kind: 'start', uri: null };
const shape = (a: Area) =>
  a.groups.map((g) => g.tabs.map((t, i) => (i === g.active ? `*${keyOf(t)}` : keyOf(t))).join(' '));

describe('documents in tabs', () => {
  it('opens after the active tab, and shows one already open rather than opening it again', () => {
    let a = open(newArea(), start);
    a = open(a, text('x'));
    a = activate(a, 1, 0);
    a = open(a, text('y'));
    expect(shape(a)).toEqual(['start: *text:y text:x']);
    a = open(a, text('x'));
    expect(shape(a)).toEqual(['start: text:y *text:x']);
    expect(activeTab(a)).toEqual(text('x'));
  });
  it("never changes the area it's given", () => {
    const a = open(newArea(), text('x'));
    const before = JSON.stringify(a);
    open(a, text('y'));
    open(a, text('y'), true);
    close(a, 1, 0);
    split(a, 1);
    move(a, 1, 0, 1, 0);
    rename(a, 'x', 'z');
    expect(JSON.stringify(a)).toBe(before);
  });
  it('closes a tab, the next to its right (else left) taking its place', () => {
    let a = [text('a'), text('b'), text('c')].reduce((x, t) => open(x, t), newArea());
    a = activate(a, 1, 1);
    a = close(a, 1, 1);
    expect(shape(a)).toEqual(['text:a *text:c']);
    a = close(a, 1, 1);
    expect(shape(a)).toEqual(['*text:a']);
    a = close(a, 1, 0);
    expect(shape(a)).toEqual(['']);
    expect(activeTab(a)).toBeNull();
    expect(a.groups[0]?.active).toBe(-1);
  });
  it('closing a tab left of the active one keeps the active one', () => {
    let a = [text('a'), text('b'), text('c')].reduce((x, t) => open(x, t), newArea());
    a = close(a, 1, 0);
    expect(shape(a)).toEqual(['text:b *text:c']);
  });
});

describe('groups side by side', () => {
  it('splits a document beside itself, focus following', () => {
    let a = open(newArea(), text('x'));
    a = split(a, 1);
    expect(shape(a)).toEqual(['*text:x', '*text:x']);
    expect(a.focus).toBe(a.groups[1]?.id);
  });
  it('opens beside into the group to the right, making one when there is none', () => {
    let a = open(newArea(), text('x'));
    a = open(a, text('y'), true);
    expect(shape(a)).toEqual(['*text:x', '*text:y']);
    a = activate(a, 1, 0);
    a = open(a, text('z'), true);
    expect(shape(a)).toEqual(['*text:x', 'text:y *text:z']);
  });
  it(`has at most ${maxGroups} groups`, () => {
    let a = open(newArea(), text('x'));
    for (let i = 0; i < 9; i++) a = split(a, a.focus);
    expect(a.groups.length).toBe(maxGroups);
  });
  it('closes a group with its last tab, the focus going to its left', () => {
    let a = open(newArea(), text('x'));
    a = open(a, text('y'), true);
    const right = a.groups[1]?.id ?? 0;
    a = close(a, right, 0);
    expect(shape(a)).toEqual(['*text:x']);
    expect(a.focus).toBe(1);
  });
  it('moves a tab to another group, or within its own', () => {
    let a = [text('a'), text('b')].reduce((x, t) => open(x, t), newArea());
    a = open(a, text('c'), true);
    const right = a.groups[1]?.id ?? 0;
    a = move(a, 1, 0, right, 0);
    expect(shape(a)).toEqual(['*text:b', '*text:a text:c']);
    a = move(a, right, 1, right, 0);
    expect(shape(a)).toEqual(['*text:b', '*text:c text:a']);
    expect(move(a, 1, 5, right)).toBe(a);
    expect(move(a, 1, 0, 99)).toBe(a);
  });
  it('moving a tab to a group showing it already just shows it there', () => {
    let a = open(newArea(), text('x'));
    a = open(a, text('y'));
    a = split(a, 1);
    const right = a.groups[1]?.id ?? 0;
    a = move(a, 1, 0, right);
    expect(shape(a)).toEqual(['*text:y', 'text:y *text:x']);
    a = move(a, 1, 0, right);
    expect(shape(a)).toEqual(['*text:y text:x']);
  });
  it('closes every tab of a document, and lists the documents shown', () => {
    let a = open(open(newArea(), text('x')), text('y'));
    a = split(a, 1);
    expect(uris(a)).toEqual(['x', 'y']);
    a = closeEvery(a, (t) => t.uri === 'y');
    expect(shape(a)).toEqual(['*text:x']);
  });
  it('renames a document in every tab', () => {
    let a = split(open(newArea(), text('untitled:1')), 1);
    a = rename(a, 'untitled:1', 'file:///x');
    expect(uris(a)).toEqual(['file:///x']);
  });
  it('ignores tabs and groups that are not there', () => {
    const a = open(newArea(), text('x'));
    expect(activate(a, 1, 3)).toBe(a);
    expect(activate(a, 7, 0)).toBe(a);
    expect(close(a, 1, 3)).toBe(a);
    expect(split(newArea(), 1)).toEqual(newArea());
  });
  // Three groups, [a b] [c] [d e], built as the user would: open, then split.
  const three = (): Area => {
    let a = open(newArea(), text('a'));
    a = open(a, text('b'));
    a = open(a, text('c'), true);
    a = open(a, text('d'), true);
    return open(a, text('e'));
  };
  it("the focused group's tab is the active one, wherever that group is", () => {
    const a = three();
    expect(shape(a)).toEqual(['text:a *text:b', '*text:c', 'text:d *text:e']);
    expect(activeTab(a)).toEqual(text('e'));
    expect(activeTab(activate(a, 2, 0))).toEqual(text('c'));
    expect(activeTab({ ...a, focus: 99 }), 'a lost focus falls to the first group').toEqual(text('b'));
  });
  it('shows a tab where the focused group has it, though another has it too', () => {
    let a = open(three(), text('a'), true); // a beside [d e]: a fourth group
    expect(shape(a)).toEqual(['text:a *text:b', '*text:c', 'text:d *text:e', '*text:a']);
    expect(a.focus).toBe(4);
    a = open(a, text('a'));
    expect(a.focus).toBe(4);
    expect(shape(a)[0]).toBe('text:a *text:b');
  });
  it('shows a tab another group has there, the focus going with it', () => {
    const a = open(three(), text('c'));
    expect(a.focus).toBe(2);
    expect(shape(a)).toEqual(['text:a *text:b', '*text:c', 'text:d *text:e']);
    const b = open(activate(three(), 2, 0), text('a'));
    expect(b.focus).toBe(1);
    expect(shape(b)[0]).toBe('*text:a text:b');
  });
  it('a split onto a group showing it already shows it there, once', () => {
    let a = three();
    a = activate(a, 1, 0); // a, in the first group
    a = open(a, text('x'), true); // into [c]: [c x]
    a = activate(a, 1, 0);
    a = split(a, 1); // a beside again: [c x a]
    a = activate(a, 2, 0);
    a = activate(a, 1, 0);
    a = split(a, 1);
    expect(shape(a)[1]).toBe('text:c text:x *text:a');
    expect(split(a, 99)).toBe(a);
  });
  it('refuses a tab that is not there, giving back the same area', () => {
    const a = three();
    expect(activate(a, 1, 2)).toBe(a);
    expect(activate(a, 1, -1)).toBe(a);
    expect(activate(a, 99, 0)).toBe(a);
    expect(close(a, 1, 2)).toBe(a);
    expect(close(a, 1, -1)).toBe(a);
    expect(close(a, 99, 0)).toBe(a);
    expect(move(a, 99, 0, 1)).toBe(a);
    expect(move(a, 1, 5, 2)).toBe(a);
    expect(move(a, 1, 0, 99)).toBe(a);
  });
  it('closing a tab left of the active one keeps the active one', () => {
    let a = open(newArea(), text('a'));
    a = open(a, text('b'));
    a = open(a, text('c'));
    expect(shape(close(a, 1, 0))).toEqual(['text:b *text:c']);
  });
  it("a focused group closed gives the focus to the group on its left, or the first's to the next", () => {
    const a = three();
    expect(close(activate(a, 2, 0), 2, 0).focus).toBe(1);
    let b = close(activate(a, 1, 0), 1, 0);
    b = close(b, 1, 0);
    expect(b.focus).toBe(2);
    expect(shape(b)).toEqual(['*text:c', 'text:d *text:e']);
  });
  it('moves a tab within its group, to its end by default, and never loses a group', () => {
    let a = open(newArea(), text('a'));
    a = open(a, text('b'));
    a = open(a, text('c'));
    expect(shape(move(a, 1, 0, 1))).toEqual(['text:b text:c *text:a']);
    expect(shape(move(a, 1, 2, 1, 0))).toEqual(['*text:c text:a text:b']);
    const b = three();
    expect(shape(move(b, 2, 0, 2))).toEqual(['text:a *text:b', '*text:c', 'text:d *text:e']);
  });
  it('renames only the tabs of the file saved under another name', () => {
    const a = rename(three(), 'a', 'z');
    expect(shape(a)).toEqual(['text:z *text:b', '*text:c', 'text:d *text:e']);
  });
  it('a split onto a group whose first tab it is shows that one', () => {
    let a = open(newArea(), text('c'));
    a = open(a, text('c'), true); // [c] [c]
    a = open(a, text('x')); // [c] [c x]
    a = split(a, 1);
    expect(shape(a)).toEqual(['*text:c', '*text:c text:x']);
  });
  it('closing a tab left of the active one, the active neither first nor last', () => {
    let a = open(newArea(), text('a'));
    for (const u of ['b', 'c', 'd']) a = open(a, text(u));
    a = activate(a, 1, 2);
    expect(shape(close(a, 1, 0))).toEqual(['text:b *text:c text:d']);
  });
  it('the third group closed with the focus gives it to the second; a group closed without it leaves it', () => {
    const a = three();
    const b = close(a, 3, 0);
    const c = close(b, 3, 0);
    expect(c.focus).toBe(2);
    expect(close(a, 2, 0).focus).toBe(3);
  });
});
