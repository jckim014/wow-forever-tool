// Net worth tab (Josh, 2026-11-28): gold + goods over time, every character on both accounts (Simone included), both
// factions together. Figures come from /api/networth (market/networth.mjs): gold from TSM's gold log, goods from the
// holdings log valued at the 7-day price, and a rough goods stretch before the first holdings reading, walked back
// through the mail ledger.
import { formatMoneyAxis } from './shared.js';
import { stackChart } from './charts.js';

const $ = (sel) => document.querySelector(sel);
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
/** Band colours per theme (validated with the dataviz palette checker on #fff and #202020: CVD ΔE >= 26, >= 3:1). */
const COLORS = { light: ['#b5851f', '#7b5cc9'], dark: ['#bd8c22', '#9b80e6'] };
const colors = () => COLORS[document.documentElement.dataset.theme === 'dark' ? 'dark' : 'light'];
// whole gold only: TSM's gold log is rounded to gold, and silver would be noise at this scale
const goldText = (v) => `${Math.round(v / 10000).toLocaleString('en-US')}g`;
const gold = (v) => `<span class="money"><span class="cg">${goldText(v)}</span></span>`;
const day = (t) => new Date(t * 1000).toLocaleDateString(undefined, { weekday: 'short', month: 'short', day: 'numeric' });
const clockOf = (t) => new Date(t * 1000).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
const when = (t) => new Date(t * 1000).toLocaleString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

let data = null, wired = false, loading = false;

export async function showNetWorth() {
  const box = $('#networth');
  if (!wired) {
    box.addEventListener('click', (ev) => { if (ev.target.closest('[data-nw-refresh]')) load(); });
    window.addEventListener('resize', () => { if (data && !$('#view-networth').hidden) draw(); });
    for (const b of document.querySelectorAll('[data-theme-set]')) b.addEventListener('click', () => { if (data) draw(); });
    wired = true;
  }
  if (!data) box.innerHTML = '<p class="mempty">Loading…</p>';
  await load();
}

async function load() {
  if (loading) return;
  loading = true;
  try {
    const r = await fetch('/api/networth');
    const j = await r.json();
    if (!r.ok || j.error) throw new Error(j.error ?? `HTTP ${r.status}`);
    data = j;
  } catch (e) {
    $('#networth').innerHTML = `<p class="mempty">Couldn't read net worth: ${esc(e.message)}</p>`;
    loading = false;
    return;
  }
  loading = false;
  render();
}

/** Point i hours before the last (null when out of range). */
const back = (pts, hours) => pts[pts.length - 1 - hours] ?? null;
const total = (p) => p[1] + (p[2] ?? 0);

function change(pts, hours, label) {
  const a = back(pts, hours), b = pts.at(-1);
  if (!a || a[2] === null) return '';
  const d = total(b) - total(a);
  const sign = d >= 0 ? '+' : '−';
  return `<div class="mtile"><div class="mtile-v">${sign}${gold(Math.abs(d))}</div><div class="mtile-l">${label}${a[3] ? ' <span>(from a rough figure)</span>' : ''}</div></div>`;
}

function render() {
  const pts = data.points;
  if (!pts.length) { $('#networth').innerHTML = '<p class="mempty">No gold history found in the TSM files.</p>'; return; }
  const now = pts.at(-1);
  const files = data.files.map((f) => `${esc(f.account)}: ${when(f.t)}`).join(' · ');
  // daily table: the last point of each local day, newest first
  const days = new Map();
  for (const p of pts) days.set(new Date(p[0] * 1000).toDateString(), p);
  const rows = [...days.values()].reverse();
  const tableRows = rows.map((p, i) => {
    const prev = rows[i + 1];
    const d = prev && p[2] !== null && prev[2] !== null ? total(p) - total(prev) : null;
    return `<tr${p[3] ? ' class="nw-rough"' : ''}><td class="mleft">${day(p[0])}${i === 0 ? ' <span class="blank">(now)</span>' : ''}</td>
      <td>${gold(p[1])}</td><td>${p[2] === null ? '<span class="blank">—</span>' : gold(p[2])}${p[3] ? ' <span class="nw-tag" title="Rebuilt from the mail ledger: crafting, loot and things used up are not seen">rough</span>' : ''}</td>
      <td>${p[2] === null ? '<span class="blank">—</span>' : gold(total(p))}</td>
      <td>${d === null ? '' : `${d >= 0 ? '+' : '−'}${gold(Math.abs(d))}`}</td></tr>`;
  }).join('');
  $('#networth').innerHTML = `
    <div class="nw">
      <div class="nw-head">
        <div class="mtiles">
          <div class="mtile"><div class="mtile-v">${gold(total(now))}</div><div class="mtile-l">Net worth now</div></div>
          <div class="mtile"><div class="mtile-v">${gold(now[1])}</div><div class="mtile-l">Gold</div></div>
          <div class="mtile"><div class="mtile-v">${now[2] === null ? '—' : gold(now[2])}</div><div class="mtile-l">Goods <span>(7-day price, before AH cut)</span></div></div>
          ${data.goodsLatest === null || data.goodsLatest === undefined ? '' : `<div class="mtile" title="The same goods at the newest hourly snapshot's cheapest 15% (an item not listed then at its 7-day price), before the AH cut. The 7-day price lags when prices move."><div class="mtile-v">${gold(data.goodsLatest)}</div><div class="mtile-l">Goods at ${data.pricesAt ? clockOf(data.pricesAt) : 'latest'} prices <span>(${data.goodsLatest >= (now[2] ?? 0) ? '+' : '−'}${gold(Math.abs(data.goodsLatest - (now[2] ?? 0)))})</span></div></div>`}
          ${change(pts, 24, 'Last 24 hours')}${change(pts, 24 * 7, 'Last 7 days')}
        </div>
        <button class="mbtn2" data-nw-refresh title="Reads the TSM files again (TSM writes them when you log out or /reload)">Refresh</button>
      </div>
      <div class="nw-legend">
        <span><i style="background:${colors()[0]}"></i>Gold</span>
        <span><i style="background:${colors()[1]}"></i>Goods</span>
        <span><i class="nw-dash" style="border-color:${colors()[1]}"></i>Goods, rough</span>
      </div>
      <div id="nw-chart"></div>
      <p class="mhint nw-notes">
        All ${data.characters} characters on both accounts, Alliance and Horde together (Simone included). TSM files: ${files}.<br>
        <b>Gold</b>: TSM's gold history per character, in whole gold; a character's gold is as of its last login.
        Sale gold still in a mailbox counts once collected.<br>
        <b>Goods</b> from ${data.goodsFrom ? day(data.goodsFrom) : '—'}: everything TSM sees (bags, bank, mailbox, auctions, unopened mail, guild bank),
        each item at its 7-day price on its own faction (median of the hourly cheapest 15%), before the AH cut.
        ${data.unpriced} of ${data.held} items held now have no AH price (soulbound, quest items, never listed) and count as 0.<br>
        <b>Rough</b> from ${data.roughFrom ? day(data.roughFrom) : '—'}: the first holdings reading walked back through the mail ledger
        (later buys taken off, later sales added back, except things you craft). Crafting, loot, farming and things used up are not seen.
      </p>
      <h3 class="nw-h">By day <span class="blank">(end of each day)</span></h3>
      <table class="mtable nw-table"><thead><tr><th class="mleft">Day</th><th>Gold</th><th>Goods</th><th>Net worth</th><th>Change</th></tr></thead>
        <tbody>${tableRows}</tbody></table>
    </div>`;
  draw();
}

function draw() {
  const wrap = $('#nw-chart');
  if (!wrap || !data) return;
  const [cg, cv] = colors();
  for (const [i, el] of [...document.querySelectorAll('.nw-legend i')].entries()) {
    if (i < 2) el.style.background = [cg, cv][i]; else el.style.borderColor = cv;
  }
  const marks = [];
  if (data.roughFrom) marks.push({ t: data.roughFrom, label: 'goods (rough) from here' });
  if (data.goodsFrom) marks.push({ t: data.goodsFrom, label: 'goods (exact) from here' });
  stackChart(wrap, {
    points: data.points.map((p) => ({ t: p[0], values: [p[1], p[2]], rough: !!p[3] })),
    bands: [{ label: 'Gold', color: cg }, { label: 'Goods', color: cv }],
    format: goldText, axisFormat: formatMoneyAxis, height: 340, marks, totalLabel: 'Net worth',
  });
}
