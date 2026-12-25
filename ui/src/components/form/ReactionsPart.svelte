<script lang="ts">
  // The reactions a reactor runs, of the file's: every one it can by
  // default, each shown as its equation. One with no rate law can't run at
  // its rate, and says so.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { reactionsOf, reactorSets, text, toggleReaction } from '../../lib/basis';
  import { equationOf } from '../../lib/unitform';
  import { typeset } from '../../typeset';
  import Mark from '../Mark.svelte';
  let { edit, need }: { edit: UnitEdit; need: boolean } = $props();
  const uid = $props.id();
  const allNow = () => reactionsOf(edit.values).reactions;
  const setNow = () => reactorSets(edit.values).find((s) => s.unit === edit.name) ?? null;
  const all = $derived(allNow());
  const set = $derived(setNow());
  const toggle = (name: string, box: HTMLInputElement) =>
    void edit.run(
      'reactions',
      () => {
        const now = setNow();
        return now
          ? toggleReaction(
              now,
              name,
              allNow().map((x) => x.name),
            )
          : [];
      },
      () => (box.checked = setNow()?.runs.has(name) ?? false),
    );
</script>

{#each all as r (r.name)}
  {@const may = set?.may.has(r.name) ?? false}
  {@const eq = equationOf(text(r.table.equation), edit.components, edit.compounds, text(r.table.K) !== 'none')}
  <div class="reaction">
    <input
      id="{uid}-{r.name}"
      type="checkbox"
      checked={set?.runs.has(r.name) ?? false}
      disabled={!may}
      onchange={(e) => toggle(r.name, e.currentTarget)}
    />
    <label for="{uid}-{r.name}">
      {r.name}{#if !may}<span class="secondary"> – no rate law</span>{/if}
    </label>
    {#if eq}<div class="equation" role="img" aria-label={eq.unicode} use:typeset={eq.latex}></div>{/if}
  </div>
{/each}
{#if edit.refused?.at === 'reactions'}<p class="why" role="alert">{edit.refused.why}</p>{/if}
<div class="foot">
  <button type="button" class="push" onclick={() => edit.app.showSection(edit.uri, 'reactions')}>
    {all.length ? 'Edit reactions…' : 'Write a reaction…'}
  </button>
  {#if need}<Mark state="incomplete" word="Needed before it solves" />{/if}
</div>

<style>
  .reaction {
    display: grid;
    grid-template-columns: max-content minmax(0, 1fr);
    align-items: center;
    gap: 0 var(--s2);
  }
  .equation {
    grid-column: 2;
    font-size: var(--text-md);
    overflow-x: auto;
  }
  .equation :global(math) {
    font-family: var(--font-math);
  }
  .foot {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-top: var(--s1);
  }
  .why {
    color: var(--error);
    user-select: text;
  }
</style>
