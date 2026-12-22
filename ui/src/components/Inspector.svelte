<script lang="ts">
  // The inspector: the selection's place, its state and why, and what the
  // file says of it. Its forms come with the editors (steps 8 to 10); here
  // each entry shows its line, and Open goes there.
  import type { App } from '../app.svelte';
  import type { TreeNode } from '../lib/tree';
  import { activeTab } from '../lib/area';
  import Mark, { words } from './Mark.svelte';
  import { plotsFor, plotTitle } from '../lib/plots';
  import { editableRow, fieldText, typedValue } from '../lib/inspected';
  let { app }: { app: App } = $props();

  const found = $derived.by(() => {
    const d = app.current;
    const s = app.selected;
    if (!d || !s || s.uri !== d.uri) return null;
    const path: TreeNode[] = [];
    const walk = (ns: TreeNode[]): TreeNode | null => {
      for (const n of ns) {
        path.push(n);
        if (n.id === s.id) return n;
        const c = walk(n.children);
        if (c) return c;
        path.pop();
      }
      return null;
    };
    const node = walk(app.tree(d));
    return node ? { node, path: path.map((p) => p.label), d } : null;
  });
  // A basis editor's selection, while its tab is the one in front.
  const basis = $derived.by(() => {
    const i = app.inspected;
    const t = activeTab(app.area);
    return i && t?.kind === 'simulation' && t.uri === i.uri && app.sectionOf(t.uri) === i.kind ? i : null;
  });
  // The selection's own plots: a unit's profile, a feed's or stream's envelope, a study's.
  const plots = $derived(found ? plotsFor(found.node.id, found.node.detail) : []);
  /** The last change refused, and why. */
  let refused = $state('');
  async function change(uri: string, key: [string, string, string], input: HTMLInputElement, was: string) {
    if (input.value.trim() === was.trim()) return;
    const r = await app.editText(uri, [{ op: 'set', key, value: typedValue(input.value) }]);
    refused = r.ok ? '' : r.why;
    if (!r.ok) input.value = was;
  }
  const entries = $derived.by(() => {
    const f = found;
    if (!f || !f.node.target || !('line' in f.node.target)) return [];
    const lines = f.d.text.split('\n');
    const out: { key: string; value: string; line: number }[] = [];
    for (let i = f.node.target.line + 1; i < lines.length; i++) {
      const l = lines[i] ?? '';
      if (/^\s*\[/.test(l)) break;
      const m = /^\s*([^=#\s][^=]*?)\s*=\s*(.*)$/.exec(l);
      if (m) out.push({ key: m[1] ?? '', value: m[2] ?? '', line: i });
    }
    return out;
  });
</script>

<aside class="inspector" aria-label="Inspector">
  {#if basis}
    <div class="head"><span class="name">{basis.title}</span><span class="secondary">{basis.detail}</span></div>
    {#each basis.sections as s (s.label)}
      <div class="label">{s.label}</div>
      {#each s.rows as r, i (i)}
        <div class="entry" title={r.source ?? ''}>
          <span class="key">{r.key}</span><span class="value" class:mono={r.mono}>
            {r.value}{#if r.unit}<span class="unit"> {r.unit}</span>{/if}
          </span>
        </div>
      {/each}
      {#if s.note}<p class="note secondary">{s.note}</p>{/if}
    {/each}
  {:else if found}
    <div class="head">
      <span class="name">{found.node.label}</span><span class="secondary">{found.node.detail}</span>
      <span class="grow"></span>
      {#if entries.length || (found.node.target && 'line' in found.node.target)}
        <button class="open" onclick={() => app.choose(found.node)}>Open</button>
      {/if}
    </div>
    <div class="crumbs secondary">{[found.d.name, ...found.path].join(' › ')}</div>
    {#if found.node.state !== 'complete'}
      <div class="state">
        <Mark state={found.node.state} why={found.node.why} /><span>
          <b>{words[found.node.state]}</b>{found.node.why ? `: ${found.node.why}` : ''}
        </span>
      </div>
    {/if}
    {#if plots.length}
      <div class="label">Plots</div>
      {#each plots as r (r.kind + r.name)}
        <button class="entry link" onclick={() => found && app.showPlot(found.d.uri, r)}>{plotTitle(r)}</button>
      {/each}
    {/if}
    {#if entries.length}
      <div class="label">In the file</div>
      {#each entries as e (e.line)}
        {@const key = editableRow(found.node.id, e.key)}
        {#if key}
          <!-- A unit's or feed's value, edited in place: one `set` edit (step 14, D5). -->
          <div class="entry field">
            <span class="key">{e.key}</span>
            <input
              class="value mono"
              value={fieldText(e.value)}
              aria-label={e.key}
              title="Enter to change it; Esc to leave it"
              onkeydown={(ev) => {
                const t = ev.currentTarget;
                if (ev.key === 'Enter') t.blur();
                else if (ev.key === 'Escape') {
                  t.value = fieldText(e.value);
                  t.blur();
                }
              }}
              onchange={(ev) => void change(found.d.uri, key, ev.currentTarget, fieldText(e.value))}
            />
            <button
              class="line"
              onclick={() => app.revealAt(found.d.uri, e.line, 0)}
              title="{found.d.name}:{e.line + 1}"
            >
              :{e.line + 1}
            </button>
          </div>
        {:else}
          <button
            class="entry"
            onclick={() => app.revealAt(found.d.uri, e.line, 0)}
            title="{found.d.name}:{e.line + 1}"
          >
            <span class="key">{e.key}</span><span class="value mono">{e.value}</span><span class="line">
              :{e.line + 1}
            </span>
          </button>
        {/if}
      {/each}
      {#if refused}<p class="refused" role="alert">{refused}</p>{/if}
    {/if}
  {:else}
    <div class="head"><span class="secondary">Nothing selected</span></div>
  {/if}
</aside>

<style>
  .inspector {
    display: flex;
    flex-direction: column;
    min-height: 0;
    overflow: auto;
    background: var(--bg);
    border-left: var(--line) solid var(--rule);
  }
  .head {
    display: flex;
    align-items: center;
    gap: var(--s2);
    height: var(--tab);
    padding: 0 var(--s2);
    flex: none;
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
  }
  .name {
    font-size: var(--text-md);
    font-weight: 600;
  }
  .grow {
    flex: 1;
  }
  .open {
    border-color: var(--rule-strong);
    background: var(--bg);
    padding: 0 var(--s2);
    height: calc(var(--button) - var(--s1));
  }
  .crumbs {
    padding: var(--s2);
  }
  .state {
    display: flex;
    align-items: flex-start;
    gap: var(--s2);
    padding: 0 var(--s2) var(--s2);
    white-space: pre-wrap;
    user-select: text;
  }
  .state :global(svg) {
    margin-top: var(--s1);
  }
  .state b {
    font-weight: 600;
  }
  .label {
    padding: var(--s3) var(--s2) var(--s1);
  }
  .entry {
    display: flex;
    width: 100%;
    height: var(--row);
    justify-content: flex-start;
    gap: var(--s2);
    padding: 0 var(--s2);
    border-radius: 0;
  }
  .field {
    align-items: center;
  }
  .field .value {
    flex: 1;
    min-width: 0;
    height: calc(var(--row) - var(--s1));
  }
  .field .line {
    height: auto;
    padding: 0;
    color: var(--text-3);
  }
  .refused {
    margin: var(--s1) var(--s2);
    color: var(--error);
    font-size: var(--text-xs);
  }
  .link {
    color: var(--accent);
    align-items: center;
  }
  .key {
    width: calc(var(--inspector) / 3);
    text-align: left;
    color: var(--text-2);
    flex: none;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .value {
    flex: 1;
    text-align: left;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    background: var(--bg-sunken);
    padding: 0 var(--s1);
  }
  .line {
    color: var(--accent);
    font-size: var(--text-xs);
  }
  div.entry {
    align-items: center;
  }
  div.entry .value {
    background: none;
    padding: 0;
    user-select: text;
  }
  .unit {
    color: var(--text-2);
    margin-left: var(--s1);
  }
  .note {
    padding: var(--s1) var(--s2);
    white-space: pre-wrap;
    user-select: text;
  }
</style>
