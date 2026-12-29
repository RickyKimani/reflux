<script lang="ts">
  // One field of a unit's form (lib/unitform.ts's descriptors), and the edit
  // each change of it makes.
  import type { UnitEdit } from '../../unitedit.svelte';
  import type { Value } from '../../lib/basis';
  import { text } from '../../lib/basis';
  import { shows } from '../../lib/shows';
  import {
    chooseOps,
    chosenOf,
    hintOf,
    needed,
    pathOf,
    setOps,
    valueAt,
    writeOps,
    type Field,
    type OneOfField,
    type QuantityField,
  } from '../../lib/unitform';
  import FormRow from './FormRow.svelte';
  import QuantityInput from './QuantityInput.svelte';
  import SplitPart from './SplitPart.svelte';
  import SharesPart from './SharesPart.svelte';
  import ReactionsPart from './ReactionsPart.svelte';
  import StepsPart from './StepsPart.svelte';
  import ParametersPart from './ParametersPart.svelte';
  import EndsPart from './EndsPart.svelte';
  import SpecsPart from './SpecsPart.svelte';
  import StageRows from './StageRows.svelte';
  import StartPart from './StartPart.svelte';
  let { edit, field: f }: { edit: UnitEdit; field: Field } = $props();

  const uid = $props.id();
  const need = $derived(needed(f, edit.lacks));
  const at = (key: string): Value | undefined => valueAt(edit.table ?? undefined, pathOf(key));
  const listed = (key: string): string[] => {
    const v = at(key);
    return Array.isArray(v) ? v.map(text) : [];
  };
  const write = (key: string, v: Value, back?: () => void) =>
    void edit.run(key, () => setOps(edit.name, edit.table, key, v), back);

  // A one-of with nothing chosen shows its first way, to be typed in; where
  // none is allowed it shows that.
  const chosen = $derived(f.kind === 'oneof' ? chosenOf(f, edit.table) : -1);
  const shownOf = (i: number) => (f.kind === 'oneof' && i < 0 && !f.none ? 0 : i);
  const shown = $derived(shownOf(chosen));
  const option = $derived(f.kind === 'oneof' ? f.options[shown] : undefined);
  /** A one-of's number: emptied, its way stays chosen (its key left `""`), unless none is allowed. */
  const writeOption = (one: OneOfField, o: QuantityField, v: Value) =>
    void edit.run(one.label, () => {
      if (v === null) return setOps(edit.name, edit.table, o.key, chosenOf(one, edit.table) >= 0 ? '' : null);
      return setOps(edit.name, edit.table, o.key, v);
    });
</script>

{#if f.kind === 'quantity'}
  <FormRow {edit} at={f.key} label={f.label} id={uid} {need}>
    <QuantityInput
      {edit}
      id={uid}
      value={at(f.key)}
      measure={f.measure}
      label={f.label}
      hint={hintOf(f, need)}
      invalid={edit.refused?.at === f.key}
      write={(v) => void edit.run(f.key, () => writeOps(edit.name, edit.table, f, v))}
    />
  </FormRow>
{:else if f.kind === 'oneof'}
  <FormRow {edit} at={f.label} path={option?.key ?? ''} {need}>
    {#snippet head()}
      <select
        value={String(shown)}
        aria-label={f.label}
        onchange={(e) => {
          const list = e.currentTarget;
          const i = Number(list.value);
          void edit.run(
            f.label,
            () => chooseOps(edit.name, edit.table, f, i < 0 ? null : i),
            () => (list.value = String(shownOf(chosenOf(f, edit.table)))),
          );
        }}
      >
        {#if f.none}<option value="-1">{f.none}</option>{/if}
        {#each f.options as o, i (o.label)}<option value={String(i)}>{o.label}</option>{/each}
      </select>
    {/snippet}
    {#if option?.kind === 'quantity'}
      {#key option.key}
        <QuantityInput
          {edit}
          value={at(option.key)}
          measure={option.measure}
          label={option.label}
          hint={option.hint ?? ''}
          invalid={edit.refused?.at === f.label}
          write={(v) => writeOption(f, option, v)}
        />
      {/key}
    {/if}
  </FormRow>
{:else if f.kind === 'choice'}
  {@const now = text(at(f.key)) || (f.standard ?? '')}
  <FormRow {edit} at={f.key} label={f.label} id={uid} {need}>
    <select
      id={uid}
      class="wide"
      value={now}
      onchange={(e) => {
        const list = e.currentTarget;
        const back = () => (list.value = text(at(f.key)) || (f.standard ?? ''));
        write(f.key, list.value === f.standard ? null : list.value, back);
      }}
    >
      {#if !now}<option value="">Choose…</option>{/if}
      {#each f.options as o (o.value)}<option value={o.value}>{o.label}</option>{/each}
    </select>
  </FormRow>
{:else if f.kind === 'check'}
  <FormRow {edit} at={f.key} label={f.label} id={uid} {need}>
    <input
      id={uid}
      type="checkbox"
      checked={at(f.key) === true}
      onchange={(e) => {
        const box = e.currentTarget;
        write(f.key, box.checked || null, () => (box.checked = at(f.key) === true));
      }}
    />
  </FormRow>
{:else if f.kind === 'text'}
  <FormRow {edit} at={f.key} label={f.label} id={uid} {need}>
    <input
      id={uid}
      class="wide mono"
      autocomplete="off"
      spellcheck="false"
      use:shows={text(at(f.key))}
      placeholder={f.hint ?? ''}
      onchange={(e) => write(f.key, e.currentTarget.value.trim())}
    />
  </FormRow>
{:else if f.kind === 'component'}
  {@const now = text(at(f.key))}
  <FormRow {edit} at={f.key} label={f.label} id={uid} {need}>
    <select
      id={uid}
      class="wide"
      value={now}
      onchange={(e) => {
        const list = e.currentTarget;
        write(f.key, list.value, () => (list.value = text(at(f.key))));
      }}
    >
      {#if !now}<option value="">Choose…</option>{/if}
      {#each [...new Set([...edit.components, ...(now ? [now] : [])])] as c (c)}<option value={c}>{c}</option>{/each}
    </select>
  </FormRow>
{:else if f.kind === 'components'}
  {@const now = listed(f.key)}
  {#each edit.components as c (c)}
    <FormRow {edit} at="{f.key}.{c}" label={c} id="{uid}-{c}">
      <input
        id="{uid}-{c}"
        type="checkbox"
        aria-label="{c} passes through"
        checked={now.includes(c)}
        onchange={(e) => {
          const box = e.currentTarget;
          const on = box.checked;
          void edit.run(
            f.key,
            () => {
              const has = listed(f.key);
              const next = edit.components.filter((x) => (x === c ? on : has.includes(x)));
              return setOps(edit.name, edit.table, f.key, next.length ? next : null);
            },
            () => (box.checked = listed(f.key).includes(c)),
          );
        }}
      />
    </FormRow>
  {/each}
{:else if f.part === 'split'}<SplitPart {edit} {need} />
{:else if f.part === 'shares'}<SharesPart {edit} {need} />
{:else if f.part === 'reactions'}<ReactionsPart {edit} {need} />
{:else if f.part === 'steps'}<StepsPart {edit} {need} />
{:else if f.part === 'parameters'}<ParametersPart {edit} />
{:else if f.part === 'ends'}<EndsPart {edit} />
{:else if f.part === 'specs'}<SpecsPart {edit} {need} />
{:else if f.part === 'draws'}<StageRows {edit} what="draws" />
{:else if f.part === 'heaters'}<StageRows {edit} what="heaters" />
{:else if f.part === 'start'}<StartPart {edit} {need} />
{/if}

<style>
  select {
    width: 100%;
    min-width: 0;
  }
  .wide {
    flex: 1;
    min-width: 0;
  }
</style>
