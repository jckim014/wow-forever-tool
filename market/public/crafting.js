// Crafting tab (Josh, 2026-12-05): every crafted product from its reagents to its sale, from the ledger and BavvbScan's
// crafting book. Figures from /api/crafting (market/crafting.mjs): costs first-in first-out per item and faction, all
// characters pooled; reagents nobody recorded buying valued at market when used. Descriptive only.
import { moneyHtml } from './shared.js';

const $ = (sel) => document.querySelector(sel);
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const FACTION_KEY = 'forever-market:crafting-faction';
let faction = (() => { try { return localStorage.getItem(FACTION_KEY) || 'Alliance'; } catch { return 'Alliance'; } })();
// period (Josh, 2026-12-05: totals since the start go stale as prices move): 7 / 30 days or all (0), per browser
const DAYS_KEY = 'forever-market:crafting-days';
const PERIODS = [[7, 'Last 7 days'], [30, 'Last 30 days'], [0, 'All']];
let days = (() => { try { const v = localStorage.getItem(DAYS_KEY); return v == null ? 7 : Number(v); } catch { return 7; } })();
// Josh's own row order (dragged) and hidden rows (Josh, 2026-12-05), per browser; hiding only hides: the records stay
const ORDER_KEY = 'forever-market:crafting-order', HIDDEN_KEY = 'forever-market:crafting-hidden';
const loadList = (k) => { try { return (JSON.parse(localStorage.getItem(k) ?? '[]') ?? []).map(Number); } catch { return []; } };
const saveList = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* per browser */ } };
let order = loadList(ORDER_KEY), hidden = new Set(loadList(HIDDEN_KEY));
let dragged = null;
let data = null, open = null, wired = false, loading = false;

const when = (t) => new Date(t * 1000).toLocaleString(undefined, { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
const units = (n) => (Math.abs(n - Math.round(n)) < 1e-6 ? Math.round(n) : n.toFixed(1)).toLocaleString();
const money = (v) => (v == null ? '<span class="mcr-none">—</span>' : moneyHtml(Math.round(v)));
// a cost taken off what was received, shown as accountants do: (1g 23s) (Josh, 2026-12-05); a negative amount is money back
const paren = (v) => (v == null ? money(v) : v < 0 ? moneyHtml(Math.round(-v)) : v === 0 ? money(0) : `(${moneyHtml(Math.round(v))})`);
const reposts = (v) => (v == null ? '<span class="mcr-none">—</span>' : v.toFixed(1));
const signed = (v) => (v == null ? money(v) : `<span class="${v < 0 ? 'mcr-neg' : 'mcr-pos'}">${v < 0 ? '−' : ''}${moneyHtml(Math.round(Math.abs(v)))}</span>`);

export async function showCrafting() {
  const box = $('#crafting');
  if (!wired) {
    box.addEventListener('click', (ev) => {
      const f = ev.target.closest('[data-cr-faction]');
      if (f) { faction = f.dataset.crFaction; try { localStorage.setItem(FACTION_KEY, faction); } catch { /* per browser */ } data = null; open = null; load(); return; }
      const hide = ev.target.closest('[data-cr-hide]');
      if (hide) { hidden.add(Number(hide.dataset.crHide)); saveList(HIDDEN_KEY, [...hidden]); if (open === Number(hide.dataset.crHide)) open = null; render(); return; }
      const show = ev.target.closest('[data-cr-show]');
      if (show) { hidden.delete(Number(show.dataset.crShow)); saveList(HIDDEN_KEY, [...hidden]); render(); return; }
      if (ev.target.closest('.mcr-grip')) return;
      const d = ev.target.closest('[data-cr-days]');
      if (d) { days = Number(d.dataset.crDays); try { localStorage.setItem(DAYS_KEY, String(days)); } catch { /* per browser */ } open = null; load(); return; }
      if (ev.target.closest('[data-cr-refresh]')) { load(true); return; }
      const row = ev.target.closest('[data-cr-item]');
      if (row) { const id = Number(row.dataset.crItem); open = open === id ? null : id; render(); }
    });
    // drag a row by its grip onto another row: it takes that row's place
    box.addEventListener('dragstart', (ev) => {
      const row = ev.target.closest?.('[data-cr-item]');
      if (!row) return;
      dragged = Number(row.dataset.crItem);
      ev.dataTransfer.effectAllowed = 'move';
      try { ev.dataTransfer.setData('text/plain', String(dragged)); } catch { /* some browsers */ }
      row.classList.add('mcr-dragging');
    });
    box.addEventListener('dragend', () => { dragged = null; box.querySelectorAll('.mcr-dragging, .mcr-over').forEach((el) => el.classList.remove('mcr-dragging', 'mcr-over')); });
    box.addEventListener('dragover', (ev) => {
      const row = dragged != null && ev.target.closest('[data-cr-item]');
      if (!row) return;
      ev.preventDefault();
      box.querySelectorAll('.mcr-over').forEach((el) => el.classList.remove('mcr-over'));
      if (Number(row.dataset.crItem) !== dragged) row.classList.add('mcr-over');
    });
    box.addEventListener('drop', (ev) => {
      const row = dragged != null && ev.target.closest('[data-cr-item]');
      if (!row) return;
      ev.preventDefault();
      const target = Number(row.dataset.crItem);
      if (target === dragged) return;
      const shown = sorted(data.products).map((p) => p.itemID);
      const movingDown = shown.indexOf(dragged) < shown.indexOf(target); // down: lands after the target, up: before it
      const ids = shown.filter((id) => id !== dragged);
      ids.splice(ids.indexOf(target) + (movingDown ? 1 : 0), 0, dragged);
      order = [...ids, ...order.filter((id) => !ids.includes(id))]; // keep the places of products not on this list
      saveList(ORDER_KEY, order);
      dragged = null;
      render();
    });
    wired = true;
  }
  if (!data) box.innerHTML = '<p class="mempty">Loading…</p>';
  await load();
}

async function load(refresh = false) {
  if (loading) return;
  loading = true;
  const btn = $('[data-cr-refresh]');
  if (refresh && btn) { btn.disabled = true; btn.textContent = 'Copying new records…'; }
  try {
    const r = await fetch(`/api/crafting?faction=${encodeURIComponent(faction)}&days=${days}${refresh ? '&refresh=1' : ''}`);
    const j = await r.json();
    if (!r.ok || j.error) throw new Error(j.error ?? `HTTP ${r.status}`);
    data = j;
  } catch (e) {
    $('#crafting').innerHTML = `<p class="mempty">Couldn't read the crafting records: ${esc(e.message)}</p>`;
    loading = false;
    return;
  }
  loading = false;
  render();
}

const nameOf = (p) => p.name ?? p.recipeName ?? `Item ${p.itemID}`;
// Josh's order first; products not placed yet after them, in the server's order (most profit first)
function sorted(products) {
  const pos = new Map(order.map((id, i) => [id, i]));
  return products.filter((p) => !hidden.has(p.itemID))
    .map((p, i) => [p, pos.get(p.itemID) ?? order.length + i])
    .sort((a, b) => a[1] - b[1]).map(([p]) => p);
}

function render() {
  const box = $('#crafting');
  const seg = `<div class="seg" role="group" aria-label="Faction">${['Alliance', 'Horde'].map((f) => `<button data-cr-faction="${f}" class="${f === faction ? 'on' : ''}">${f}</button>`).join('')}</div>`;
  const copied = data.copyError ? `<span class="mcr-neg">Couldn't copy new records: ${esc(data.copyError)}</span>`
    : data.copied != null ? `<span class="mcr-sub">${data.copied ? `${data.copied} new record${data.copied === 1 ? '' : 's'} copied from the game` : 'No new records in the game files (/reload or log out first)'}</span>` : '';
  const per = `<div class="seg" role="group" aria-label="Period">${PERIODS.map(([d, l]) => `<button data-cr-days="${d}" class="${d === days ? 'on' : ''}">${l}</button>`).join('')}</div>`;
  const head = `<div class="mcr-head">${seg}${per}<button class="mcr-refresh" data-cr-refresh title="Copies new records from the game's saved files (after a /reload or logout), then reads them">Refresh</button>${copied}</div>`;
  if (!data.start) {
    box.innerHTML = `${head}<p class="mempty">No crafting records yet. BavvbScan records crafts, auction posts and vendor purchases from version 2.4; they reach this page after a /reload (or logout) and the next hourly sync.</p>`;
    return;
  }
  const ps = sorted(data.products);
  const hiddenHere = data.products.filter((p) => hidden.has(p.itemID));
  const sum = (k) => ps.reduce((s, p) => s + (p[k] ?? 0), 0);
  const periodText = days ? `last ${days} days` : 'since recording started';
  const tiles = [
    [signed(sum('profit')), 'Profit on crafted units sold', `${periodText} · after the AH cut and deposits lost`],
    [money(sum('received')), 'Received from sales', periodText],
    [money(sum('heldCost')), 'Current stock, at cost', ps.some((p) => p.heldWorth != null) ? `worth ${moneyHtml(Math.round(sum('heldWorth')))} at today's prices, after the cut` : ''],
  ].map(([v, l, s]) => `<div class="mtile"><div class="mtile-v">${v}</div><div class="mtile-l">${l}${s ? `<br><span>${s}</span>` : ''}</div></div>`).join('');
  const rows = ps.map((p) => {
    const line = `<tr class="mcr-row${open === p.itemID ? ' on' : ''}" data-cr-item="${p.itemID}" draggable="true">
      <td class="mleft"><span class="mcr-grip" title="Drag to move">⠿</span>${esc(nameOf(p))} <span class="mcr-sub">${esc(p.profession ?? '')}</span><button class="mcr-hide" data-cr-hide="${p.itemID}" title="Hide this row (its records stay; show it again below the table)">✕</button></td>
      <td>${units(p.held)}</td>
      <td class="mcr-unit">${money(p.revenueEach)}</td><td>${paren(p.costEach)}</td><td>${paren(p.depositsEach)}</td><td>${signed(p.profitEach)}</td>
      <td>${reposts(p.repostsPerSale)}</td>
      <td class="mcr-now">${money(p.costNow)}</td><td${p.marginNow != null && !p.frictionKnown ? ' title="No sales in this period, so no deposits figure: none taken off"' : ''}>${signed(p.marginNow)}${p.marginNow != null && !p.frictionKnown ? '<span class="mcr-sub">*</span>' : ''}</td><td>${money(p.heldWorth)}</td></tr>`;
    return line + (open === p.itemID ? `<tr class="mcr-detail"><td colspan="10">${detail(p)}</td></tr>` : '');
  }).join('');
  const c = data.counts;
  box.innerHTML = `${head}
    <p class="mlead">Crafted products on ${esc(faction)} characters, per unit sold ${days ? `in the last ${days} days` : `since ${esc(when(data.start))}`}. Costs: first in, first out per item, all characters pooled (a sale is costed from the batch it came from, even one made before the period).</p>
    <div class="mtiles">${tiles}</div>
    <table class="mtable mcr-table">
      <thead><tr><th class="mleft">Product</th><th title="Units you crafted that haven't sold yet: in bags, bank, mail or listed on the AH">Current stock</th><th class="mcr-unit" title="Received per crafted unit sold, after the 5% AH cut">Revenue each</th><th title="What the crafted units sold cost to make (first in, first out), per unit">Cost each</th><th title="Deposits lost (paid on posts minus returned with sales; cancels and expiries lose theirs) per unit sold">Deposits each</th><th title="Revenue each − Cost each − Deposits each">Profit each</th><th title="Units cancelled or expired ÷ units sold in the period (TSM's records; older stock counts on both sides)">Reposts per sale</th><th class="mcr-now" title="The recipe's reagents at the latest hourly AH price (cheapest 15%); vendor reagents at your last vendor price">Cost each now</th><th title="The product's latest AH price after the 5% cut, minus Cost each now, minus Deposits each (the period's reposting cost per unit sold): like for like with Profit each">Margin now</th><th title="Current stock x the product's latest AH price, after the 5% cut">Worth now</th></tr></thead>
      <tbody>${rows || '<tr><td class="mleft" colspan="10">No crafts on this faction yet.</td></tr>'}</tbody>
    </table>
    ${hiddenHere.length ? `<p class="mnote">Hidden: ${hiddenHere.map((p) => `<button class="mcr-show" data-cr-show="${p.itemID}" title="Show this row again">${esc(nameOf(p))}</button>`).join(' ')}</p>` : ''}
    <p class="mnote">Click a product for its sales; drag ⠿ to reorder; ✕ hides a row (left out of the tiles too). Per unit sold in the period: Revenue each (after the AH cut) − Cost each − Deposits each = Profit each. Reposts per sale: units cancelled or expired ÷ units sold (TSM's records, updated on /reload or logout). Cost each now, Margin now and Worth now: the recipe and the product at the latest prices, after the 5% cut; Margin now also takes off Deposits each (* = no sales in the period, so none). Deposits: paid on posts minus returned with sales; listings still up count until they sell. A product with no sales in the period shows no per-unit figures.
    Stock held when recording started (${esc(when(data.start))}; counts from TSM, ${data.openingAt ? esc(when(data.openingAt)) : 'no reading'}) is priced at that hour's AH price (cheapest 15%), or at your latest purchases if it had none;
    reagents with no recorded purchase are valued at that hour's price (cheapest 15%) when used. Records: ${c.crafts ?? 0} crafts, ${c.sales ?? 0} product sales, ${c.posts ?? 0} posts, ${c.vendor ?? 0} vendor purchases, ${c.buys ?? 0} AH purchases.
    Latest ledger entry ${data.latestLedger ? esc(when(data.latestLedger)) : '—'}. New records: /reload or log out in game, then Refresh here (the hourly sync also copies them).</p>`;
}

function detail(p) {
  const notes = [];
  if (p.craftMarket > 0) notes.push(`${moneyHtml(Math.round(p.craftMarket))} of the crafting cost is reagents valued at market (no recorded purchase).`);
  if (p.craftUnknown > 0) notes.push(`${p.craftUnknown} craft${p.craftUnknown === 1 ? '' : 's'} used a reagent with no price at all (counted as 0).`);
  if (p.older > 0) notes.push(`${units(p.older)} unit${p.older === 1 ? '' : 's'} sold came from stock made before recording started: left out of the figures.`);
  const soldAll = p.sold + p.older;
  if (p.cancelled + p.expired > 0 || soldAll > 0) {
    const rate = p.repostsPerSale;
    notes.push(`In this period: ${units(p.cancelled)} cancelled, ${units(p.expired)} expired, ${units(soldAll)} sold`
      + (rate == null ? ' (none sold yet, so no rate).' : `: ${rate.toFixed(1)} reposts per unit sold.`
        + (p.held > 0 ? ` At that rate the ${units(p.held)} in stock would take about ${units(Math.round(rate * p.held))} more reposts.` : '')));
  }
  const sales = p.sales.map((s) => {
    const dayMargin = s.sameDay == null ? null : s.received - s.sameDay;
    return `<tr><td class="mleft">${esc(when(s.t))}</td><td>${units(s.units)}</td><td>${money(s.received)}</td><td>${paren(s.cost)}</td><td>${signed(s.profit)}</td>
      <td>${money(s.sameDay)}</td><td>${signed(dayMargin)}</td><td class="mleft">${esc(s.char ?? '')}</td></tr>`;
  }).join('');
  return `<div class="mcr-box">
    ${notes.length ? `<p class="mnote">${notes.join(' ')}</p>` : ''}
    ${sales ? `<table class="mtable mcr-sales"><thead><tr><th class="mleft">Sold</th><th>Units</th><th>Received</th><th>Your cost</th><th>Profit</th><th>Same reagents that day</th><th>Crafting that day would make</th><th class="mleft">Character</th></tr></thead><tbody>${sales}</tbody></table>`
      : '<p class="mnote">No sales of this product yet.</p>'}
  </div>`;
}
