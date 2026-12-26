<script lang="ts">
  // The field at a popup's head that narrows its list, and holds the keys: the
  // rows are chosen among without leaving it.
  import { tick } from 'svelte';
  import Icon from '../Icon.svelte';
  let {
    value = $bindable(''),
    label,
    list,
    active,
  }: { value?: string; label: string; list: string; active: string | undefined } = $props();
  // Once the popup is in its place in the page, which moving there would lose;
  // not scrolled to: it's in front already.
  const focused = (el: HTMLInputElement) => void tick().then(() => el.focus({ preventScroll: true }));
</script>

<div class="search">
  <Icon name="search" />
  <input
    autocomplete="off"
    spellcheck="false"
    placeholder={label}
    aria-label={label}
    role="combobox"
    aria-expanded="true"
    aria-controls={list}
    aria-activedescendant={active}
    bind:value
    use:focused
  />
</div>

<style>
  .search {
    flex: none;
    display: flex;
    align-items: center;
    gap: var(--s1);
    height: var(--button);
    padding: 0 var(--s2);
    border-bottom: var(--line) solid var(--rule);
    color: var(--text-2);
  }
  input {
    flex: 1;
    min-width: 0;
    border: 0;
    padding: 0;
    outline: none;
  }
</style>
