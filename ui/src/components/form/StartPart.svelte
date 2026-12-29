<script lang="ts">
  // The mole fractions a vessel starts with, where a run starts from each
  // vessel's own start. They add up to 1, so one alone can't be changed: what's
  // typed is kept here until the file takes them all.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { tableAt, text } from '../../lib/basis';
  import { shows } from '../../lib/shows';
  import { setOps, startFractions } from '../../lib/unitform';
  import FormRow from './FormRow.svelte';
  let { edit, need }: { edit: UnitEdit; need: boolean } = $props();
  const uid = $props.id();
  const now = $derived(tableAt(edit.table ?? undefined, 'start', 'mole_fractions') ?? {});
  let typed = $state<Record<string, string>>({});
  const shown = (c: string) => typed[c] ?? text(now[c]);
  const at = 'start.mole_fractions';

  async function change(c: string, value: string) {
    typed = { ...typed, [c]: value };
    // All that's typed by the time it's written goes in with it, and what's
    // typed after is kept: nothing of the form's own, which may have closed.
    let sent: Record<string, string> = {};
    const written = await edit.run(at, () => {
      sent = typed;
      const has = tableAt(edit.table ?? undefined, 'start', 'mole_fractions') ?? {};
      const names = edit.components;
      const each = Object.fromEntries(names.map((n) => [n, sent[n] ?? text(has[n])]));
      return setOps(edit.name, edit.table, at, startFractions(names, each, c));
    });
    if (written) typed = Object.fromEntries(Object.entries(typed).filter(([n, v]) => sent[n] !== v));
  }
</script>

<p class="secondary">Mole fractions of what it starts with.</p>
{#each edit.components as c, i (c)}
  <FormRow
    {edit}
    at={i === edit.components.length - 1 ? at : `${at}.${c}`}
    label={c}
    id="{uid}-{c}"
    need={need && !shown(c)}
  >
    <input
      id="{uid}-{c}"
      class="num"
      autocomplete="off"
      spellcheck="false"
      use:shows={shown(c)}
      placeholder="0 to 1"
      aria-label="{c}'s fraction at the start"
      aria-invalid={edit.refused?.at === at}
      onchange={(e) => void change(c, e.currentTarget.value.trim())}
    />
  </FormRow>
{/each}

<style>
  .num {
    flex: 1;
    min-width: 0;
    text-align: right;
    font-family: var(--font-mono);
  }
  .num::placeholder {
    font-family: var(--font-ui);
  }
  [aria-invalid='true'] {
    border-color: var(--error);
  }
</style>
