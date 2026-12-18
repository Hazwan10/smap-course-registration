// Menu button
document.getElementById('burger')?.addEventListener('click', () => document.body.classList.toggle('mini'));

// Ask before an action that needs care: <form data-ask="question">
document.querySelectorAll('form[data-ask]').forEach(f =>
  f.addEventListener('submit', e => { if (!confirm(f.dataset.ask)) e.preventDefault(); }));

// Stop double clicks from sending a form twice
document.querySelectorAll('form[method=post]').forEach(f =>
  f.addEventListener('submit', e => { if (!e.defaultPrevented) setTimeout(() => f.querySelectorAll('button').forEach(b => b.disabled = true)); }));
addEventListener('pageshow', e => { if (e.persisted) location.reload(); });

// Recommendation buttons only work after the terms are ticked
const agree = document.getElementById('agree');
if (agree) {
  const sync = () => document.querySelectorAll('[data-need-agree]').forEach(b => b.disabled = !agree.checked);
  agree.addEventListener('change', sync); sync();
}

// Table with paging, searching and sorting (like the one in SMAP)
document.querySelectorAll('table[data-dt]').forEach(t => {
  const body = t.tBodies[0], all = [...body.rows], box = t.closest('.dt');
  const size = box.querySelector('select'), find = box.querySelector('input[type=search]');
  const info = box.querySelector('.info'), pager = box.querySelector('.pager');
  let page = 1, rows = all;
  const draw = () => {
    const n = +size.value, pages = Math.max(1, Math.ceil(rows.length / n));
    page = Math.min(page, pages);
    body.replaceChildren(...rows.slice((page - 1) * n, page * n));
    info.textContent = rows.length
      ? `Showing ${(page - 1) * n + 1} to ${Math.min(page * n, rows.length)} of ${rows.length} entries` : 'No matching records found';
    pager.replaceChildren();
    const add = (text, to, on = false, off = false) => {
      const b = document.createElement('button');
      b.type = 'button'; b.textContent = text; b.disabled = off; if (on) b.className = 'on';
      b.onclick = () => { page = to; draw(); }; pager.append(b);
    };
    add('Previous', page - 1, false, page === 1);
    for (let i = 1; i <= pages; i++) {
      if (i === 1 || i === pages || Math.abs(i - page) < 3) add(i, i, i === page);
      else if (Math.abs(i - page) === 3) add('...', i);
    }
    add('Next', page + 1, false, page === pages);
  };
  const filter = () => {
    const q = find.value.trim().toLowerCase();
    rows = all.filter(r => r.textContent.toLowerCase().includes(q)); page = 1; draw();
  };
  t.querySelectorAll('th[data-sort]').forEach(th => {
    let up = false;
    th.addEventListener('click', () => {
      up = !up; const i = th.cellIndex;
      all.sort((a, b) => a.cells[i].innerText.localeCompare(b.cells[i].innerText, undefined, { numeric: true }) * (up ? 1 : -1));
      filter();
    });
  });
  find.addEventListener('input', filter); size.addEventListener('change', draw); filter();
});
