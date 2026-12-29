<script lang="ts">
  // The setup of a study, an optimisation, a reconciliation or a run through
  // time, at the top of its own document
  // (M15's D7): its name, then its own rows, folded away to a line where the
  // results want the room. Each change is one edit of the file once the
  // whole can be one (D10); a ring marks what's still needed till then.
  import { tick } from 'svelte';
  import type { App } from '../../app.svelte';
  import { goToField } from '../../lib/goto';
  import { isFieldsKey } from '../../lib/keys';
  import { inputName, summary, type DraftOf, type RunPlan } from '../../lib/planform';
  import { Typing } from '../../lib/typing';
  import type { PlanEdit } from '../../plans.svelte';
  import BestSetup from './BestSetup.svelte';
  import DynamicSetup from './DynamicSetup.svelte';
  import Fold from './Fold.svelte';
  import ReconcileSetup from './ReconcileSetup.svelte';
  import StudySetup from './StudySetup.svelte';
  let {
    app,
    edit: e,
    folded = false,
  }: {
    app: App;
    edit: PlanEdit<RunPlan>;
    /** Closed till it's opened by hand: what it found wants the room. */
    folded?: boolean;
  } = $props();
  const uid = $props.id();
  const plans = $derived(e.plans);
  const d = $derived(e.shown as DraftOf<RunPlan> | null);
  /** The parts opened or closed by hand. */
  let open = $state.raw<Record<string, boolean>>({});
  const whole = $derived(open.setup ?? !folded);

  $effect(() => {
    void plans.state;
    void plans.read();
  });

  let el: HTMLDivElement | undefined = $state();
  let went = 0;
  $effect(() => {
    const to = e.wanted;
    if (!el || !d || !to || to.seq === went) return;
    went = to.seq;
    const at = to.at || (e.needs[0] ?? '');
    // The part it's in has to be open.
    open = {
      ...open,
      setup: true,
      ...(at === 'of' || at.startsWith('by')
        ? { sens: true }
        : at === 'chunk' || at === 'tol'
          ? { solving: true }
          : {}),
      ...(at.startsWith('record') ? { record: true } : {}),
    };
    void tick().then(() => el && goToField(el, at));
  });

  const typing = new Typing();
  let said = $state('');
  function keys(ev: KeyboardEvent) {
    if (isFieldsKey(ev)) ev.stopPropagation();
    if (ev.key !== 'Escape') return;
    const back = typing.back();
    if (!back) return;
    ev.preventDefault();
    said = back;
  }
</script>

{#if d}
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="setup"
    bind:this={el}
    onkeydown={keys}
    onbeforeinput={(ev) => {
      said = '';
      typing.begins(ev);
    }}
    onchange={() => typing.over()}
    onfocusin={() => typing.over()}
  >
    <div class="line">
      <Fold
        label="Setup"
        sum={whole ? '' : summary(d, (k) => inputName(plans.inputs, k, plans.values))}
        open={whole}
        onturn={() => (open = { ...open, setup: !whole })}
      />
      {#if whole}
        <label for="{uid}-name">Name</label>
        <input
          id="{uid}-name"
          class="mono"
          data-at="name"
          autocomplete="off"
          spellcheck="false"
          value={d.name}
          aria-invalid={e.refused?.at === 'name'}
          onchange={(ev) => {
            const name = ev.currentTarget.value.trim();
            void e.change((s) => ({ ...s, name }));
          }}
        />
        <span class="grow secondary" role="status">{said}</span>
        {#if e.waiting && !e.isNew}
          <button type="button" class="more" onclick={() => e.putBack()}>Put back the file’s</button>
        {/if}
        <button type="button" class="more" onclick={() => void e.remove()}>{e.isNew ? 'Discard' : 'Remove'}</button>
      {/if}
    </div>
    {#if e.refused && (e.refused.at === '' || e.refused.at === 'name')}
      <p class="why" role="alert">{e.refused.why}</p>
    {/if}
    {#if whole}
      {#if d.kind === 'study'}
        <StudySetup edit={e as unknown as PlanEdit<'study'>} {d} bind:open />
      {:else if d.kind === 'optimize'}
        <BestSetup edit={e as unknown as PlanEdit<'optimize'>} {d} />
      {:else if d.kind === 'reconcile'}
        <ReconcileSetup edit={e as unknown as PlanEdit<'reconcile'>} {d} />
      {:else}
        <DynamicSetup edit={e as unknown as PlanEdit<'dynamic'>} {d} bind:open />
      {/if}
    {/if}
  </div>
{:else}
  <p class="setup secondary">{plans.inputsWhy || (app.serviceState === 'ready' ? '' : 'Waiting for the service…')}</p>
{/if}

<style>
  .setup {
    display: flex;
    flex-direction: column;
    gap: var(--s3);
    max-width: calc(var(--page) + var(--field) * 1.6);
    padding: var(--s1) var(--s2) var(--s4);
  }
  .line {
    display: flex;
    align-items: center;
    gap: var(--s2);
    min-height: var(--row);
  }
  .line label {
    margin-left: var(--s6);
  }
  .line input {
    flex: 0 1 var(--sections);
    min-width: 0;
  }
  .grow {
    flex: 1;
  }
  [aria-invalid='true'] {
    border-color: var(--error);
  }
  .why {
    color: var(--error);
    overflow-wrap: anywhere;
  }
  p {
    margin: 0;
  }
</style>
