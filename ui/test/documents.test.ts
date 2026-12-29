import { describe, expect, it } from 'vitest';
import { judge, keepOutline, modelName, newDoc, newFlowsheet, unsaved, windowTitle } from '../src/lib/documents';

describe('a document', () => {
  it('is saved when its text is what was read, and a new one is unsaved', () => {
    const d = newDoc('file:///x', 'x', 'x.toml', 'a', 5);
    expect(unsaved(d)).toBe(false);
    d.text = 'b';
    expect(unsaved(d)).toBe(true);
    expect(unsaved(newDoc('untitled:1', null, 'f.toml', newFlowsheet, null))).toBe(true);
  });
  it('has no outline, nor the text one was made from, until the service sends one', () => {
    const d = newDoc('file:///x', 'x', 'x.toml', 'a', 5);
    expect([d.outline, d.outlineText, d.diagnostics]).toEqual([[], '', []]);
  });
  it('names the window, a dot when unsaved', () => {
    const d = newDoc('file:///x', 'x', 'x.toml', 'a', 5);
    expect(windowTitle(d)).toBe('x.toml \u2014 reflux');
    d.text = 'b';
    expect(windowTitle(d)).toBe('x.toml \u25cf \u2014 reflux');
    expect(windowTitle(null)).toBe('reflux');
  });
});

describe('a file changed on disk', () => {
  const doc = () => newDoc('file:///x', 'x', 'x.toml', 'a', 100);
  it('is nothing while its time is the one read', () => {
    expect(judge(doc(), 100)).toBe('none');
  });
  it('is taken again by a document with no unsaved changes', () => {
    expect(judge(doc(), 200)).toBe('reload');
  });
  it('is asked about, once, by one with unsaved changes', () => {
    const d = doc();
    d.text = 'mine';
    expect(judge(d, 200)).toBe('ask');
    d.outside = 'changed';
    expect(judge(d, 200)).toBe('none');
  });
  it('is said once when it has gone', () => {
    const d = doc();
    expect(judge(d, null)).toBe('deleted');
    d.outside = 'deleted';
    expect(judge(d, null)).toBe('none');
  });
  it('means nothing to a document with no file', () => {
    expect(judge(newDoc('untitled:1', null, 'f', '', null), 5)).toBe('none');
  });
});

describe('names', () => {
  it("are the model's families", () => {
    expect(modelName({ equation: 'PR' })).toBe('Peng\u2013Robinson');
    expect(modelName({ equation: 'SRK with MHV2', liquid: 'NRTL' })).toBe('SRK with MHV2');
    expect(modelName({ equation: '', liquid: 'NRTL', vapour: 'ideal gas' })).toBe('NRTL \u00b7 ideal gas');
    expect(modelName({ equation: '', liquid: 'UNIQUAC', vapour: '' })).toBe('UNIQUAC');
    expect(modelName({ equation: 'IAPWS-95' })).toBe('IAPWS-95');
    expect(modelName(null)).toBe('');
    expect(modelName({})).toBe('');
  });
  it("of a new flowsheet's text: the basis first", () => {
    expect(newFlowsheet).toMatch(/^# .*\nformat = 10\n\n\[components\]\nnames = \[\]\n\n\[model\]\n/);
  });
  it('a new one has nothing but its text, and one with no file has nothing saved', () => {
    const d = newDoc('untitled:a', null, 'a', 'text', null);
    expect(d.saved).toBe('');
    expect([d.diagnostics, d.outline, d.model, d.solve, d.outside, d.version]).toEqual([[], [], '', null, null, 1]);
    expect(newDoc('file:///a', '/a', 'a', 'text', 5).saved).toBe('text');
    expect(newDoc('file:///a', '/a', 'a', 'text', 5).before).toEqual([]);
  });
  it('names every model family by its own name', () => {
    const names = ['PR', 'PR78', 'SRK', 'RK', 'VDW', 'LKP', 'CPA', 'PC-SAFT', 'IAPWS-95', 'IF97', 'ideal'].map(
      (equation) => modelName({ equation }),
    );
    expect(names).toEqual([
      'Peng–Robinson',
      'Peng–Robinson 1978',
      'Soave–Redlich–Kwong',
      'Redlich–Kwong',
      'van der Waals',
      'Lee–Kesler–Plöcker',
      'CPA',
      'PC-SAFT',
      'IAPWS-95',
      'IAPWS-IF97',
      'Ideal gas',
    ]);
  });
});

describe('the outline while a line is half typed', () => {
  const syntax = {
    range: { start: { line: 0, character: 0 }, end: { line: 0, character: 1 } },
    message: 'x',
    code: 'syntax',
  };
  const other = { ...syntax, code: 'unknown_key' };
  it('keeps the last one while the TOML doesn’t parse', () => {
    expect(keepOutline({ outline: [{}], diagnostics: [syntax] } as never, [])).toBe(true);
    // A syntax error among others is enough.
    expect(keepOutline({ outline: [{}], diagnostics: [other, syntax] } as never, [])).toBe(true);
  });
  it('takes the new one otherwise', () => {
    expect(keepOutline({ outline: [{}], diagnostics: [other] } as never, [])).toBe(false);
    expect(keepOutline({ outline: [], diagnostics: [syntax] } as never, [])).toBe(false);
    expect(keepOutline({ outline: [{}], diagnostics: [syntax] } as never, [{}])).toBe(false);
  });
});
