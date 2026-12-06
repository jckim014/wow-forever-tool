// Crafting tab (Josh, 2026-12-05): every crafted product from its reagents to its sale, from the ledger and BavvbScan's
// crafting book. Figures from /api/crafting (market/crafting.mjs): costs first-in first-out per item and faction, all
// characters pooled; reagents nobody recorded buying valued at market when used. Descriptive only.
import { moneyHtml } from './shared.js';

const $ = (sel) => document.querySelector(sel);
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const FACTION_KEY = 'forever-market:crafting-faction';
let faction = (() => { try { return localStorage.getItem(FACTION_KEY) || 'Alliance'; } catch { return 'Alliance'; } })();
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
      if (ev.target.closest('[data-cr-refresh]')) { load(true); return; }
      const row = ev.target.closest('[data-cr-item]');
      if (row) { const id = Number(row.dataset.crItem); open = open === id ? null : id; render(); }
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
    const r = await fetch(`/api/crafting?faction=${encodeURIComponent(faction)}${refresh ? '&refresh=1' : ''}`);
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

function render() {
  const box = $('#crafting');
  const seg = `<div class="seg" role="group" aria-label="Faction">${['Alliance', 'Horde'].map((f) => `<button data-cr-faction="${f}" class="${f === faction ? 'on' : ''}">${f}</button>`).join('')}</div>`;
  const copied = data.copyError ? `<span class="mcr-neg">Couldn't copy new records: ${esc(data.copyError)}</span>`
    : data.copied != null ? `<span class="mcr-sub">${data.copied ? `${data.copied} new record${data.copied === 1 ? '' : 's'} copied from the game` : 'No new records in the game files (/reload or log out first)'}</span>` : '';
  const head = `<div class="mcr-head">${seg}<button class="mcr-refresh" data-cr-refresh title="Copies new records from the game's saved files (after a /reload or logout), then reads them">Refresh</button>${copied}</div>`;
  if (!data.start) {
    box.innerHTML = `${head}<p class="mempty">No crafting records yet. BavvbScan records crafts, auction posts and vendor purchases from version 2.4; they reach this page after a /reload (or logout) and the next hourly sync.</p>`;
    return;
  }
  const ps = data.products;
  const sum = (k) => ps.reduce((s, p) => s + (p[k] ?? 0), 0);
  const tiles = [
    [signed(sum('profit')), 'Profit on sales so far', 'after the AH cut and deposits lost'],
    [money(sum('received')), 'Received from sales', ''],
    [money(sum('heldCost')), 'Crafted stock still held, at cost', ps.some((p) => p.heldWorth != null) ? `worth ${moneyHtml(Math.round(sum('heldWorth')))} at today's prices` : ''],
  ].map(([v, l, s]) => `<div class="mtile"><div class="mtile-v">${v}</div><div class="mtile-l">${l}${s ? `<br><span>${s}</span>` : ''}</div></div>`).join('');
  const rows = ps.map((p) => {
    const perUnit = p.sold > 0 ? p.profit / p.sold : null;
    const line = `<tr class="mcr-row${open === p.itemID ? ' on' : ''}" data-cr-item="${p.itemID}">
      <td class="mleft">${esc(nameOf(p))} <span class="mcr-sub">${esc(p.profession ?? '')}</span></td>
      <td>${units(p.made)}</td><td>${money(p.made ? p.craftCost / p.made : null)}</td>
      <td>${units(p.sold)}</td><td>${money(p.received)}</td><td>${paren(p.cost)}</td><td>${paren(p.depositsNet)}</td>
      <td>${p.sold ? signed(p.profit) : money(null)}</td><td>${signed(perUnit)}</td><td>${reposts(p.repostsPerSale)}</td>
      <td>${units(p.held)}</td><td>${money(p.heldCost)}</td><td>${money(p.heldWorth)}</td>
      <td class="mcr-now">${money(p.costNow)}</td><td>${signed(p.marginNow)}</td></tr>`;
    return line + (open === p.itemID ? `<tr class="mcr-detail"><td colspan="15">${detail(p)}</td></tr>` : '');
  }).join('');
  const c = data.counts;
  box.innerHTML = `${head}
    <p class="mlead">Every craft on ${esc(faction)} characters since ${esc(when(data.start))}, followed to its sale. Costs: first in, first out per item, all characters pooled.</p>
    <div class="mtiles">${tiles}</div>
    <table class="mtable mcr-table">
      <thead><tr><th class="mleft">Product</th><th>Made</th><th>Cost each</th><th>Sold</th><th>Received</th><th>Cost of sold</th><th>Deposits lost</th><th>Profit</th><th>Profit each</th><th title="Units cancelled or expired ÷ units sold, since recording started (from TSM's records; older stock counts on both sides)">Reposts per sale</th><th>Held</th><th>Held at cost</th><th>Worth now</th><th class="mcr-now" title="The recipe's reagents at the latest hourly AH price (cheapest 15%); vendor reagents at your last vendor price">Cost each now</th><th title="The product's latest AH price after the 5% cut, minus Cost each now">Margin now</th></tr></thead>
      <tbody>${rows || '<tr><td class="mleft" colspan="15">No crafts on this faction yet.</td></tr>'}</tbody>
    </table>
    <p class="mnote">Click a product for its sales. Received = after the AH cut. Reposts per sale: units cancelled or expired ÷ units sold (TSM's records, updated on /reload or logout). Cost each now and Margin now: the recipe and the product at the latest prices, after the 5% cut. Deposits lost = paid on posts minus returned with sales (listings still up count until they sell).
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
    notes.push(`Since recording started: ${units(p.cancelled)} cancelled, ${units(p.expired)} expired, ${units(soldAll)} sold`
      + (rate == null ? ' (none sold yet, so no rate).' : `: ${rate.toFixed(1)} reposts per unit sold.`
        + (p.held > 0 ? ` At that rate the ${units(p.held)} held would take about ${units(Math.round(rate * p.held))} more reposts.` : '')));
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
