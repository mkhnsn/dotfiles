// The page is complete without this file. It adds search, the keyboard picture and link copying.
// The page's own ids end in _, which a section's id can't.
const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
// Some browsers block storage (private windows, embedded pages): carry on without it.
const store = {
  get(k) { try { return localStorage.getItem('sheets.' + k); } catch { return null; } },
  set(k, v) { try { localStorage.setItem('sheets.' + k, v); } catch {} },
};
store.set('page', document.body.dataset.page);
try { navigator.serviceWorker?.register('../sw.js').catch(() => {}); } catch {}

// ---- Find a command, Essentials only ----
const find = $('#find_'), essential = $('#essential_'), none = $('#none_');
function filter() {
  const words = find.value.toLowerCase().split(/\s+/).filter(Boolean);
  let shown = 0;
  for (const section of $$('.sheet section')) {
    let any = 0;
    for (const row of section.querySelectorAll('.row')) {
      row.hidden = !(words.every(w => row.dataset.find.includes(w)) && (!essential?.checked || 'essential' in row.dataset));
      any += !row.hidden;
    }
    section.hidden = !any;
    shown += any;
  }
  none.hidden = shown > 0;
  none.textContent = shown ? '' : words.length ? `No commands match “${find.value.trim()}”.` : 'Nothing here is marked essential.';
}
find.addEventListener('input', filter);
essential?.addEventListener('change', filter);
filter(); // the browser may have kept the last search

// ---- Links: click to copy ----
const site = $('.link').href;
function showLink() {
  const id = location.hash.slice(1); // section ids need no decoding
  const url = $$('.sheet section').some(s => s.id === id) ? `${site}#${id}` : site;
  $('.link').href = $('.link').textContent = url;
}
addEventListener('hashchange', showLink);
showLink();

async function copy(a, url) {
  if (a.dataset.busy) return;
  a.dataset.busy = 1;
  const text = a.textContent;
  let done;
  try { await navigator.clipboard.writeText(url); done = true; } catch {}
  a.textContent = done ? 'Copied' : url;
  a.classList.toggle('copied', !!done);
  const back = () => { a.textContent = text; a.classList.remove('copied'); delete a.dataset.busy; };
  $('#said_').textContent = done ? 'Link copied' : 'Copying is blocked. The link is selected.';
  setTimeout(() => $('#said_').textContent = '', 2000);
  if (done) return setTimeout(back, 2000);
  getSelection().selectAllChildren(a); // to copy by hand; a click, Esc or moving on puts the name back
  const over = new AbortController(), {signal} = over, end = () => { over.abort(); back(); };
  setTimeout(() => {
    addEventListener('pointerdown', end, {signal});
    addEventListener('keydown', e => { if (e.key === 'Escape') end(); }, {signal});
    addEventListener('focusin', end, {signal}); // following the link already took focus off it
  });
}
document.addEventListener('click', e => {
  if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return; // open it in a new tab, as usual
  const heading = e.target.closest('h2 a'), link = e.target.closest('.link');
  if (heading) copy(heading, site + heading.hash); // and the browser goes to the section
  if (link) { e.preventDefault(); copy(link, link.href); }
});

// ---- Keyboard ----
const board = $('.board');
if (board) {
  const toggle = $('#keyboard_'), box = $('#variants_');
  const keys = Object.fromEntries($$('.board button').map(b => [b.dataset.key, b]));
  const combos = $$('.sheet [data-base]');
  let pinned = null;

  const unlight = () => $$('.lit').forEach(x => x.classList.remove('lit'));
  function show(key) {
    unlight();
    box.hidden = !key;
    if (!key) return;
    key.classList.add('lit');
    const mine = combos.filter(c => c.dataset.base === key.dataset.key)
      .sort((a, b) => a.children.length - b.children.length);
    box.replaceChildren(...mine.map(c => {
      const line = document.createElement('div'), name = document.createElement('span');
      line.className = c.closest('section').className;
      name.textContent = c.dataset.name;
      if (c.dataset.when) name.append(Object.assign(document.createElement('small'), {textContent: c.dataset.when}));
      line.append(c.cloneNode(true), name);
      c.closest('.row').classList.add('lit');
      return line;
    }));
    const b = board.getBoundingClientRect(), k = key.getBoundingClientRect();
    box.style.left = Math.max(0, Math.min(k.left - b.left, b.width - box.offsetWidth)) + 'px';
    box.style.top = k.bottom - b.top + 4 + 'px';
  }
  function pin(key) { pinned = key; show(key); }

  toggle.checked = store.get('keyboard') === 'on';
  board.hidden = !toggle.checked;
  toggle.addEventListener('change', () => {
    store.set('keyboard', toggle.checked ? 'on' : 'off');
    board.hidden = !toggle.checked;
    pin(null);
  });
  document.addEventListener('click', e => {
    if (e.target.closest('#variants_')) return;
    const key = e.target.closest('.board button');
    pin(key === pinned ? null : key);
  });
  document.addEventListener('keydown', e => { if (e.key === 'Escape') pin(null); });
  document.addEventListener('focusin', e => {
    const key = e.target.closest('.board button');
    if (key?.matches(':focus-visible')) show(key);
    else if (!key) show(pinned);
  });
  document.addEventListener('pointerover', e => {
    if (e.pointerType === 'touch' || board.hidden || e.target.closest('#variants_')) return;
    const key = e.target.closest('.board button'), row = e.target.closest('.row');
    show(key ?? pinned);
    if (key || pinned || !row) return;
    row.classList.add('lit');
    row.querySelectorAll('[data-base]').forEach(c => keys[c.dataset.base]?.classList.add('lit'));
  });
}
