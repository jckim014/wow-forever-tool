// Recipes as the game has them (Josh, 2026-12-08: Forever pushes silent hotfixes). BavvbScan's recipe check
// (addon/BavvbScan/RecipeCheck.lua) records the game's version of every recipe that differs from the app; the PC sync
// keeps the newest version of each in F:\ForeverAuctionData\recipe-game.json (collector/recipeGame.mjs). For every
// recipe in that file the game's reagents, amounts, quantity made and product replace Wowhead's, before anything is
// calculated. Recipes not in the file stay as Wowhead has them; Wowhead still decides which recipes exist. Pure.
import type { FromGame, GameData, Recipe } from '../model/types'

export interface GameRecipe {
  /** when the game was first seen with this version (Unix seconds) */
  t: number
  name: string
  profession: string
  product: number | null
  qtyMin: number
  qtyMax: number
  /** [item, qty, name] */
  reagents: [number, number, string?][]
  char?: string
  account?: string
}

export interface RecipeGameFile {
  format: 'bavvb-recipe-game'
  version: 1
  written: number
  recipes: Record<string, GameRecipe>
}

export function parseRecipeGame(text: string): RecipeGameFile {
  const f = JSON.parse(text)
  if (f?.format !== 'bavvb-recipe-game' || f.version !== 1 || typeof f.recipes !== 'object') throw new Error('recipe-game.json: unknown format')
  return f as RecipeGameFile
}

const sameRecipe = (r: Recipe, g: GameRecipe) =>
  (g.product == null || g.product === r.product) && g.qtyMin === r.qtyMin && g.qtyMax === r.qtyMax &&
  r.reagents.length === g.reagents.length && r.reagents.every((x) => g.reagents.some(([i, q]) => i === x.item && q === x.qty))

/**
 * The game data with the game's recipes applied (the same object when nothing applies). A changed recipe gets
 * `fromGame` with Wowhead's version; items the app has never seen (a new reagent) get a stub with the game's name.
 */
export function applyGameRecipes(game: GameData, file: RecipeGameFile | null): GameData {
  if (!file) return game
  let items = game.items
  let changed = false
  const recipes = game.recipes.map((r) => {
    const g = file.recipes[String(r.id)]
    if (!g || !Array.isArray(g.reagents) || sameRecipe(r, g)) return r
    changed = true
    for (const [id, , name] of g.reagents) {
      if (!items[String(id)]) {
        if (items === game.items) items = { ...game.items }
        items[String(id)] = { id, name: name || `Item ${id}` }
      }
    }
    const product = g.product != null && game.items[String(g.product)] ? g.product : r.product
    const out: Recipe & { fromGame: FromGame } = {
      ...r, product, qtyMin: g.qtyMin, qtyMax: g.qtyMax,
      reagents: g.reagents.map(([item, qty]) => ({ item, qty })),
      fromGame: { seen: g.t, wowhead: { product: r.product, qtyMin: r.qtyMin, qtyMax: r.qtyMax, reagents: r.reagents } },
    }
    return out
  })
  return changed ? { ...game, recipes, items } : game
}

/** How many recipes the game changed (for the status bar). */
export const gameChangedCount = (game: GameData) => game.recipes.reduce((n, r) => n + (r.fromGame ? 1 : 0), 0)
