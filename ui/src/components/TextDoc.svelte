<script lang="ts">
  // A flowsheet's text. Step 8 puts Monaco here, with its grammar, tokens and
  // diagnostics; until then a plain editor whose every change goes to the
  // service, and a bar when its file changed on disk.
  import { tick } from 'svelte';
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import { offsetAt, positionAt } from '../lib/lsp';
  let { app, doc }: { app: App; doc: Doc } = $props();
  let area: HTMLTextAreaElement | undefined = $state();

  const lines = $derived(doc.text.split('\n').length);
  let gutter: HTMLElement | undefined = $state();

  $effect(() => {
    const r = app.reveal;
    if (!r || r.uri !== doc.uri || !area) return;
    void r.seq;
    void tick().then(() => {
      if (!area) return;
      const at = offsetAt(doc.text, { line: r.line, character: r.character });
      area.focus();
      area.setSelectionRange(at, at);
      const lineHeight = parseFloat(getComputedStyle(area).lineHeight) || 16;
      area.scrollTop = Math.max(0, r.line * lineHeight - area.clientHeight / 3);
    });
  });

  const where = () => {
    if (area) app.moved(doc.uri, positionAt(doc.text, area.selectionStart).line);
  };
  const errorLines = $derived(new Set(doc.diagnostics.map((d) => d.range.start.line)));
</script>

{#if doc.outside === 'changed'}
  <div class="bar" role="alert">
    <span>{doc.name} changed on disk, and this has unsaved changes.</span>
    <button onclick={() => void app.reload(doc)}>Take the file's</button>
    <button onclick={() => void app.keepMine(doc)}>Keep mine</button>
  </div>
{:else if doc.outside === 'deleted'}
  <div class="bar" role="alert"><span>{doc.name} is no longer on disk. Saving writes it again.</span></div>
{/if}
<div class="text">
  <div class="gutter mono" aria-hidden="true" bind:this={gutter}>
    {#each Array.from({ length: lines }, (_, i) => i) as i (i)}<div class:err={errorLines.has(i)}>{i + 1}</div>{/each}
  </div>
  <textarea class="mono" spellcheck="false" aria-label="{doc.name}: the text" bind:this={area} value={doc.text}
    oninput={(e) => app.edited(doc.uri, (e.currentTarget as HTMLTextAreaElement).value)}
    onkeyup={where} onclick={where} onscroll={() => { if (gutter && area) gutter.scrollTop = area.scrollTop; }}></textarea>
</div>

<style>
  .bar {
    display: flex; align-items: center; gap: var(--s2); padding: 0 var(--s2); height: var(--doc-bar); flex: none;
    background: var(--warn-bg); border-bottom: var(--line) solid var(--rule); color: var(--text);
  }
  .bar span { flex: 1; }
  .bar button { border-color: var(--rule-strong); background: var(--bg); padding: 0 var(--s2); }
  .text { flex: 1; min-height: 0; display: flex; background: var(--bg); }
  .gutter {
    overflow: hidden; padding: var(--s1) var(--s2) var(--s1) var(--s3); text-align: right; color: var(--text-3);
    font-size: var(--text-md); line-height: var(--leading); border-right: var(--line) solid var(--rule); flex: none;
  }
  .gutter .err { color: var(--error); font-weight: 600; }
  textarea {
    flex: 1; resize: none; border: 0; padding: var(--s1) var(--s2); background: var(--bg); color: var(--text);
    font-size: var(--text-md); line-height: var(--leading); white-space: pre; overflow: auto; tab-size: 4; user-select: text;
    outline: none;
  }
</style>
