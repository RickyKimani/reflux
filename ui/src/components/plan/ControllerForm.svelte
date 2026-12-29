<script lang="ts">
  // A controller's form on the diagram (M13 step 17): what it reads and holds,
  // what it moves for that, and its tuning. Each field is an edit of the file
  // once the whole can be one, as a specification's are.
  import {
    amountText,
    gainWords,
    inputAt,
    inputName,
    inputUnits,
    offered,
    timeUnits,
    withAmount,
    withInput,
    withReads,
    withUnit,
    type Amount,
    type ControllerDraft,
  } from '../../lib/planform';
  import { displayUnit, formatNumber } from '../../lib/format';
  import { shownQuantity } from '../../lib/unitform';
  import AmountInput from './AmountInput.svelte';
  import ExpressionField from './ExpressionField.svelte';
  import ExpressionSaid from './ExpressionSaid.svelte';
  import InputPick from './InputPick.svelte';
  import Need from './Need.svelte';
  import PlanFrame, { type Framed } from './PlanFrame.svelte';

  let { w = $bindable(0), h = $bindable(0), ...framed }: Framed = $props();
  const { app, doc, name } = $derived(framed);

  const uid = $props.id();
  const plans = $derived(app.plansOf(doc.uri));
  const e = $derived(plans.of('controller', name));
  const d = $derived(e.shown);
  const moved = $derived(d ? inputAt(plans.inputs, d.moves) : null);
  const units = $derived(inputUnits(moved?.input ?? null, plans.units, app.unitChoices));
  const reading = $derived(d ? plans.reading(d.reads) : null);
  /** What it's held at, and its instrument's range, may be in any unit of what it reads. */
  const of = $derived(offered(reading?.reads ? reading.units : [], d?.set.unit ?? ''));
  const listed = (u: string[]) => (u.length > 1 || u[0] ? u : []);
  const need = $derived(new Set(e.needs));
  const refused = $derived(e.refused);
  const unread = $derived(d?.reads.trim() && reading && !reading.reads ? reading.why : '');
  const now = $derived(
    reading?.reads && reading.shown.value !== null
      ? [formatNumber(reading.shown.value, app.settings.figures), displayUnit(reading.shown.unit)]
          .filter(Boolean)
          .join(' ')
      : '',
  );
  /** A valve opens and closes; anything else a controller moves goes up and down. */
  const opens = $derived(moved?.input.path === 'opening');
  const gain = $derived(d ? gainWords(d, opens ? 'the valve' : 'it') : '');
  const change = (to: (d: ControllerDraft) => ControllerDraft) => void e.change(to);
  const times = [
    ['integral', 'Integral time', 'none'],
    ['derivative', 'Derivative time', 'none'],
    ['lag', 'Its instrument lags', 'not at all'],
  ] as const;
</script>

{#snippet why(at: string)}
  {#if refused?.at === at}<p class="why" role="alert">{refused.why}</p>{/if}
{/snippet}

{#snippet pair(
  ends: ['lo' | 'low', 'hi' | 'high'],
  label: string,
  word: string,
  u: string[],
  labels: [string, string],
  pure: boolean,
)}
  {@const [a, b] = ends}
  {@const both = displayUnit(d?.[a].unit ?? '') === displayUnit(d?.[b].unit ?? '')}
  <div class="row">
    <label for="{uid}-{a}">{label}</label>
    <span class="control">
      {#each [a, b] as const as k, i (k)}
        {#if i}<span>{word}</span>{/if}
        <AmountInput
          id="{uid}-{k}"
          at={k}
          amount={d?.[k] as Amount}
          units={u}
          bare={i === 0 && both}
          label={labels[i] ?? ''}
          hint={pure ? String(i) : ''}
          invalid={refused?.at === a}
          onnumber={(x) => change((s) => withAmount(s, ends, k, x))}
          onunit={(x) => change((s) => withUnit(s, ends, k, x))}
        />
      {/each}
    </span>
    <Need need={need.has(a) || need.has(b)} />
  </div>
  {@render why(a)}
{/snippet}

{#if d}
  <PlanFrame {...framed} edit={e} name={d.name} unread={!!unread} bind:w bind:h>
    <section>
      <h3 class="label">Holds</h3>
      <div class="row">
        <label for="{uid}-reads">What it reads</label>
        <span class="control">
          <ExpressionField
            {plans}
            id="{uid}-reads"
            value={d.reads}
            at="reads"
            label="What it reads"
            invalid={!!unread || refused?.at === 'reads'}
            onwrite={(text, own) => e.change((s) => withReads(s, text, own))}
          />
        </span>
        <Need need={need.has('reads')} />
      </div>
      {#if unread}<p class="why" role="alert">{unread}</p>
      {:else if refused?.at === 'reads'}{@render why('reads')}
      {:else if d.reads.trim()}<ExpressionSaid {reading} />{/if}
      <div class="row">
        <label for="{uid}-set">Set point</label>
        <span class="control">
          <AmountInput
            id="{uid}-set"
            at="set"
            amount={d.set}
            units={listed(of)}
            label="Set point"
            invalid={refused?.at === 'set'}
            onnumber={(set) => change((s) => ({ ...s, set }))}
            onunit={(unit) => change((s) => ({ ...s, set: { ...s.set, unit } }))}
          />
        </span>
        <Need need={need.has('set')} />
      </div>
      {#if refused?.at === 'set'}{@render why('set')}
      {:else if now}<p class="secondary">{now} at the last solve.</p>{/if}
    </section>
    <section>
      <h3 class="label">By moving</h3>
      <div class="row">
        <span>What it moves</span>
        <span class="control">
          <InputPick
            {plans}
            key={d.moves}
            at="moves"
            label="What it moves"
            use="move"
            own={e.name}
            invalid={refused?.at === 'moves'}
            onpick={(i) => change((s) => withInput(s, i, plans.input(s.moves)))}
          />
        </span>
        <Need need={need.has('moves')} />
      </div>
      {@render why('moves')}
      <div class="row">
        <label for="{uid}-action">As the reading rises</label>
        <span class="control">
          <select
            id="{uid}-action"
            data-at="action"
            value={d.action}
            onchange={(ev) => {
              const action = ev.currentTarget.value as ControllerDraft['action'];
              change((s) => ({ ...s, action }));
            }}
          >
            {#if !d.action}<option value="">Choose…</option>{/if}
            <option value="direct">{opens ? 'it opens' : 'it goes up'}</option>
            <option value="reverse">{opens ? 'it closes' : 'it goes down'}</option>
          </select>
        </span>
        <Need need={need.has('action')} />
      </div>
      {@render why('action')}
      {@render pair(['lo', 'hi'], 'Between', 'and', units, ['The least', 'The most'], opens)}
      {#if moved}
        <p class="secondary">
          {inputName(plans.inputs, d.moves, plans.values)} is {amountText(shownQuantity(moved.input.text))} in the file.
        </p>
      {/if}
    </section>
    <section>
      <h3 class="label">Tuning</h3>
      <div class="row">
        <label for="{uid}-gain">Gain</label>
        <span class="control">
          <AmountInput
            id="{uid}-gain"
            at="gain"
            amount={{ text: d.gain, unit: '' }}
            units={[]}
            label="Gain"
            invalid={refused?.at === 'gain'}
            onnumber={(n) => change((s) => ({ ...s, gain: n.text }))}
            onunit={() => {}}
          />
        </span>
        <Need need={need.has('gain')} />
      </div>
      {@render why('gain')}
      {#each times as [k, label, hint] (k)}
        <div class="row">
          <label for="{uid}-{k}">{label}</label>
          <span class="control">
            <AmountInput
              id="{uid}-{k}"
              at={k}
              amount={d[k]}
              units={timeUnits}
              {hint}
              {label}
              invalid={refused?.at === k}
              onnumber={(x) => change((s) => ({ ...s, [k]: x }))}
              onunit={(unit) => change((s) => ({ ...s, [k]: { ...s[k], unit } }))}
            />
          </span>
          <Need need={need.has(k)} />
        </div>
        {@render why(k)}
      {/each}
      {@render pair(
        ['low', 'high'],
        'Instrument’s range',
        'to',
        listed(of),
        ['The least its instrument reads', 'The most its instrument reads'],
        !!reading?.reads && reading.units.includes(''),
      )}
      {#if gain}<p class="secondary">{gain}</p>{/if}
    </section>
  </PlanFrame>
{/if}

<style>
  section {
    display: flex;
    flex-direction: column;
    gap: var(--s1);
  }
  h3,
  p {
    margin: 0;
  }
  .row {
    display: grid;
    grid-template-columns: calc(var(--s6) * 5.5) minmax(0, 1fr) var(--icon);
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
  .control select {
    flex: 1;
    min-width: 0;
  }
  .why {
    color: var(--error);
    overflow-wrap: anywhere;
  }
</style>
