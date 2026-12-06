import { test } from 'node:test';
import assert from 'node:assert/strict';
import { craftingBook, openingStock, tsmReturns } from './crafting.mjs';

const T = 1796500000;
const D = 13463, V = 8925, X = 999, F = 13511; // Dreamfoil, Crystal Vial, an herb never bought, the flask
const A = (e) => ({ faction: 'Alliance', account: 'ACC', ...e });

test('craftingBook: FIFO from opening stock (no AH price at the start: latest purchases), buys, vendor, market-valued herbs; sales, deposits, older stock', () => {
  const priceAt = (id, t) => (id === D && t === T ? null : ({ [D]: 40, [X]: 100, [F]: 12000 })[id] ?? null);
  const entries = [
    A({ kind: 'buy', status: 'ok', itemID: D, count: 100, price: 3000, t: T + 1 }),            // 100 at 30
    A({ kind: 'vendor', itemID: V, count: 5, price: 2500, t: T + 2 }),                          // 5 at 500
    A({ kind: 'craft', product: F, made: 1, reagents: [[D, 60], [V, 1], [X, 1]], profession: 'Alchemy', name: 'Flask', t: T + 10 }),
    A({ kind: 'craft', product: F, made: 1, reagents: [[D, 60], [V, 1], [X, 1]], profession: 'Alchemy', name: 'Flask', t: T + 20 }),
    A({ kind: 'post', status: 'ok', itemID: F, count: 2, deposit: 50, t: T + 30 }),
    A({ kind: 'post', status: 'unconfirmed', itemID: F, count: 2, deposit: 50, t: T + 31 }),    // not charged
    A({ kind: 'sale', status: 'ok', itemID: F, count: 1, received: 9500, deposit: 25, t: T + 40, char: 'John' }),
    A({ kind: 'sale', status: 'ok', itemID: F, count: 2, received: 19000, deposit: 0, t: T + 50, char: 'John' }), // 1 crafted + 1 older
    A({ kind: 'sale', status: 'ok', itemID: D, count: 10, received: 400, t: T + 60 }),           // herb sold raw: queue only
    { kind: 'craft', faction: 'Horde', product: F, made: 1, reagents: [[D, 60]], t: T + 15 },   // other faction: ignored
    A({ kind: 'buy', status: 'ok', itemID: D, count: 999, price: 1, t: T - 10 }),               // before start: ignored here
  ];
  // held at start: 150 Dreamfoil = the newest 150 bought before (100 at 20 + 50 of the 100 at 10)
  const boughtBefore = [{ itemID: D, count: 100, price: 1000, t: T - 100 }, { itemID: D, count: 100, price: 2000, t: T - 50 }];
  const r = craftingBook({ entries, faction: 'Alliance', start: T, opening: new Map([[D, 150]]), boughtBefore, priceAt, now: T + 100 });
  const p = r.products.find((x) => x.itemID === F);
  // craft 1: 50 at 10 + 10 at 20 = 700, vial 500, herb X at market 100 -> 1300; craft 2: 60 at 20 = 1200 + 500 + 100 = 1800
  assert.equal(p.crafts, 2);
  assert.equal(p.made, 2);
  assert.equal(p.craftCost, 3100);
  assert.equal(p.craftMarket, 200);
  assert.equal(p.sold, 2);
  assert.equal(p.older, 1);
  assert.equal(p.received, 9500 + 9500);
  assert.equal(p.cost, 3100);
  assert.equal(p.depositsNet, 25);
  // per unit: revenue 9500, cost 1550, deposits 25 over all 3 units sold (1 older) = 8.33; profit for the 2 crafted
  assert.deepEqual([p.revenueEach, p.costEach, p.depositsEach], [9500, 1550, 25 / 3]);
  assert.equal(p.profitEach, 9500 - 1550 - 25 / 3);
  assert.equal(p.profit, 2 * (9500 - 1550 - 25 / 3));
  assert.equal(p.held, 0);
  // same reagents on the sale day: 60 x 40 + vial 500 (last vendor price) + 100 = 3000 a unit
  assert.deepEqual(p.sales.map((s) => [s.units, s.received, s.cost, s.sameDay]), [[1, 9500, 1800, 3000], [1, 9500, 1300, 3000]]);
  assert.equal(r.products.length, 1);
});

test('craftingBook: opening stock at its AH price at the start; cost each now and margin now at the latest prices', () => {
  // Dreamfoil 25 at the start, 40 now; flask 12000 now
  const priceAt = (id, t) => (id === D ? (t === T ? 25 : 40) : ({ [X]: 100, [F]: 12000 })[id] ?? null);
  const entries = [
    A({ kind: 'buy', status: 'ok', itemID: D, count: 100, price: 3000, t: T + 1 }),            // 100 at 30
    A({ kind: 'vendor', itemID: V, count: 5, price: 2500, t: T + 2 }),                          // 5 at 500
    A({ kind: 'craft', product: F, made: 1, reagents: [[D, 60], [V, 1], [X, 1]], t: T + 10 }),
    A({ kind: 'craft', product: F, made: 1, reagents: [[D, 60], [V, 1], [X, 1]], t: T + 20 }),
  ];
  // 150 held at start, bought long ago at 10: priced at 25 (the AH at the start), not 10
  const boughtBefore = [{ itemID: D, count: 200, price: 2000, t: T - 100 }];
  const p = craftingBook({ entries, faction: 'Alliance', start: T, opening: new Map([[D, 150]]), boughtBefore, priceAt, now: T + 100 }).products[0];
  // craft 1: 60 x 25 + 500 + 100 = 2100; craft 2: 60 x 25 + 500 + 100 = 2100 (90 of the 150 at start left after)
  assert.equal(p.craftCost, 4200);
  // now: 60 x 40 + vial 500 + 100 = 3000 a flask; margin = 12000 x 0.95 - 3000
  assert.equal(p.costNow, 3000);
  assert.equal(p.marginNow, 12000 * 0.95 - 3000); // no sales: no friction figure, counted 0
  assert.equal(p.frictionKnown, false);
});

test('craftingBook: an unsold craft stays held at its cost; worth now at the latest price after the AH cut', () => {
  const r = craftingBook({ entries: [A({ kind: 'craft', product: F, made: 2, reagents: [[X, 3]], t: T + 1 })], faction: 'Alliance', start: T,
    priceAt: (id) => (id === X ? 100 : id === F ? 500 : null), now: T + 5 });
  const p = r.products[0];
  assert.deepEqual([p.held, p.heldCost, p.heldWorth, p.profit], [2, 300, 950, 0]);
});

test('openingStock: last reading before start per account, moved on through that account\'s buys and sales', () => {
  const readings = [
    { t: T - 500, account: 'ACC', items: { [`Alliance:${D}`]: { 'John|bag': 50 } } },
    { t: T - 200, account: 'ACC', items: { [`Alliance:${D}`]: { 'John|bag': 100, 'John|auction': 20 }, [`Horde:${D}`]: { 'Xh|bag': 9 } } },
    { t: T + 50, account: 'ACC', items: { [`Alliance:${D}`]: { 'John|bag': 1 } } }, // after start: not used
    { t: T - 300, account: 'OTHER', items: { [`Alliance:${V}`]: { 'Simone|bank': 5 } } },
  ];
  const ledger = [
    A({ kind: 'buy', status: 'ok', itemID: D, count: 30, t: T - 100 }),
    A({ kind: 'sale', status: 'ok', itemID: D, count: 10, t: T - 90 }),
    A({ kind: 'buy', status: 'ok', itemID: D, count: 7, t: T - 300 }),                    // before the reading: in it already
    { kind: 'buy', status: 'ok', faction: 'Alliance', account: 'OTHER', itemID: V, count: 5, t: T - 10 },
  ];
  assert.deepEqual([...openingStock(readings, ledger, 'Alliance', T)].sort(), [[D, 140], [V, 10]].sort());
});

test('tsmReturns: TSM cancels and expiries with the faction from TSM character keys; reposts per sale', () => {
  const db = {
    'r@Normal@internalData@csvCancelled': `itemString,stackSize,quantity,player,time
i:${F},5,10,John Johnson,${T + 5}
i:${F},1,1,Hordie Two,${T + 6}
p:123,1,1,John Johnson,${T + 7}`,
    'r@Normal@internalData@csvExpired': `itemString,stackSize,quantity,player,time
i:${F}::12,2,2,John Johnson,${T + 8}
i:${F},4,4,John Johnson,${T - 9}`,
    'r@PvP@internalData@csvCancelled': `itemString,stackSize,quantity,player,time
i:${F},1,99,Other,${T + 5}`,
    'f@Alliance - Normal@internalData@x': 1,
    [`s@John Johnson - Alliance - Normal@internalData@bagQuantity`]: {},
    [`s@Hordie Two - Horde - Normal@internalData@bagQuantity`]: {},
  };
  const returns = tsmReturns([db]);
  assert.deepEqual(returns.map((x) => [x.kind, x.itemID, x.count, x.faction]),
    [['cancel', F, 10, 'Alliance'], ['cancel', F, 1, 'Horde'], ['expired', F, 2, 'Alliance'], ['expired', F, 4, 'Alliance']]);
  // 4 made, 4 sold; since the start on Alliance: 10 cancelled + 2 expired (the expiry before the start is left out)
  const entries = [
    A({ kind: 'craft', product: F, made: 4, reagents: [[X, 1]], t: T + 1 }),
    A({ kind: 'sale', status: 'ok', itemID: F, count: 4, received: 400, t: T + 20 }),
  ];
  const p = craftingBook({ entries, faction: 'Alliance', start: T, returns, priceAt: () => 1, now: T + 30 }).products[0];
  assert.deepEqual([p.cancelled, p.expired, p.repostsPerSale], [10, 2, 3]);
});

test('craftingBook: the period counts sales, deposits and cancels from `from` only; FIFO still runs from the start', () => {
  const entries = [
    A({ kind: 'craft', product: F, made: 1, reagents: [[X, 1]], t: T + 1 }),   // costs 100
    A({ kind: 'craft', product: F, made: 1, reagents: [[X, 2]], t: T + 2 }),   // costs 200
    A({ kind: 'post', status: 'ok', itemID: F, count: 1, deposit: 40, t: T + 3 }),
    A({ kind: 'sale', status: 'ok', itemID: F, count: 1, received: 1000, t: T + 4 }),  // before the period
    A({ kind: 'post', status: 'ok', itemID: F, count: 1, deposit: 10, t: T + 11 }),
    A({ kind: 'sale', status: 'ok', itemID: F, count: 1, received: 900, t: T + 12 }),  // in the period: the 2nd craft
  ];
  const returns = [{ kind: 'cancel', itemID: F, count: 3, t: T + 5, faction: 'Alliance' }, { kind: 'expired', itemID: F, count: 1, t: T + 13, faction: 'Alliance' }];
  const p = craftingBook({ entries, faction: 'Alliance', start: T, from: T + 10, returns, priceAt: (id) => (id === X ? 100 : 1), now: T + 20 }).products[0];
  assert.deepEqual([p.sold, p.revenueEach, p.costEach, p.depositsEach, p.profitEach, p.repostsPerSale], [1, 900, 200, 10, 690, 1]);
  // margin now: 1 (latest price) x 0.95 - cost now (recipe of the latest craft: 2 x 100) - deposits each 10
  assert.equal(p.marginNow, 0.95 - 200 - 10);
});
