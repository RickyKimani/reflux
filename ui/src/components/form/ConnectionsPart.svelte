<script lang="ts">
  // A unit's connections: what each inlet takes, chosen of the streams
  // nothing takes yet and the other units' open outlets, and each outlet's
  // stream by its name, with where each comes from and goes. A column's
  // feed has its stage beside it.
  import type { UnitEdit } from '../../unitedit.svelte';
  import { tableAt } from '../../lib/basis';
  import { isLoaded, makerOf, takerOf, type SheetPort } from '../../lib/diagram';
  import { shows } from '../../lib/shows';
  import {
    addPortOps,
    joinOps,
    mayAdd,
    mayTake,
    outletOps,
    portLabel,
    setOps,
    sourcesFor,
    takePortOps,
  } from '../../lib/unitform';
  import Icon from '../Icon.svelte';
  import FormRow from './FormRow.svelte';
  import QuantityInput from './QuantityInput.svelte';
  let {
    edit,
    onfeed,
  }: {
    edit: UnitEdit;
    /** A new feed for an inlet, its state given in the feed's form. */
    onfeed: (port: SheetPort) => void;
  } = $props();
  const uid = $props.id();
  const u = $derived(edit.unit);
  const sheet = $derived(edit.sheet);
  const column = $derived(u?.type === 'column');

  const from = (p: SheetPort): string => {
    if (!isLoaded(sheet) || !p.stream) return '';
    const m = makerOf(sheet, p.stream);
    return m ? `from ${m.unit}` : sheet.feeds.includes(p.stream) && !column ? 'a feed' : '';
  };
  const to = (p: SheetPort): string => {
    if (!isLoaded(sheet) || !p.stream) return '';
    const t = takerOf(sheet, p.stream);
    return t ? `to ${t.unit}` : 'a product';
  };
  const take = (p: SheetPort) =>
    void edit.run('ports', () => (edit.sheet && edit.unit ? takePortOps(edit.sheet, edit.unit, edit.table, p) : []));
</script>

{#if u && sheet}
  {#each u.ports as p (p.name)}
    {@const label = portLabel(p.name, u.type)}
    {@const removable = mayTake(u, p.dir) && !(column && p.name === 'feed')}
    <FormRow {edit} at="port.{p.name}" id="{uid}-{p.name}" need={!p.stream}>
      {#snippet head()}
        <label class="port" for="{uid}-{p.name}">
          {label} <span class="secondary">{p.dir === 'in' ? from(p) : to(p)}</span>
        </label>
      {/snippet}
      {#if p.dir === 'in'}
        {@const sources = sourcesFor(sheet, u.name, p)}
        <select
          id="{uid}-{p.name}"
          value={p.stream ? `s:${p.stream}` : ''}
          onchange={(e) => {
            const list = e.currentTarget;
            const v = list.value;
            const back = () => {
              const s = edit.unit?.ports.find((x) => x.name === p.name)?.stream;
              list.value = s ? `s:${s}` : '';
            };
            if (v === 'new') {
              back();
              onfeed(p);
              return;
            }
            const s = sources.find((x) => x.value === v) ?? null;
            void edit.run(`port.${p.name}`, () => (edit.sheet ? joinOps(edit.sheet, u.name, p, s) : []), back);
          }}
        >
          <option value="">Not joined yet</option>
          {#each sources as s (s.value)}<option value={s.value}>{s.label}</option>{/each}
          {#if !p.stream}<option value="new">A new feed…</option>{/if}
        </select>
        {#if column}
          <span class="secondary">stage</span>
          <span class="stage">
            <QuantityInput
              {edit}
              value={tableAt(edit.table ?? undefined, 'feeds')?.[p.name]}
              measure="number"
              label="{label}'s stage"
              invalid={edit.refused?.at === `port.${p.name}`}
              write={(v) =>
                void edit.run(`port.${p.name}`, () => setOps(edit.name, edit.table, ['feeds', p.name], v ?? ''))}
            />
          </span>
        {/if}
      {:else}
        <input
          id="{uid}-{p.name}"
          class="mono"
          autocomplete="off"
          spellcheck="false"
          use:shows={p.stream}
          placeholder="name its stream"
          onchange={(e) => {
            const v = e.currentTarget.value;
            void edit.run(`port.${p.name}`, () => {
              const now = edit.unit?.ports.find((x) => x.name === p.name) ?? p;
              return edit.sheet ? outletOps(edit.sheet, u.name, now, v) : [];
            });
          }}
        />
      {/if}
      {#if removable}
        <button type="button" class="icon" title="Remove {label.toLowerCase()}" onclick={() => take(p)}>
          <Icon name="close" label="Remove {label.toLowerCase()}" />
        </button>
      {/if}
    </FormRow>
  {/each}
  {#if edit.refused?.at === 'ports'}<p class="why" role="alert">{edit.refused.why}</p>{/if}
  {#if mayAdd(u, edit.table, 'in') || mayAdd(u, edit.table, 'out')}
    <div class="adds">
      {#each ['in', 'out'] as const as dir (dir)}
        {#if mayAdd(u, edit.table, dir)}
          <button
            type="button"
            class="more"
            onclick={() => void edit.run('ports', () => (edit.unit ? addPortOps(edit.unit, edit.table, dir) : []))}
          >
            {column ? 'Add another feed' : dir === 'in' ? 'Add another inlet' : 'Add another outlet'}
          </button>
        {/if}
      {/each}
    </div>
  {/if}
{/if}

<style>
  .port {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  select,
  input {
    flex: 1;
    min-width: 0;
  }
  .stage {
    display: flex;
    flex: none;
    width: calc(var(--field) / 2.5);
  }
  .icon {
    flex: none;
  }
  .adds {
    display: flex;
    gap: var(--s4);
    margin-top: var(--s1);
  }
  .why {
    color: var(--error);
    user-select: text;
  }
</style>
