<script lang="ts">
  // "Use these values" (M15's D19): what an optimisation or a reconciliation
  // found, put in the flowsheet as one change, with what it was said once it is.
  import type { App } from '../app.svelte';
  import type { Operation } from '../lib/basis';
  let {
    app,
    uri,
    ops,
    words,
    stale,
    what,
  }: {
    app: App;
    uri: string;
    ops: Operation[];
    /** The values, as they're shown. */
    words: string;
    stale: boolean;
    /** What the button does, till it has. */
    what: string;
  } = $props();
  const doc = $derived(app.doc(uri));
  /** The version of the text they were put in, and what they were. */
  let used = $state.raw<{ version: number; words: string } | null>(null);
  let refused = $state('');
  async function use() {
    const said = words;
    const r = await app.editText(uri, ops);
    refused = r.ok ? '' : r.why;
    if (r.ok && doc) used = { version: doc.version, words: said };
  }
</script>

<div class="use">
  <button class="push" disabled={stale || app.running} onclick={() => void use()}>Use these values</button>
  {#if refused}<span class="why" role="alert">{refused}</span>
  {:else}
    <span class="secondary" role="status">
      {used && used.version === doc?.version
        ? `The flowsheet has them: ${used.words}.`
        : stale
          ? 'The text has changed since: run it again first.'
          : what}
    </span>
  {/if}
</div>

<style>
  .use {
    display: flex;
    align-items: center;
    gap: var(--s3);
    padding: var(--s3) var(--s2) 0;
  }
  .why {
    color: var(--error);
  }
</style>
