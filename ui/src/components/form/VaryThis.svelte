<script lang="ts">
  // "Vary this…" beside a unit's own number (M15's D8): a specification, a
  // study or an optimisation begun from it, varying it; and where something
  // holds material, a controller that moves it or a run in which it changes.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { inputWords, amountText, planWords, whyNot, type Input, type PlanKind } from '../../lib/planform';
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
    reconcile: 'Find it from a plant’s readings',
    controller: 'Move it to hold a reading',
    dynamic: 'Change it, and see what happens',
  };
  const plans = $derived(edit.app.plansOf(edit.uri));
  const holds = $derived(
    plans.inputs.some(
      (g) => ['flash_drum', 'tank', 'cstr'].includes(g.type) && g.inputs.some((i) => i.path === 'volume'),
    ),
  );
  const begin = (kind: PlanKind) => ({
    label: `New ${planWords[kind].one.toLowerCase()}…`,
    about: about[kind],
    run: () => edit.app.newPlan(kind, input),
  });
  function open() {
    const r = button?.getBoundingClientRect();
    if (!r) return;
    menu = {
      title: `${edit.name}: ${lower}`,
      what: amountText(shownQuantity(input.text)),
      groups: [
        (['spec', 'study', 'optimize', 'reconcile'] as const).map(begin),
        [
          ...(holds && !whyNot(input, 'move') ? [begin('controller')] : []),
          ...(holds && !whyNot(input, 'change') ? [begin('dynamic')] : []),
        ],
      ].filter((g) => g.length),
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
