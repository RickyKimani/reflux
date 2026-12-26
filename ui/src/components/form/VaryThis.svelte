<script lang="ts">
  // "Vary this…" beside a unit's own number (M15's D8): a specification, a
  // study or an optimisation begun from it, varying it.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { inputWords, amountText, planWords, type Input, type PlanKind } from '../../lib/planform';
  import { shownQuantity } from '../../lib/unitform';
  import type { ContextMenu as Menu } from '../../lib/menu';
  import ContextMenu from '../ContextMenu.svelte';
  import Icon from '../Icon.svelte';
  let { edit, input }: { edit: UnitEdit; input: Input } = $props();
  let button: HTMLButtonElement | undefined = $state();
  let menu = $state.raw<Menu | null>(null);
  const words = $derived(inputWords(edit.unit?.type ?? '', input.path, edit.table));
  const lower = $derived(words.charAt(0).toLowerCase() + words.slice(1));
  const about: Record<PlanKind, string> = {
    spec: 'Vary it until something meets a target',
    study: 'See what changes as it does',
    optimize: 'Find its best value',
  };
  function open() {
    const r = button?.getBoundingClientRect();
    if (!r) return;
    menu = {
      title: `${edit.name}: ${lower}`,
      what: amountText(shownQuantity(input.text)),
      groups: [
        (['spec', 'study', 'optimize'] as const).map((kind) => ({
          label: `New ${planWords[kind].one.toLowerCase()}…`,
          about: about[kind],
          run: () => edit.app.newPlan(kind, input),
        })),
      ],
      x: r.left,
      y: r.bottom,
    };
  }
</script>

<button
  type="button"
  class="vary"
  title="Vary this…"
  aria-label="Vary the {lower}"
  aria-haspopup="menu"
  bind:this={button}
  onclick={open}
>
  <Icon name="vary" />
</button>
{#if menu}
  <ContextMenu
    {menu}
    onclose={() => {
      menu = null;
      button?.focus();
    }}
  />
{/if}

<style>
  .vary {
    width: var(--icon);
    height: var(--row);
    padding: 0;
    color: var(--text-2);
  }
  .vary:hover {
    color: var(--text);
  }
</style>
