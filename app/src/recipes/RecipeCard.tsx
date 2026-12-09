import { useMemo, type ReactNode } from 'react'
import { formatMoney, formatQty, QUALITY_NAMES, sourceLabel } from '../format'
import { recipeDetail, type ExitDetail, type GameData, type ModelResult, type Money, type Recipe, type RecipeRow } from '../model'
import type { LineSource } from '../model/detail'
import type { SalesData } from '../apiprices/read'

const OFF_REASON = {
  recipe: 'crafting off for this recipe',
  item: 'crafting off for this item',
  profession: 'profession off in Settings',
} as const
const BIND_TEXT = { pickup: 'Binds when picked up', equip: 'Binds when equipped', use: 'Binds when used' } as const
const exact = (v: Money) => (v === null ? '—' : formatMoney(v))
/** For right-aligned money columns: padded so silver and copper line up. */
const col = (v: Money) => (v === null ? '—' : formatMoney(v, true))
const pct = (x: number) => `${Math.round(x * 1000) / 10}%`
const EXIT_TITLE = { Vendor: 'Vendor', Disenchant: 'Disenchant', AH: 'Auction house' } as const

function Signed({ v }: { v: Money }) {
  if (v === null) return <span className="blank">—</span>
  return <span className={`profit ${v >= 0 ? 'pos' : 'neg'}`}>{v > 0 ? '+' : ''}{formatMoney(v, true)}</span>
}

function Source({ s, unit }: { s: LineSource; unit: Money }) {
  if (unit === null) return <span className="src miss">unpriced</span>
  return <span className={`src${s === 'Craft' ? ' craft' : ''}`}>{sourceLabel(s)}</span>
}

/** One plain-language line on how an exit's value is worked out. */
function How({ e, cut }: { e: ExitDetail; cut: number }) {
  const per = e.qtyMade !== 1 ? `${formatQty(e.qtyMade)} × ` : ''
  const less = cut ? `, less ${pct(cut)} AH cut` : ''
  if (e.vendor) return <>{per}sells to a vendor for {exact(e.vendor.unitSell)}</>
  if (e.ah) return e.ah.unit === null ? <>no AH price for this item yet</> : <>{per}{exact(e.ah.unit)} ({sourceLabel(e.ah.source)}){less}</>
  const d = e.disenchant!
  return (
    <>
      {d.band}{per && `, ${per.trim()} items`}{d.multiplier !== 1 && `, × ${formatQty(d.multiplier)} Salvager`}{less}
      <ul className="mats">
        {d.materials.map((m) => (
          <li key={m.name}>
            {m.name} <span className="muted">{pct(m.chance)} × {formatQty(m.avgQty)}</span>{' '}
            {m.price === null ? (m.chance * m.avgQty > 0 ? <span className="miss">unpriced</span> : null) : <>@ {exact(m.price)}</>}
          </li>
        ))}
      </ul>
    </>
  )
}

const FACTION: Record<number, string> = { 111: 'Alliance', 114: 'Horde' }

/** A recipe the game has differently from Wowhead (gamerecipes/apply.ts): when it was seen, and Wowhead's version. */
function FromGameNote({ r, items }: { r: Recipe; items: GameData['items'] }) {
  const w = r.fromGame!.wowhead
  const name = (id: number) => items[String(id)]?.name ?? `Item ${id}`
  const parts: string[] = []
  for (const x of w.reagents) {
    const now = r.reagents.find((y) => y.item === x.item)
    if (!now) parts.push(`${name(x.item)} ${x.qty}`)
    else if (now.qty !== x.qty) parts.push(`${name(x.item)} ${x.qty}`)
  }
  for (const y of r.reagents) if (!w.reagents.some((x) => x.item === y.item)) parts.push(`no ${name(y.item)}`)
  if (w.qtyMin !== r.qtyMin || w.qtyMax !== r.qtyMax) parts.push(`makes ${(w.qtyMin + w.qtyMax) / 2}`)
  if (w.product !== r.product) parts.push(`makes ${name(w.product)}`)
  const seen = new Date(r.fromGame!.seen * 1000).toLocaleDateString(undefined, { month: 'short', day: 'numeric' })
  return <span title="BavvbScan's recipe check found the game asking for something other than Wowhead's page; the game's version is used.">
    from the game, seen {seen} <span className="muted">(Wowhead: {parts.join(', ') || 'same'})</span>
  </span>
}

/** Opens the item in Forever Market (the local app on Josh's PC): the forever-market:// link starts it if needed. */
function MarketLink({ item }: { item: number }) {
  return (
    <a className="rmkt" href={`forever-market://item/${item}`} title="Open this item's price history and sales in Forever Market (on this PC)">
      Market ↗
    </a>
  )
}

/** Our sale estimate for the product on the API house's faction (last 7 days), as in Forever Market and the Leveling view. */
function SoldPerDay({ item, sales, house }: { item: number; sales: SalesData | null; house: number }) {
  const h = sales?.houses[house]
  if (!sales || !h || !h.hours) {
    return <span className="na" title="Needs the auction data folder (File > Link auction data folder) and the PC sync's sales.json; Alliance and Horde only">no estimate</span>
  }
  const where = FACTION[house] ?? `house ${house}`
  const tip = `Estimated from the hourly ${where} auction listings over the last ${sales.days} days (as in Forever Market): includes some cancellations, misses items bought within the hour.`
  const n = h.items.get(item)
  if (n == null) return <span className="muted" title={tip}>none seen ({where})</span>
  const v = n < 10 ? (Math.round(n * 10) / 10).toLocaleString() : Math.round(n).toLocaleString()
  return <span title={tip}>~{v} <span className="muted">({where}, last {sales.days} days)</span></span>
}

export function RecipeCard({ row, result, game, sales, onUseChains, inShopping, onShop, onOpenShopping, fav }: {
  row: RecipeRow
  sales: SalesData | null
  result: ModelResult
  game: GameData
  onUseChains: (recipeId: number, on: boolean) => void
  inShopping: boolean
  onShop: (recipeId: number) => void
  onOpenShopping: () => void
  /** the Favorites group picker */
  fav: ReactNode
}) {
  const d = useMemo(() => recipeDetail(result, row, game), [result, row, game])
  const has = new Set(d.exits.map((e) => e.name))
  const missing: { name: string; why: string }[] = [
    ...(has.has('Vendor') ? [] : [{ name: 'Vendor', why: 'no vendor price' }]),
    ...(has.has('Disenchant') ? [] : [{ name: 'Disenchant', why: 'not disenchantable' }]),
    ...(has.has('AH') ? [] : [{ name: 'Auction house', why: 'binds when picked up' }]),
  ]
  const showBuyAll = row.buyAll !== null && row.cheapest !== null && Math.round(row.buyAll) !== Math.round(row.cheapest)

  return (
    <div className="rcard">
      <section>
        <h3>Exits <span>value / profit per craft</span></h3>
        <table className="exits">
          <tbody>
            {d.exits.map((e) => (
              <ExitRows key={e.name} e={e} cut={d.ahCut} />
            ))}
            {missing.map((m) => (
              <tr key={m.name} className="na-row"><td>{m.name}</td><td colSpan={2} className="na">{m.why}</td></tr>
            ))}
          </tbody>
        </table>
        <dl className="meta">
          <dt>Makes</dt><dd>{formatQty(row.qtyMade)}× {row.productName}{row.recipe.product != null && <MarketLink item={row.recipe.product} />}</dd>
          <dt>Item</dt>
          <dd>
            {row.quality !== null ? <span className={`qual-${row.quality}`}>{QUALITY_NAMES[row.quality] ?? row.quality}</span> : '—'}
            {row.ilvl ? ` · item level ${row.ilvl}` : ''}
            {row.bind && row.bind !== 'none' ? ` · ${BIND_TEXT[row.bind]}` : ''}
          </dd>
          <dt>AH price</dt><dd>{row.ahPrice === null ? <span className="na">none</span> : <>{exact(row.ahPrice)} each ({sourceLabel(row.ahSource)})</>}</dd>
          {row.recipe.product != null && <><dt>Sold / day</dt><dd><SoldPerDay item={row.recipe.product} sales={sales} house={result.settings.apiHouse} /></dd></>}
          <dt>Reagents sell to vendor for</dt><dd>{exact(row.reagentsVendorValue)}{row.reagentsWithoutSell ? ` (${row.reagentsWithoutSell} without a sell price)` : ''}</dd>
          {row.recipe.fromGame && <><dt>Reagents</dt><dd><FromGameNote r={row.recipe} items={game.items} /></dd></>}
          <dt>Recipe ID</dt><dd>{row.recipe.id}</dd>
        </dl>
      </section>
      <section>
        <h3>Cost <b>{col(row.cheapest)}</b></h3>
        <table className="cost">
          <tbody>
            {d.lines.map((l) => (
              <CostRows key={l.item} l={l} />
            ))}
          </tbody>
          <tfoot>
            <tr className="total"><td>Cheapest path</td><td /><td className="num">{col(row.cheapest)}</td></tr>
            {showBuyAll && <tr><td>Buying everything</td><td /><td className="num">{col(row.buyAll)}</td></tr>}
          </tfoot>
        </table>
        {row.recipe.reagents.some((g) => result.intermediates.has(g.item)) && (
          <label className="chains" title="Off: this recipe buys every reagent, even ones that are cheaper to craft. Other recipes are not affected.">
            <input type="checkbox" checked={row.useChains} onChange={(e) => onUseChains(row.recipe.id, e.target.checked)} />
            Craft reagents for this recipe when cheaper
            {!row.useChains && <span className="dflt">off: every reagent is bought</span>}
          </label>
        )}
        {d.unpricedReagents.length > 0 && (
          <p className="note">Unpriced: {d.unpricedReagents.join(', ')}. Cost and profit stay blank until these have a price.</p>
        )}
        <div className="shop-add">
          {inShopping
            ? <>On the shopping list · <button className="link" onClick={onOpenShopping}>open it</button></>
            : <button className="button" onClick={() => onShop(row.recipe.id)}>Add to shopping list</button>}
          {fav}
        </div>
      </section>
    </div>
  )
}

function ExitRows({ e, cut }: { e: ExitDetail; cut: number }) {
  return (
    <>
      <tr className={e.isBest ? 'best' : undefined}>
        <td>{EXIT_TITLE[e.name]}</td>
        {e.value === null
          ? <td colSpan={2} className="na">unpriced</td>
          : <><td className="num">{col(e.value)}</td><td className="num"><Signed v={e.profit} /></td></>}
      </tr>
      <tr className="how-row"><td colSpan={3}><div className="how"><How e={e} cut={cut} /></div></td></tr>
    </>
  )
}

function CostRows({ l }: { l: ReturnType<typeof recipeDetail>['lines'][number] }) {
  return (
    <>
      <tr>
        <td><div className="lead">{formatQty(l.qty)}× {l.name}</div></td>
        <td className="num"><Source s={l.source} unit={l.unit} /> {l.unit === null ? '' : col(l.unit)}</td>
        <td className="num">{l.total === null ? '' : col(l.total)}</td>
      </tr>
      {l.craft && (
        <tr className="subr">
          <td colSpan={3}>
            {/* how a crafted reagent's cost was reached; explanation only, so no amounts in the price columns */}
            {l.craft.lines.map((s) => (
              <div key={s.item}>
                {formatQty(s.qty)}× {s.name}{' '}
                {s.unit === null
                  ? <span className="miss">unpriced</span>
                  : <>at {exact(s.unit)} ({sourceLabel(s.source)}) = {exact(s.total)}</>}
              </div>
            ))}
            {/* crafting vs buying, both as totals for the quantity this recipe needs */}
            <div className="vs">
              <span className={`vs-chip${l.craft.used ? ' win' : ''}${l.craft.off ? ' off' : ''}`} title={l.craft.off ? OFF_REASON[l.craft.off] : undefined}>
                {l.craft.used && '✓ '}Craft {l.craft.cost === null ? ': unpriced' : exact(l.craft.cost)}{l.craft.off && ' · off'}
              </span>
              <span className={`vs-chip${!l.craft.used && l.buyUnit !== null ? ' win' : ''}`}>
                {!l.craft.used && l.buyUnit !== null && '✓ '}{l.buyUnit === null ? 'Buy: no price' : <>Buy {exact(l.buyUnit * l.qty)}</>}
              </span>
              <span className="vs-tag" title={`${l.craft.profession}: ${l.craft.recipe}`}>
                {l.craft.profession}{l.craft.qtyMade !== 1 ? ` · makes ${formatQty(l.craft.qtyMade)}` : ''}
                {l.craft.off && ` · ${OFF_REASON[l.craft.off]}`}
              </span>
            </div>
          </td>
        </tr>
      )}
    </>
  )
}
