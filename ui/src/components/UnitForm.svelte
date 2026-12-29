<script lang="ts">
  // A unit's form beside it on the diagram (the owner's review of
  // 2026-12-23): its connections and every setting its type takes, opened at
  // every click on the unit, by Enter, and as it's dropped. Each field is an
  // edit of the file as it's left (D5), undone like any other; a ring marks
  // what the unit can't solve without, and nothing else waits on it.
  import { onDestroy, tick, untrack } from 'svelte';
  import type { App } from '../app.svelte';
  import type { Doc } from '../lib/documents';
  import type { SheetPort } from '../lib/diagram';
  import { isFieldsKey } from '../lib/keys';
  import { typeNames } from '../lib/symbols';
  import { Typing } from '../lib/typing';
  import {
    forms,
    holds,
    modelNames,
    needed,
    sectionKeys,
    setOps,
    shownFields,
    type FormSection,
  } from '../lib/unitform';
  import { freedoms, specsOf } from '../lib/columnform';
  import { text } from '../lib/basis';
  import { UnitEdit } from '../unitedit.svelte';
  import ConnectionsPart from './form/ConnectionsPart.svelte';
  import FormField from './form/FormField.svelte';
  import FormRow from './form/FormRow.svelte';
  import Icon from './Icon.svelte';
  import Mark from './Mark.svelte';

  let {
    app,
    doc,
    name,
    focus,
    key = '',
    x,
    y,
    room,
    w = $bindable(0),
    h = $bindable(0),
    onmove,
    onfeed,
    onclose,
  }: {
    app: App;
    doc: Doc;
    name: string;
    /** Opened by a drop or a key: its first field still needed takes the focus. */
    focus: boolean;
    /** The setting to go to, where Messages asked for one. */
    key?: string;
    x: number;
    y: number;
    /** The view's height, px: a form taller than it scrolls inside. */
    room: number;
    w?: number;
    h?: number;
    /** Dragged by its head, by this much. */
    onmove: (dx: number, dy: number) => void;
    onfeed: (port: SheetPort) => void;
    onclose: () => void;
  } = $props();

  // One per unit shown: the diagram keys the form by its unit's name.
  // svelte-ignore state_referenced_locally
  const edit = new UnitEdit(app, doc.uri, name);
  onDestroy(() => (edit.closed = true));
  $effect(() => {
    const v = doc.version;
    if (app.serviceState !== 'ready') return;
    // At once as it opens, and after a change once the typing pauses.
    const t = setTimeout(() => void edit.read(v), untrack(() => edit.values) ? 60 : 0);
    return () => clearTimeout(t);
  });

  const plans = $derived(app.plansOf(doc.uri));
  $effect(() => {
    void plans.state;
    const t = setTimeout(
      () => void plans.inputsOf(name).then((i) => (edit.inputs = i)),
      untrack(() => edit.inputs.length) ? 60 : 0,
    );
    return () => clearTimeout(t);
  });

  const uid = $props.id();
  const type = $derived(edit.unit?.type ?? '');
  const sections = $derived(forms[type] ?? []);
  const models = $derived(modelNames(edit.values));
  /** The folded sections opened or closed by hand; else one opens for what it holds. */
  let turned = $state<Record<string, boolean>>({});
  const isOpen = (s: FormSection) =>
    !s.folded || (turned[s.label] ?? (holds(s, edit.table) || s.fields.some((f) => needed(f, edit.lacks))));

  let form: HTMLDivElement | undefined = $state();
  let went = false;
  $effect(() => {
    // Once its fields are there, and the service has said what it lacks.
    if (went || !form || !edit.table || !edit.unit || doc.checked !== doc.version) return;
    went = true;
    // The setting asked for may be in a section that's folded: that opens for it.
    const its = key ? sections.find((s) => s.folded && sectionKeys(s).includes(key)) : undefined;
    if (its) turned[its.label] = true;
    if (focus || key) void tick().then(toField);
  });
  function toField() {
    const fields = 'input:not(:disabled), select:not(:disabled)';
    const ring = [...(form?.querySelectorAll<HTMLElement>('.row') ?? [])].filter((r) => r.querySelector('.need svg'));
    // One of several ways to give a setting is a row by the setting's name.
    const way = sections
      .flatMap((s) => s.fields)
      .find((f) => f.kind === 'oneof' && f.options.some((o) => o.key === key));
    const at = way?.kind === 'oneof' ? way.label : key;
    const asked = key
      ? form?.querySelector<HTMLElement>(`[data-at="${CSS.escape(at)}"], [data-at="port.${CSS.escape(at)}"]`)
      : null;
    // A one-of's number, not the choice of which it is.
    const row = asked ?? ring[0];
    const f =
      row?.querySelector<HTMLElement>(`.control :is(${fields})`) ??
      row?.querySelector<HTMLElement>(fields) ??
      form?.querySelector<HTMLElement>(fields);
    f?.focus();
  }

  const typing = new Typing();
  /** What Esc put back, said until something else is typed (the owner, 2026-12-25). */
  let said = $state('');
  function types(e: InputEvent) {
    said = '';
    typing.begins(e);
  }

  function keys(e: KeyboardEvent) {
    if (isFieldsKey(e)) e.stopPropagation();
    if (e.key === 'Escape') {
      e.preventDefault();
      // In a field with something typed Esc drops that, and says so; in any other it closes the form.
      const back = typing.back();
      if (back) said = back;
      else onclose();
    }
  }

  let held: { x: number; y: number } | null = null;
  function hold(e: PointerEvent) {
    if (e.button !== 0 || (e.target as Element).closest('button')) return;
    held = { x: e.clientX, y: e.clientY };
    (e.currentTarget as Element).setPointerCapture(e.pointerId);
  }
  function drag(e: PointerEvent) {
    if (!held) return;
    onmove(e.clientX - held.x, e.clientY - held.y);
    held = { x: e.clientX, y: e.clientY };
  }
</script>

{#if edit.table && edit.unit}
  <div
    class="form"
    class:wide={type === 'column'}
    role="dialog"
    aria-label="{name}'s settings"
    tabindex="-1"
    style:left="{x}px"
    style:top="{y}px"
    style:max-height="{room}px"
    bind:this={form}
    bind:offsetWidth={w}
    bind:offsetHeight={h}
    onkeydown={keys}
    onbeforeinput={types}
    onchange={() => typing.over()}
    onfocusin={() => typing.over()}
    onpointerdown={(e) => e.stopPropagation()}
    onpointerup={(e) => e.stopPropagation()}
    onwheel={(e) => e.stopPropagation()}
  >
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div
      class="head"
      onpointerdown={hold}
      onpointermove={drag}
      onpointerup={() => (held = null)}
      onpointercancel={() => (held = null)}
    >
      <b>{name}</b>
      <span class="secondary">{typeNames[type] ?? type}</span>
      <button type="button" class="icon" title="Close (Esc)" onclick={onclose}>
        <Icon name="close" label="Close" />
      </button>
    </div>
    <div class="body">
      <section>
        <h3 class="label">Connections</h3>
        <ConnectionsPart {edit} {onfeed} />
      </section>
      {#each sections as s (s.label)}
        {@const fields = shownFields(s, edit.table)}
        {#if fields.length}<section>
            {#if s.folded}
              <button
                type="button"
                class="fold"
                aria-expanded={isOpen(s)}
                onclick={() => (turned[s.label] = !isOpen(s))}
              >
                <span class="turn" class:open={isOpen(s)}><Icon name="right" /></span>{s.label}
              </button>
            {:else}
              <h3 class="label">
                {s.label}{#if type === 'column' && s.label === 'Specifications'}<span class="count">
                    {freedoms(edit.table) ? `${specsOf(edit.table).length} of ${freedoms(edit.table)}` : ''}
                  </span>{/if}
              </h3>
            {/if}
            {#if isOpen(s)}
              {#each fields as f, i (i)}<FormField {edit} field={f} />{/each}
              {#if s.note}<p class="secondary note">{s.note}</p>{/if}
            {/if}
          </section>{/if}
      {/each}
      {#if models.length}
        <section>
          <h3 class="label">Property model</h3>
          <FormRow {edit} at="model" label="Model" id="{uid}-model">
            <select
              id="{uid}-model"
              class="model"
              value={text(edit.table.model)}
              onchange={(e) => {
                const list = e.currentTarget;
                const v = list.value;
                void edit.run(
                  'model',
                  () => setOps(name, edit.table, 'model', v || null),
                  () => (list.value = text(edit.table?.model)),
                );
              }}
            >
              <option value="">The flowsheet's</option>
              {#each models as m (m)}<option value={m}>{m}</option>{/each}
            </select>
          </FormRow>
        </section>
      {/if}
    </div>
    {#if said}<div class="foot" role="status">{said}</div>{/if}
    {#if edit.lacks.length}
      <div class="foot"><Mark state="incomplete" word="Needed" /> Needed before it solves</div>
    {/if}
  </div>
{/if}

<style>
  .form {
    position: absolute;
    z-index: 2;
    width: var(--form);
    display: flex;
    flex-direction: column;
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    user-select: text;
  }
  .wide {
    width: var(--form-wide);
  }
  .head {
    display: flex;
    align-items: center;
    gap: var(--s2);
    flex: none;
    padding: 0 var(--s1) 0 var(--s3);
    height: var(--button);
    background: var(--bg-chrome);
    border-bottom: var(--line) solid var(--rule);
    cursor: move;
    user-select: none;
    touch-action: none;
  }
  .head b {
    font-weight: 600;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .head .icon {
    margin-left: auto;
    flex: none;
  }
  .body {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    padding: var(--s3);
    display: flex;
    flex-direction: column;
    gap: var(--s3);
  }
  section {
    display: flex;
    flex-direction: column;
    gap: var(--s1);
  }
  h3 {
    margin: 0;
  }
  .note {
    margin: 0;
  }
  .count {
    margin-left: var(--s2);
    font-weight: 400;
    text-transform: none;
    letter-spacing: 0;
  }
  .fold {
    justify-content: flex-start;
    height: var(--row);
    padding: 0;
    gap: var(--s1);
    color: var(--text-2);
  }
  .turn {
    display: inline-flex;
  }
  .turn.open {
    transform: rotate(90deg);
  }
  .model {
    flex: 1;
    min-width: 0;
  }
  .foot {
    flex: none;
    display: flex;
    align-items: center;
    gap: var(--s2);
    padding: 0 var(--s3) var(--s3);
    color: var(--text-2);
    font-size: var(--text-xs);
  }
</style>
