<script lang="ts">
  // An expression over the flowsheet's variables: typed, its names finished as
  // they're typed, or chosen by the button at its end (D9). reflux says what
  // it is once it's left (D11): what units its value may be compared in, or
  // why it doesn't read.
  import { tick } from 'svelte';
  import type { Plans } from '../../plans.svelte';
  import { finished, putIn, scopeFinishes, typedAt, variableFinishes, type Finish, type Typed } from '../../lib/naming';
  import { dropped } from '../../lib/place';
  import { pointer } from '../../lib/pointer';
  import Icon from '../Icon.svelte';
  import VariablePicker from './VariablePicker.svelte';
  let {
    plans,
    value,
    at,
    label,
    id = undefined,
    hint = 'Choose or type…',
    invalid = false,
    onfocus = () => {},
    onwrite,
  }: {
    plans: Plans;
    value: string;
    at: string;
    label: string;
    id?: string;
    hint?: string;
    invalid?: boolean;
    onfocus?: () => void;
    /** Written, with the units its value may be in; null where it doesn't read. */
    onwrite: (text: string, units: string[] | null) => unknown;
  } = $props();

  const uid = $props.id();
  let field: HTMLInputElement | undefined = $state();
  let picking = $state(false);

  // Asked again as the text and the last solve change: its value moves with them.
  $effect(() => {
    void plans.state;
    if (value.trim()) void plans.ask(value);
  });

  // --- written ---

  let sent: string | null = null;
  $effect(() => {
    void value;
    sent = null;
  });
  function write() {
    const text = field?.value.trim() ?? '';
    if (text === (sent ?? value)) return;
    sent = text;
    const going = (async () => {
      const r = text ? await plans.ask(text) : null;
      await onwrite(text, r?.reads && 'units' in r ? r.units : null);
    })();
    plans.app.onItsWay(plans.uri, going);
  }

  // --- finishing a name ---

  let typed: Typed | null = null;
  let list = $state.raw<Finish[]>([]);
  let row = $state(0);
  let turn = 0;
  const place = $derived.by(() => {
    if (!list.length || !field) return null;
    const r = field.getBoundingClientRect();
    return dropped(
      { l: r.left, r: r.right, t: r.top, b: r.bottom },
      { w: r.width, h: (list.length + 0.5) * r.height },
      { w: innerWidth, h: innerHeight },
    );
  });
  function shut() {
    turn++;
    list = [];
  }
  async function offer() {
    const mine = ++turn;
    const t = field ? typedAt(field.value, field.selectionStart ?? 0) : null;
    let found: Finish[] = [];
    if (t) {
      try {
        const scopes = await plans.scopes();
        if (t.of === null) found = scopeFinishes(t, scopes);
        else if (scopes.some((s) => s.name === t.of)) {
          const v = await plans.variables(t.of);
          found = variableFinishes(t, [...v.plain, ...v.families.flatMap((f) => f.members)]);
        }
      } catch {
        // A stopped service: typing goes on without it.
      }
    }
    if (mine !== turn) return;
    typed = t;
    list = found;
    row = 0;
  }
  function take(f: Finish | undefined) {
    if (!f || !typed || !field) return;
    const to = finished(field.value, typed, f);
    field.value = to.text;
    field.setSelectionRange(to.caret, to.caret);
    if (f.more) void offer();
    else shut();
  }
  /** A name finished by its list isn't typed, so the browser tells of no change: told here. */
  function tell() {
    if (field && field.value.trim() !== (sent ?? value)) field.dispatchEvent(new Event('change', { bubbles: true }));
  }
  function keys(e: KeyboardEvent) {
    if (!list.length) {
      if (e.key === 'Enter') tell();
      return;
    }
    if (e.key === 'ArrowDown') row = (row + 1) % list.length;
    else if (e.key === 'ArrowUp') row = (row + list.length - 1) % list.length;
    else if (e.key === 'Enter' || (e.key === 'Tab' && !e.shiftKey)) take(list[row]);
    else if (e.key === 'Escape') shut();
    else return;
    e.preventDefault();
    e.stopPropagation();
  }

  // --- choosing one ---

  let caret = 0;
  function pick(text: string) {
    picking = false;
    if (!field) return;
    const to = putIn(field.value, caret, text);
    field.value = to.text;
    field.focus();
    field.setSelectionRange(to.caret, to.caret);
    field.dispatchEvent(new Event('change', { bubbles: true }));
  }
  function portal(node: HTMLElement) {
    document.body.appendChild(node);
    return { destroy: () => node.remove() };
  }
</script>

<span class="expr">
  <input
    {id}
    data-at={at}
    autocomplete="off"
    spellcheck="false"
    {value}
    placeholder={hint}
    role="combobox"
    aria-label={label}
    aria-autocomplete="list"
    aria-expanded={list.length > 0}
    aria-controls="{uid}-list"
    aria-activedescendant={list.length ? `${uid}-${row}` : undefined}
    aria-invalid={invalid}
    bind:this={field}
    {onfocus}
    oninput={(e) => {
      // Put back by Esc, or by a script: nobody is typing a name.
      if (e.isTrusted) void offer();
      else shut();
    }}
    onkeydown={keys}
    onchange={write}
    onblur={() => {
      shut();
      tell();
    }}
  />
  <button
    type="button"
    title="Choose a variable"
    aria-label="Choose a variable"
    aria-haspopup="dialog"
    aria-expanded={picking}
    onclick={() => {
      caret = field?.selectionEnd ?? field?.value.length ?? 0;
      picking = true;
    }}
  >
    <Icon name="down" />
  </button>
</span>
{#if picking && field}
  <VariablePicker
    {plans}
    anchor={field}
    onpick={pick}
    onclose={() => {
      picking = false;
      void tick().then(() => field?.focus());
    }}
  />
{/if}
{#if place}
  <div
    class="finish"
    id="{uid}-list"
    role="listbox"
    aria-label="Names"
    use:portal
    style:left="{place.x}px"
    style:top="{place.y}px"
  >
    {#each list as f, i (f.text)}
      <button
        type="button"
        class="item"
        class:on={i === row}
        id="{uid}-{i}"
        role="option"
        aria-selected={i === row}
        tabindex="-1"
        onpointerdown={(e) => {
          // The field keeps the keys: a press on its list isn't leaving it.
          e.preventDefault();
          take(f);
        }}
        onpointermove={(e) => {
          if (pointer.moved(e)) row = i;
        }}
      >
        <span class="mono">{f.text}</span><span class="secondary">{f.words}</span>
      </button>
    {/each}
  </div>
{/if}

<style>
  .expr {
    flex: 1;
    display: flex;
    min-width: 0;
  }
  input {
    flex: 1;
    min-width: 0;
    font-family: var(--font-mono);
    border-right: 0;
    border-radius: var(--radius) 0 0 var(--radius);
  }
  input::placeholder {
    font-family: var(--font-ui);
  }
  .expr button {
    flex: none;
    height: var(--row);
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: 0 var(--radius) var(--radius) 0;
  }
  [aria-invalid='true'],
  [aria-invalid='true'] + button {
    border-color: var(--error);
  }
  .finish {
    position: fixed;
    z-index: 5;
    min-width: calc(var(--form) - var(--s6));
    padding: var(--s1) 0;
    background: var(--bg);
    border: var(--line) solid var(--rule-strong);
    border-radius: var(--radius);
    user-select: none;
  }
  .item {
    display: flex;
    width: 100%;
    height: var(--row);
    border-radius: 0;
    justify-content: flex-start;
    gap: var(--s4);
    padding: 0 var(--s2);
    white-space: nowrap;
  }
  .item .secondary {
    margin-left: auto;
  }
  .item:hover {
    background: transparent;
  }
  .item.on {
    background: var(--accent-bg);
  }
</style>
