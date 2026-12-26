<script lang="ts">
  // A flowsheet's text, in Monaco (step 8): the grammar's colours at once and
  // the service's tokens over them, its diagnostics as markers, hovers,
  // completions, definitions; a bar when its file changed on disk. The
  // model is the document's, held by the App's editor host, so closing this
  // tab keeps its history.
  import { tick, untrack } from 'svelte';
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import type { EditorView } from '../lib/host';
  let { app, doc }: { app: App; doc: Doc } = $props();
  let el: HTMLElement | undefined = $state();
  let view: EditorView | undefined = $state.raw();

  // One editor for this pane, on whichever document it shows: made again
  // only when the host, the element or the document does, never as the text
  // changes or it's saved under another name (a new editor would lose the
  // caret and the keys).
  $effect(() => {
    const host = app.host;
    const [d, to] = [doc, el];
    if (!host || !to) return;
    const v = untrack(() => {
      host.opened(d.uri, d.text);
      return host.mount(to, d.uri, (line) => app.moved(d.uri, line));
    });
    view = v;
    return () => {
      v.dispose();
      if (view === v) view = undefined;
    };
  });

  $effect(() => view?.label(`${doc.name}: the text`));

  // A change of text made elsewhere (another pane's editor shares the model;
  // a basis editor goes through app.change): only a text the model doesn't
  // already have is taken, as one step.
  $effect(() => {
    const host = app.host;
    const text = doc.text;
    if (host && host.text(doc.uri) !== null && host.text(doc.uri) !== text) host.replace(doc.uri, text);
  });

  // A place to show, taken once: a later editor on this document (another
  // tab shown, a split) mustn't move its caret back there.
  $effect(() => {
    const r = app.reveal;
    const v = view;
    if (!r || r.uri !== doc.uri || !v) return;
    void tick().then(() => {
      if (app.reveal !== r) return;
      app.reveal = null;
      v.reveal({ line: r.line, character: r.character });
    });
  });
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
<div class="text" bind:this={el} data-uri={doc.uri}>
  {#if !app.host}<p class="loading">Loading the editor…</p>{/if}
</div>

<style>
  .bar {
    display: flex;
    align-items: center;
    gap: var(--s2);
    padding: 0 var(--s2);
    height: var(--doc-bar);
    flex: none;
    background: var(--warn-bg);
    border-bottom: var(--line) solid var(--rule);
    color: var(--text);
  }
  .bar span {
    flex: 1;
  }
  .bar button {
    border-color: var(--rule-strong);
    background: var(--bg);
    padding: 0 var(--s2);
  }
  .text {
    flex: 1;
    min-height: 0;
    position: relative;
    background: var(--bg);
    overflow: hidden;
  }
  .loading {
    margin: var(--s3);
    color: var(--text-3);
  }
</style>
