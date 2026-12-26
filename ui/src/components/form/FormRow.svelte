<script lang="ts">
  // A row of a unit's form: the setting's name (or the choice of which one
  // it's given by), its field, and a ring while the unit can't solve
  // without it, else the button that varies it (M15's D8). Why a change was
  // refused is said under the field it was of, and what varies it already.
  import type { Snippet } from 'svelte';
  import type { UnitEdit } from '../../unitedit.svelte';
  import { amountText } from '../../lib/planform';
  import { displayUnit, formatNumber } from '../../lib/format';
  import Mark from '../Mark.svelte';
  import VaryThis from './VaryThis.svelte';
  let {
    edit,
    at,
    path = at,
    label = '',
    id = '',
    need = false,
    head,
    children,
  }: {
    edit: UnitEdit;
    /** What its changes are run as, for a refusal to find its row. */
    at: string;
    /** Its number's place in the unit's table, where that isn't `at`. */
    path?: string;
    label?: string;
    id?: string;
    need?: boolean;
    /** In the name's place: a select of what the setting is given by. */
    head?: Snippet;
    children: Snippet;
  } = $props();
  const why = $derived(edit.refused?.at === at ? edit.refused.why : '');
  const input = $derived(edit.inputs.find((i) => i.path === path));
  /** What the specification varying it found; '' while nothing's solved. */
  const found = $derived(
    input?.found && input.found.value !== null
      ? amountText({
          text: formatNumber(input.found.value, edit.app.settings.figures),
          unit: displayUnit(input.found.unit),
        })
      : '',
  );
</script>

<div class="row" data-at={at}>
  {#if head}{@render head()}{:else if id}<label for={id}>{label}</label>{:else}<span>{label}</span>{/if}
  <div class="control">{@render children()}</div>
  <span class="need">
    {#if need}<Mark state="incomplete" word="Needed before it solves" />
    {:else if input && !input.why}<VaryThis {edit} {input} />{/if}
  </span>
  {#if why}<p class="why" role="alert">{why}</p>{/if}
  {#if input?.spec}
    <p class="secondary">
      Specification
      <button type="button" class="link" onclick={() => edit.app.openPlan(edit.uri, 'spec', input.spec, true)}>
        {input.spec}
      </button>
      varies this{found ? `, and found ${found}` : ''}. It starts from here.
    </p>
  {/if}
</div>

<style>
  .row {
    display: grid;
    grid-template-columns: var(--form-label) minmax(0, 1fr) var(--icon);
    align-items: center;
    gap: 0 var(--s2);
    min-height: var(--row);
  }
  .control {
    display: flex;
    align-items: center;
    gap: var(--s1);
    min-width: 0;
  }
  .need {
    display: flex;
    justify-content: center;
  }
  .secondary {
    grid-column: 1 / -1;
    margin: 0;
  }
  .link {
    display: inline;
    height: auto;
    padding: 0;
    color: var(--accent);
    text-decoration: underline;
  }
  .link:hover {
    background: none;
  }
  .why {
    grid-column: 1 / -1;
    margin: var(--s1) 0;
    color: var(--error);
    user-select: text;
  }
</style>
