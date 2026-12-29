<script lang="ts" module>
  import type { App } from '../../app.svelte';
  import type { Doc } from '../../lib/documents';
  /** Where a form is on the diagram, and what it's told. */
  export interface Framed {
    app: App;
    doc: Doc;
    name: string;
    /** Opened by a key or as a new one: its first field still needed takes the keys. */
    focus: boolean;
    x: number;
    y: number;
    /** The view's height, px: a form taller than it scrolls inside. */
    room: number;
    w?: number;
    h?: number;
    /** Dragged by its head, by this much. */
    onmove: (dx: number, dy: number) => void;
    onclose: () => void;
  }
</script>

<script lang="ts">
  // The frame of a form on the diagram of something with no block of its own,
  // a specification or a controller (M15's D7, M13 step 17): its head, dragged
  // by, its name, and at its foot what it waits for and the way back.
  import { tick, untrack, type Snippet } from 'svelte';
  import { goToField } from '../../lib/goto';
  import { isFieldsKey } from '../../lib/keys';
  import { planWords } from '../../lib/planform';
  import { Typing } from '../../lib/typing';
  import type { PlanEdit } from '../../plans.svelte';
  import Icon from '../Icon.svelte';
  import Mark from '../Mark.svelte';
  import Need from './Need.svelte';

  let {
    edit: e,
    name,
    focus,
    x,
    y,
    room,
    w = $bindable(0),
    h = $bindable(0),
    onmove,
    onclose,
    unread,
    children,
  }: Omit<Framed, 'app' | 'doc'> & {
    edit: PlanEdit<'spec'> | PlanEdit<'controller'>;
    /** An expression of it doesn't read, and says so itself. */
    unread: boolean;
    children: Snippet;
  } = $props();

  const uid = $props.id();
  const words = $derived(planWords[e.kind]);
  const need = $derived(new Set(e.needs));
  const refused = $derived(e.refused);

  let form: HTMLDivElement | undefined = $state();
  let went = -1;
  $effect(() => {
    const to = e.wanted;
    if (!form) return;
    if (went < 0) {
      went = to?.seq ?? 0;
      if (focus)
        void tick().then(
          () =>
            form &&
            goToField(
              form,
              untrack(() => e.needs[0] ?? ''),
            ),
        );
    } else if (to && to.seq !== went) {
      went = to.seq;
      void tick().then(() => form && goToField(form, to.at));
    }
  });
  const typing = new Typing();
  let said = $state('');
  function keys(ev: KeyboardEvent) {
    if (isFieldsKey(ev)) ev.stopPropagation();
    if (ev.key !== 'Escape') return;
    ev.preventDefault();
    const back = typing.back();
    if (back) said = back;
    else onclose();
  }
  let from: { x: number; y: number } | null = null;
  function hold(ev: PointerEvent) {
    if (ev.button !== 0 || (ev.target as Element).closest('button')) return;
    from = { x: ev.clientX, y: ev.clientY };
    (ev.currentTarget as Element).setPointerCapture(ev.pointerId);
  }
  function drag(ev: PointerEvent) {
    if (!from) return;
    onmove(ev.clientX - from.x, ev.clientY - from.y);
    from = { x: ev.clientX, y: ev.clientY };
  }
</script>

<div
  class="form"
  role="dialog"
  aria-label="{name.trim() || e.name}, {words.lower}"
  tabindex="-1"
  style:left="{x}px"
  style:top="{y}px"
  style:max-height="{room}px"
  bind:this={form}
  bind:offsetWidth={w}
  bind:offsetHeight={h}
  onkeydown={keys}
  onbeforeinput={(ev) => {
    said = '';
    typing.begins(ev);
  }}
  onchange={() => typing.over()}
  onfocusin={() => typing.over()}
  onpointerdown={(ev) => ev.stopPropagation()}
  onpointerup={(ev) => ev.stopPropagation()}
  onwheel={(ev) => ev.stopPropagation()}
>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="head"
    onpointerdown={hold}
    onpointermove={drag}
    onpointerup={() => (from = null)}
    onpointercancel={() => (from = null)}
  >
    <b>{name.trim() || e.name}</b>
    <span class="secondary">{words.one}</span>
    <button type="button" class="icon" title="Close (Esc)" onclick={onclose}>
      <Icon name="close" label="Close" />
    </button>
  </div>
  <div class="body">
    <section>
      <div class="row">
        <label for="{uid}-name">Name</label>
        <input
          id="{uid}-name"
          class="mono"
          data-at="name"
          autocomplete="off"
          spellcheck="false"
          value={name}
          aria-invalid={refused?.at === 'name'}
          onchange={(ev) => {
            const v = ev.currentTarget.value.trim();
            void (e as PlanEdit<'spec'>).change((s) => ({ ...s, name: v }));
          }}
        />
        <Need need={need.has('name')} />
      </div>
      {#if refused?.at === 'name'}<p class="why" role="alert">{refused.why}</p>{/if}
    </section>
    {@render children()}
    {#if refused?.at === ''}<p class="why" role="alert">{refused.why}</p>{/if}
  </div>
  <div class="foot" role="status">
    {#if said}{said}
    {:else if e.waiting && need.size}
      <Mark state="incomplete" word="Needed" /> Needed before {e.isNew ? 'it goes' : 'the change goes'} in the file
    {:else if e.waiting && (refused || unread)}The file is as it was.{/if}
    <span class="grow"></span>
    {#if e.waiting && !e.isNew}
      <button type="button" class="more" onclick={() => e.putBack()}>Put back the file’s</button>
    {/if}
    <button type="button" class="more" onclick={() => void e.remove()}>{e.isNew ? 'Discard' : 'Remove'}</button>
  </div>
</div>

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
  p {
    margin: 0;
  }
  .row {
    display: grid;
    grid-template-columns: calc(var(--s6) * 3) minmax(0, 1fr) var(--icon);
    align-items: center;
    gap: 0 var(--s2);
    min-height: var(--row);
  }
  .row input {
    min-width: 0;
  }
  .why {
    color: var(--error);
    overflow-wrap: anywhere;
  }
  [aria-invalid='true'] {
    border-color: var(--error);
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
  .grow {
    flex: 1;
  }
</style>
