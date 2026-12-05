// Faction tab: items cheaper on one faction's AH than the other's, after moving them through Blackwater.
// Calculation in market/faction.mjs (server); this is the table, its filters and sorting.
import { moneyHtml, factionHtml, iconHtml, HOUSES } from './shared.js';

const $ = (sel) => document.querySelector(sel);
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const PREFS_KEY = 'forever-market:faction';

const prefs = (() => { try { return JSON.parse(localStorage.getItem(PREFS_KEY) ?? '{}'); } catch { return {}; } })();
const f = {
  search: '', dir: prefs.dir ?? 'both', minProfit: prefs.minProfit ?? '', minMargin: prefs.minMargin ?? '',
  minSold: prefs.minSold ?? '', steady: prefs.steady ?? '0', hideThin: prefs.hideThin ?? true, protect: prefs.protect ?? false,
  sort: prefs.sort ?? 'profit', sortDir: prefs.sortDir ?? -1,
  days: prefs.days ?? 3, // steadiness and sales window
};
const WINDOWS = [3, 7, 30];
const save = () => { try { const { search, ...rest } = f; localStorage.setItem(PREFS_KEY, JSON.stringify(rest)); } catch { /* convenience only */ } };

let data = null;
let openItem = () => {};
let loadedFor = null;

const profitOf = (r) => (f.protect ? r.protectedProfit : r.profit);
const marginOf = (r) => (f.protect ? r.protectedMargin : r.margin);
const steadyOf = (r) => r.steady;
const steadyShare = (r) => { const s = steadyOf(r); return s.seen ? s.profitable / s.seen : 0; };
const COLS = [
  ['name', 'Item', (r) => r.name, 'mleft'],
  ['dir', 'Direction', (r) => r.from, 'mleft'],
  ['buy', 'Buy', (r) => r.buy, 'Cheap side: average of the cheapest 15% of units'],
  ['sell', 'Sell', (r) => r.sell, 'Expensive side: lowest listing (or its cheapest-15% average when the lowest is a lone outlier)'],
  ['profit', 'Profit / unit', profitOf, 'Sell x 0.95 (AH cut) - buy / 0.85: the 15% Blackwater cut on a transfer listed at the buy price, refilled from the selling side with a Skinning Knife (another 15%). Break-even ~24% above buy'],
  ['margin', 'Margin', marginOf, 'Profit as a share of the buy price'],
  ['cheapUnits', 'Units to buy', (r) => r.cheapUnits, 'Units listed on the cheap side'],
  ['ours', () => ({ 111: 'Horde sales / day*', 114: 'Alliance sales / day*' })[f.dir] ?? 'Sales / day* (where sold)', (r) => r.oursPerDay ?? -1, 'Faction you sell on, NA PvE: estimated units sold per day over the window (see the note below the filters). For stackable goods (herbs, potions, cloth) it runs several times too high, since cancelled and reposted stacks count as sales: use TSM\'s figure for those.'],
  ['tsm', 'TSM sales / day', (r) => r.tsmPerDay ?? -1, 'TSM: sold per day across the whole Forever-US region (TSM users only)'],
  ['steady', 'Steady', steadyShare, 'Share of hourly snapshots in the window where this trade was profitable'],
];

export function initFaction(open) { openItem = open; }

// Prices per faction: the newer of Josh's /bscan and the latest hourly snapshot (server). While the tab is open it
// checks every minute whether either changed and reloads only then; Refresh checks at once.
const visible = () => !document.querySelector('#view-faction')?.hidden;
let busy = false;
export async function showFaction(force = false) {
  const box = $('#faction');
  if (busy) return;
  busy = true;
  if (!data) box.innerHTML = '<p class="mempty">Comparing Alliance and Horde…</p>';
  try {
    const src = await (await fetch('/api/price-sources')).json();
    const want = `${JSON.stringify(src)}:${f.days}`;
    if (data && loadedFor === want && !force) return;
    const next = await (await fetch(`/api/faction?days=${f.days}`)).json();
    if (next.error) throw new Error(next.error);
    data = next;
    loadedFor = want;
    render(true);
  } catch (e) {
    if (!data) box.innerHTML = `<p class="mempty">Couldn't compare the factions: ${esc(e.message)}</p>`;
  } finally {
    busy = false;
  }
}
setInterval(() => { if (visible() && document.visibilityState === 'visible') showFaction(); }, 60 * 1000);

const when = (t) => new Date(t * 1000).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
const ago = (t) => {
  const m = Math.max(0, Math.round((Date.now() / 1000 - t) / 60));
  return m < 60 ? `${m} min ago` : m < 48 * 60 ? `${Math.floor(m / 60)} h ${m % 60} min ago` : `${Math.round(m / 1440)} days ago`;
};
function sourcesHtml() {
  const src = data.sources;
  if (!src) return `hourly data ${esc(when(data.latest))}`;
  return HOUSES.map((h) => {
    const s = src[h.id];
    if (!s) return '';
    const t = s.used === 'scan' ? s.scan : s.api;
    const text = t ? `${s.used === 'scan' ? 'your scan' : 'hourly data'} ${when(t)} (${ago(t)})` : 'no data';
    const tip = s.used === 'scan'
      ? `Your /bscan is newer than the latest hourly data (${s.api ? when(s.api) : 'none'}). Items not in the scan count as not listed on ${h.label}.`
      : `Latest hourly data. ${s.scan ? `Your last ${h.label} scan (${when(s.scan)}) is older.` : `No ${h.label} scan found.`}`;
    return `<span title="${esc(tip)}">${h.label}: ${esc(text)}</span>`;
  }).filter(Boolean).join(' · ');
}

function filtered() {
  const q = f.search.trim().toLowerCase();
  const minP = f.minProfit === '' ? null : Number(f.minProfit) * 10000;
  const minM = f.minMargin === '' ? null : Number(f.minMargin) / 100;
  const minS = f.minSold === '' ? null : Number(f.minSold);
  // stackable goods: TSM's figure (ours counts cancel-and-repost churn, 2026-12-04; ours only when TSM has none);
  // everything else the higher of the two, as before
  const salesForFilter = (r) => (r.stack ? (r.tsmPerDay ?? r.oursPerDay ?? 0) : Math.max(r.tsmPerDay ?? 0, r.oursPerDay ?? 0));
  const minSteady = Number(f.steady) / 100;
  const rows = data.rows.filter((r) =>
    profitOf(r) > 0
    && (f.dir === 'both' || String(r.from) === f.dir)
    && (!q || r.name.toLowerCase().includes(q))
    && (minP === null || profitOf(r) >= minP)
    && (minM === null || marginOf(r) >= minM)
    && (minS === null || salesForFilter(r) >= minS)
    && (!f.hideThin || !r.thin)
    && (minSteady === 0 || (r.steady.seen > 0 && steadyShare(r) >= minSteady)));
  const get = COLS.find((c) => c[0] === f.sort)[2];
  return rows.sort((a, b) => {
    const x = get(a), y = get(b);
    return (typeof x === 'string' ? x.localeCompare(y) : x - y) * f.sortDir;
  });
}

function render(keepScroll = false) {
  const box = $('#faction');
  // An automatic reload keeps the page where it was and the cursor in the search box.
  const scroll = keepScroll ? { win: window.scrollY, table: box.querySelector('.mfaction')?.scrollTop ?? 0 } : null;
  const searching = keepScroll && document.activeElement?.id === 'f-search' ? $('#f-search').selectionStart : null;
  const rows = filtered();
  const shown = rows.slice(0, 500);
  const n = (v) => (v === null || v === undefined ? '<span class="blank">—</span>' : v >= 100 ? Math.round(v).toLocaleString() : v.toFixed(1));
  box.innerHTML = `
    <div class="mfilters">
      <input id="f-search" class="search" type="search" placeholder="Search items…" value="${esc(f.search)}">
      <span class="field">Direction <span class="seg" id="f-dir">
        ${[['both', 'Both'], ['111', 'Alliance → Horde'], ['114', 'Horde → Alliance']].map(([k, l]) => `<button data-v="${k}" class="${f.dir === k ? 'on' : ''}">${l}</button>`).join('')}
      </span></span>
      <label class="field">Min profit <input id="f-profit" type="number" step="any" min="0" placeholder="gold" value="${esc(f.minProfit)}"> g</label>
      <label class="field">Min margin <input id="f-margin" type="number" step="any" min="0" placeholder="%" value="${esc(f.minMargin)}"> %</label>
      <label class="field" title="Expensive side. Stackable goods (herbs, potions, cloth): TSM's region figure (ours runs several times too high for them; ours only when TSM has none). Everything else: our estimate or TSM's, whichever is higher.">Min sales/day <input id="f-sold" type="number" step="any" min="0" value="${esc(f.minSold)}"></label>
      <span class="field" title="The period used for Steady and for Sales / day">Window <span class="seg" id="f-window">
        ${WINDOWS.map((d) => `<button data-v="${d}" class="${f.days === d ? 'on' : ''}">${d} days</button>`).join('')}
        <button data-v="custom" class="${WINDOWS.includes(f.days) ? '' : 'on'}">${WINDOWS.includes(f.days) ? 'Custom' : `${f.days} day${f.days === 1 ? '' : 's'}`}</button>
      </span>
      <span id="f-custom" hidden><input id="f-days" type="number" min="1" max="365" step="1" value="${f.days}"> days <button id="f-days-apply" class="mbtn">Apply</button></span></span>
      <label class="field">Steady <select id="f-steady">${[['0', 'any'], ['50', '50%+'], ['75', '75%+'], ['100', 'always']].map(([v, l]) => `<option value="${v}"${f.steady === v ? ' selected' : ''}>${l}</option>`).join('')}</select></label>
      <label class="field" title="Snipe-proof transfer: listed on Blackwater at sell × 0.95, profit knifed back to the faction sold on (72.25% of profit)"><input id="f-protect" type="checkbox"${f.protect ? ' checked' : ''}> Protected</label>
      <label class="field" title="Cheap side with 2 or fewer units, or expensive side with 2 or fewer listings"><input id="f-thin" type="checkbox"${f.hideThin ? ' checked' : ''}> Hide thin markets</label>
      <button id="f-refresh" class="mbtn2" title="Check now for a newer /bscan or hourly snapshot (it also checks every minute while this tab is open)">Refresh</button>
      <span class="count">${rows.length.toLocaleString()} of ${data.rows.filter((r) => profitOf(r) > 0).length.toLocaleString()} profitable${rows.length > shown.length ? `, first ${shown.length} shown` : ''}</span>
    </div>
    <p class="mhint2">Profit per unit = sell × 0.95 − buy ÷ 0.85 (5% AH cut on the sale; 15% Blackwater cut on a transfer listed at the buy price,
      refilled from the selling side with a Skinning Knife, which loses 15% too; break-even ~24% above buy; deposits left out).<br>
      Prices: ${sourcesHtml()}. Steady and Sales / day over the last ${data.days} day${data.days === 1 ? '' : 's'} (${data.snapshots} hourly snapshots). Click a row to see the item in Price history.<br>
      * Sales / day is estimated from hourly listings: it includes some cancellations and misses items bought within the hour. For stackable goods (herbs, potions, cloth) it runs several times too high, so Min sales/day uses TSM's figure for those. See Method check.</p>
    <div class="mfaction">
      <table class="mtable mft">
        <tr>${COLS.map(([k, label, , cls]) => {
          const title = cls && cls !== 'mleft' ? cls : '';
          return `<th class="${cls === 'mleft' ? 'mleft' : ''}" ${title ? `title="${esc(title)}"` : ''}><button data-sort="${k}">${typeof label === 'function' ? label() : label}${f.sort === k ? (f.sortDir < 0 ? ' ▾' : ' ▴') : ''}</button></th>`;
        }).join('')}</tr>
        ${shown.map((r) => `<tr data-item="${r.item}" class="mfrow">
          <td class="mleft">${iconHtml(r.icon)}<span class="q${r.quality ?? 1}">${esc(r.name)}</span>${r.outlier ? ' <span class="mflag" title="The expensive side\'s lowest listing was far below the rest (bait?), so its cheapest-15% average is used">outlier ignored</span>' : ''}${r.thin ? ' <span class="mflag">thin</span>' : ''}</td>
          <td class="mleft">${factionHtml(r.from)} → ${factionHtml(r.to)}</td>
          <td>${moneyHtml(r.buy)}</td><td>${moneyHtml(r.sell)}</td>
          <td><strong>${moneyHtml(profitOf(r))}</strong></td><td>${Math.round(marginOf(r) * 100)}%</td>
          <td>${r.cheapUnits.toLocaleString()}</td><td>${n(r.oursPerDay)}</td><td>${n(r.tsmPerDay)}</td>
          <td>${steadyOf(r).seen ? `${Math.round(steadyShare(r) * 100)}% <span class="mest-sub">(${steadyOf(r).profitable}/${steadyOf(r).seen})</span>` : '<span class="blank">—</span>'}</td>
        </tr>`).join('')}
      </table>
    </div>`;

  if (scroll) {
    window.scrollTo(0, scroll.win);
    const t = box.querySelector('.mfaction');
    if (t) t.scrollTop = scroll.table;
  }
  if (searching !== null) { const s = $('#f-search'); s.focus(); s.setSelectionRange(searching, searching); }
  $('#f-refresh').addEventListener('click', () => showFaction());

  const rerender = () => { save(); render(); };
  const search = $('#f-search');
  search.addEventListener('input', () => { f.search = search.value; const pos = search.selectionStart; render(); const s = $('#f-search'); s.focus(); s.setSelectionRange(pos, pos); });
  for (const [id, key] of [['#f-profit', 'minProfit'], ['#f-margin', 'minMargin'], ['#f-sold', 'minSold']]) {
    $(id).addEventListener('change', (e) => { f[key] = e.target.value; rerender(); });
  }
  $('#f-steady').addEventListener('change', (e) => { f.steady = e.target.value; rerender(); });
  const setDays = (d) => { f.days = d; save(); showFaction(); };
  $('#f-window').addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    if (b.dataset.v === 'custom') { $('#f-custom').hidden = false; $('#f-days').focus(); return; }
    setDays(Number(b.dataset.v));
  });
  const applyDays = () => { const d = Math.round(Number($('#f-days').value)); if (d >= 1 && d <= 365) setDays(d); };
  $('#f-days-apply').addEventListener('click', applyDays);
  $('#f-days').addEventListener('keydown', (e) => { if (e.key === 'Enter') applyDays(); });
  $('#f-protect').addEventListener('change', (e) => { f.protect = e.target.checked; rerender(); });
  $('#f-thin').addEventListener('change', (e) => { f.hideThin = e.target.checked; rerender(); });
  $('#f-dir').addEventListener('click', (e) => { const b = e.target.closest('button'); if (b) { f.dir = b.dataset.v; rerender(); } });
  box.querySelector('.mft').addEventListener('click', (e) => {
    const s = e.target.closest('[data-sort]');
    if (s) {
      const k = s.dataset.sort;
      f.sortDir = f.sort === k ? -f.sortDir : k === 'name' || k === 'dir' ? 1 : -1;
      f.sort = k;
      rerender();
      return;
    }
    const row = e.target.closest('[data-item]');
    if (row) openItem(Number(row.dataset.item));
  });
}
