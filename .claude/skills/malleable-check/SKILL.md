---
name: malleable-check
description: Price, sales and cost check of the Leatherworking epic pants and shoulders that need Malleable Essence of Nature (Alliance). Use when Josh says "malleable check" (formerly "crafted check"), or asks to check prices or sales of the crafted Leatherworking pants or shoulders made with Malleable Essence.
---

Run from the repo root (read only apart from its own report, under a second):

    node --disable-warning=ExperimentalWarning tools/crafted_check.mjs

It prints the figures and saves them in data/private/crafted-check/, one report per price snapshot. The next run
compares with the newest saved report.

Reply:
1. Lead with what changed since the last check, or since a day ago if there is none, and the time of the prices (PT).
2. Two tables, Shoulders then Pants, sorted by TSM/day as printed: Item, Lowest, Day ago, 7-day, Listed, Cost, Profit,
   TSM/day, Est/day, You/day, Your avg. Items never listed go in one line underneath, not in the tables.
3. One line on the essence price now, a day ago and over 7 days.
4. Pass on every WARNING line, and say so if his records are many hours old (newer sales need a /reload and a sync).

Keep in mind:
- Lowest is an asking price, not a sale, and often rests on 1-4 listings. Say so where a profit depends on one, and
  set it beside Your avg where he has sales.
- Cost is buying everything at today's prices, not what he paid (BSCost). Profit is after the 5% cut, before deposits.
- TSM covers TSM users on all US realms; Est is our estimate for house 111 and can be off either way on gear.
- Figures, not advice: no suggestions on what to craft or post unless he asks.
