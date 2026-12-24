<script lang="ts">
  // A row of a unit's form: the setting's name (or the choice of which one
  // it's given by), its field, and a ring while the unit can't solve
  // without it. Why a change was refused is said under the field it was of.
  import type { Snippet } from 'svelte';
  import type { UnitEdit } from '../../unitedit.svelte';
  import Mark from '../Mark.svelte';
  let {
    edit,
    at,
    label = '',
    id = '',
    need = false,
    head,
    children,
  }: {
    edit: UnitEdit;
    /** What its changes are run as, for a refusal to find its row. */
    at: string;
    label?: string;
    id?: string;
    need?: boolean;
    /** In the name's place: a select of what the setting is given by. */
    head?: Snippet;
    children: Snippet;
  } = $props();
  const why = $derived(edit.refused?.at === at ? edit.refused.why : '');
</script>

<div class="row" data-at={at}>
  {#if head}{@render head()}{:else if id}<label for={id}>{label}</label>{:else}<span>{label}</span>{/if}
  <div class="control">{@render children()}</div>
  <span class="need">
    {#if need}<Mark state="incomplete" word="Needed before it solves" />{/if}
  </span>
  {#if why}<p class="why" role="alert">{why}</p>{/if}
</div>

<style>
  .row {
    display: grid;
    grid-template-columns: var(--form-label) minmax(0, 1fr) var(--mark);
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
  }
  .why {
    grid-column: 1 / -1;
    margin: var(--s1) 0;
    color: var(--error);
    user-select: text;
  }
</style>
