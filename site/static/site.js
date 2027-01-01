// What every page can do: search, say where you are in a long one, and join a stream
// in a drawing to its row in the table. Without it, the pages still read.
'use strict';
(() => {
  const root = document.currentScript.dataset.root;

  // ---- Search, over an index fetched the first time it's opened.
  const dialog = document.getElementById('search');
  const box = dialog.querySelector('input');
  const list = dialog.querySelector('ul');
  const find = document.getElementById('find');
  let index = null;
  let at = 0;
  find.hidden = false;

  async function open() {
    if (dialog.open) return;
    dialog.showModal();
    box.select();
    if (!index) {
      index = await fetch(`${root}search.json`)
        .then((r) => r.json())
        .catch(() => null);
      if (!index) return tell('The search couldn’t be loaded. Try again.');
      index = index.map(([title, to, where, text = '']) => ({ title, to, where, low: title.toLowerCase(), text }));
      show();
    }
  }
  function tell(words) {
    const p = document.createElement('p');
    p.textContent = words;
    const li = document.createElement('li');
    li.append(p);
    list.replaceChildren(li);
  }

  /** How well an entry answers: by a whole word of its title, a word's start, a part, or only in its text. */
  function score(e, words) {
    let sum = 0;
    for (const w of words) {
      const i = e.low.indexOf(w);
      if (i < 0) {
        if (!e.text.includes(w)) return 0;
        sum += e.where === 'Example' ? 1.5 : 0.5; // an example shows it at work
        continue;
      }
      const starts = i === 0 || /[\s._(]/.test(e.low[i - 1]);
      const ends = !/\w/.test(e.low[i + w.length] ?? ' ');
      sum += starts ? (ends ? 5 : 3) : 1;
    }
    return sum + 2 / (1 + e.low.length / 20);
  }
  function show() {
    const words = box.value.toLowerCase().split(/\s+/).filter(Boolean);
    at = 0;
    if (!words.length || !index) return list.replaceChildren();
    const found = index
      .map((e) => [score(e, words), e])
      .filter(([s]) => s)
      .sort((a, b) => b[0] - a[0])
      .slice(0, 12);
    if (!found.length) return tell(`Nothing here for “${box.value.trim()}”. Try one word of it.`);
    list.replaceChildren(
      ...found.map(([, e], i) => {
        const li = document.createElement('li');
        const a = document.createElement('a');
        const where = document.createElement('span');
        a.href = root + e.to;
        a.textContent = e.title;
        where.textContent = e.where;
        a.append(where);
        li.append(a);
        li.classList.toggle('on', i === 0);
        return li;
      }),
    );
  }
  function move(d) {
    const items = [...list.querySelectorAll('li')];
    if (!items.length) return;
    items[at]?.classList.remove('on');
    at = (at + d + items.length) % items.length;
    items[at].classList.add('on');
    items[at].scrollIntoView({ block: 'nearest' });
  }
  find.addEventListener('click', open);
  box.addEventListener('input', show);
  box.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      move(e.key === 'ArrowDown' ? 1 : -1);
    } else if (e.key === 'Enter') {
      list.querySelector('.on a')?.click();
    }
  });
  dialog.addEventListener('click', (e) => {
    if (e.target === dialog || e.target.closest('a')) dialog.close();
  });
  addEventListener('keydown', (e) => {
    const typing =
      /^(INPUT|TEXTAREA|SELECT)$/.test(document.activeElement?.tagName) && document.activeElement.type !== 'range';
    if ((e.key === '/' && !typing && !e.ctrlKey && !e.metaKey) || (e.key === 'k' && (e.ctrlKey || e.metaKey))) {
      e.preventDefault();
      open();
    }
  });

  // ---- A guide's contents: folded on a phone, and following the page beside it.
  const contents = document.querySelector('.contents');
  if (contents) {
    const narrow = matchMedia('(max-width: 860px)');
    const fold = () => (contents.open = !narrow.matches);
    fold();
    narrow.addEventListener('change', fold);
    const links = new Map([...contents.querySelectorAll('a')].map((a) => [decodeURIComponent(a.hash.slice(1)), a]));
    const heads = [...links.keys()].map((id) => document.getElementById(id)).filter(Boolean);
    let on = null;
    let due = false;
    const follow = () => {
      due = false;
      let now = heads[0];
      for (const h of heads) if (h.getBoundingClientRect().top < 120) now = h;
      const a = now && links.get(now.id);
      if (a === on) return;
      on?.classList.remove('on');
      a?.classList.add('on');
      on = a;
      const ul = a?.closest('ul');
      if (ul && !narrow.matches) ul.scrollTop = a.offsetTop - ul.offsetTop - ul.clientHeight / 2;
    };
    addEventListener(
      'scroll',
      () => {
        if (!due) requestAnimationFrame(follow);
        due = true;
      },
      { passive: true },
    );
    follow();
  }

  // ---- An example: a stream in the drawing and its row in the table are one thing.
  const parts = document.querySelectorAll('[data-stream]');
  for (const el of parts) {
    const same = [...parts].filter((p) => p.dataset.stream === el.dataset.stream);
    const light = (on) => () => same.forEach((p) => p.classList.toggle('on', on));
    el.addEventListener('pointerenter', light(true));
    el.addEventListener('pointerleave', light(false));
  }

  // ---- The reader's own system first, on the download page.
  const mine = /Linux/.test(navigator.userAgent) && !/Android/.test(navigator.userAgent) ? 'linux' : 'windows';
  const own = document.querySelector(`[data-os=${mine}]`);
  own?.parentElement.prepend(own);
})();
