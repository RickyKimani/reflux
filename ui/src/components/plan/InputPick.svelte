<script lang="ts">
  // What one of these varies, chosen from every number the file gives a feed
  // or a unit (reflux/inputs), each with its value; one that can't be varied
  // says why in its place. The button says the one chosen in words.
  import type { Plans } from '../../plans.svelte';
  import {
    amountText,
    finds,
    groupsFor,
    inputAt,
    inputName,
    inputWords,
    tableOfUnit,
    whyNot,
    type Input,
    type InputUse,
  } from '../../lib/planform';
  import { shownQuantity } from '../../lib/unitform';
  import { pointer } from '../../lib/pointer';
  import Icon from '../Icon.svelte';
  import Popup from './Popup.svelte';
  import PopupSearch from './PopupSearch.svelte';
  let {
    plans,
    key,
    at,
    label,
    more = '',
    invalid = false,
    use = 'vary',
    own = '',
    taken = () => '',
    onpick,
  }: {
    plans: Plans;
    /** The input's key; '' for none yet. */
    key: string;
    at: string;
    label: string;
    /** A row more, by these words, in place of the choice made. */
    more?: string;
    invalid?: boolean;
    /** Varied from solve to solve, or moved while a run goes on: by a controller, or by a change. */
    use?: InputUse;
    /** The controller that's to move it, which may keep what it moves already. */
    own?: string;
    /** Why one can't be chosen here, beside what the service says: it's the other input. */
    taken?: (i: Input) => string;
    onpick: (i: Input) => void;
  } = $props();

  const uid = $props.id();
  let button: HTMLButtonElement | undefined = $state();
  let shown = $state(false);
  let q = $state('');
  let row = $state(0);

  const groups = $derived.by(() => {
    if (!shown) return [];
    return groupsFor(plans.inputs, use).flatMap((g) => {
      const table = tableOfUnit(plans.values, g.name);
      const items = g.inputs
        .map((i) => ({
          i,
          words: inputWords(g.type, i.path, table),
          why: i.key === key ? '' : whyNot(i, use, own) || taken(i),
        }))
        .filter((x) => finds(q, `${g.name}: ${x.words}`));
      // The ones to choose first: a feed's five fractions come before its T otherwise.
      return items.length ? [{ g, items: [...items.filter((x) => !x.why), ...items.filter((x) => x.why)] }] : [];
    });
  });
  const free = $derived(groups.flatMap((g) => g.items.filter((x) => !x.why)));
  $effect(() => {
    void q;
    row = Math.max(0, q ? 0 : free.findIndex((x) => x.i.key === key));
  });
  const idOf = (i: Input) => `${uid}-${i.key}`;
  const chosen = $derived(free[row]);
  const active = $derived(chosen && idOf(chosen.i));
  $effect(() => {
    if (active) document.getElementById(active)?.scrollIntoView({ block: 'nearest' });
  });

  function open() {
    q = '';
    shown = true;
  }
  function close() {
    shown = false;
    button?.focus();
  }
  function pick(i: Input | undefined) {
    if (!i) return;
    close();
    if (i.key !== key) onpick(i);
  }
  function keys(e: KeyboardEvent) {
    if (e.key === 'ArrowDown') row = Math.min(row + 1, Math.max(free.length - 1, 0));
    else if (e.key === 'ArrowUp') row = Math.max(row - 1, 0);
    else if (e.key === 'Enter') pick(free[row]?.i);
    else return;
    e.preventDefault();
  }
  const was = $derived(inputAt(plans.inputs, key)?.input);
  const hints: Record<InputUse, string> = {
    vary: 'Choose what to vary…',
    move: 'Choose what it moves…',
    change: 'Choose what changes…',
  };
</script>

<button
  type="button"
  class={more ? 'more' : 'pick'}
  class:invalid
  data-at={at}
  aria-haspopup="dialog"
  aria-label={more ? undefined : `${label}: ${key ? inputName(plans.inputs, key, plans.values) : 'nothing yet'}`}
  title={more ? undefined : key || undefined}
  bind:this={button}
  onclick={open}
>
  {#if more}{more}{:else}
    <span class="w" class:none={!key}>
      {key ? inputName(plans.inputs, key, plans.values) : hints[use]}
    </span>
    <Icon name="down" />
  {/if}
</button>
{#if shown && button}
  <Popup anchor={button} {label} onclose={close}>
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div class="in" onkeydown={keys}>
      <PopupSearch bind:value={q} label="Find a number the file gives" list="{uid}-list" {active} />
      <div class="list" id="{uid}-list" role="listbox" aria-label={label}>
        {#each groups as { g, items } (`${['feed', 'controller'].includes(g.type) ? g.type : 'unit'} ${g.name}`)}
          <div class="group" role="presentation">
            <b>{g.name}</b><span class="secondary">{g.type.replace(/_/g, ' ')}</span>
          </div>
          {#each items as { i, words, why } (i.key)}
            {@const n = free.findIndex((x) => x.i === i)}
            <button
              type="button"
              class="item"
              class:on={!why && n === row}
              id={idOf(i)}
              role="option"
              aria-selected={i.key === was?.key}
              tabindex="-1"
              disabled={!!why}
              onpointermove={(e) => {
                if (n >= 0 && pointer.moved(e)) row = n;
              }}
              onclick={() => pick(i)}
            >
              <span>{words}</span><span class="v" title={why || undefined}>
                {why || amountText(shownQuantity(i.text))}
              </span>
            </button>
          {/each}
        {:else}
          <p class="secondary">{plans.inputs.length ? 'Nothing by that name.' : plans.inputsWhy || 'Reading…'}</p>
        {/each}
      </div>
    </div>
  </Popup>
{/if}

<style>
  .pick {
    flex: 1;
    min-width: 0;
    height: var(--row);
    justify-content: space-between;
    padding: 0 var(--s1);
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    font-weight: 400;
  }
  .pick.invalid {
    border-color: var(--error);
  }
  .w {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .none {
    color: var(--text-3);
  }
  .in {
    display: flex;
    flex-direction: column;
    min-height: 0;
    flex: 1;
  }
  .list {
    flex: 1;
    min-height: 0;
    overflow: hidden auto;
    padding: var(--s1) 0;
  }
  .group {
    display: flex;
    align-items: baseline;
    gap: var(--s2);
    padding: var(--s1) var(--s2) 0;
  }
  b {
    font-weight: 600;
  }
  .item {
    display: flex;
    width: 100%;
    height: var(--row);
    border-radius: 0;
    justify-content: flex-start;
    gap: var(--s3);
    padding: 0 var(--s2) 0 var(--s4);
    white-space: nowrap;
  }
  .item:hover {
    background: transparent;
  }
  .item.on {
    background: var(--accent-bg);
  }
  .v {
    margin-left: auto;
    overflow: hidden;
    text-overflow: ellipsis;
    font-variant-numeric: tabular-nums;
  }
  .item:disabled .v {
    font-size: var(--text-xs);
  }
  p {
    margin: 0;
    padding: var(--s1) var(--s2);
  }
</style>
