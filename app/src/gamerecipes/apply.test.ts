import { describe, expect, it } from 'vitest'
import type { GameData } from '../model'
import { applyGameRecipes, gameChangedCount, parseRecipeGame, type RecipeGameFile } from './apply'

const game: GameData = {
  professions: ['Leatherworking'],
  items: { 1: { id: 1, name: 'Boots' }, 2: { id: 2, name: 'Elemental Water' }, 3: { id: 3, name: 'Leather' } },
  recipes: [
    { id: 10, name: 'Boots', profession: 'Leatherworking', skill: 1, product: 1, qtyMin: 1, qtyMax: 1, reagents: [{ item: 2, qty: 6 }, { item: 3, qty: 4 }] },
    { id: 11, name: 'Other', profession: 'Leatherworking', skill: 1, product: 1, qtyMin: 1, qtyMax: 1, reagents: [{ item: 3, qty: 1 }] },
  ],
}
const file = (recipes: RecipeGameFile['recipes']): RecipeGameFile => ({ format: 'bavvb-recipe-game', version: 1, written: 0, recipes })

describe('applyGameRecipes', () => {
  it('replaces reagents and amounts for recipes in the file, keeping Wowhead\'s version', () => {
    const g = applyGameRecipes(game, file({ 10: { t: 1800000000, name: 'Boots', profession: 'Leatherworking', product: 1, qtyMin: 1, qtyMax: 1, reagents: [[2, 2], [3, 4], [99, 1, 'New Thing']] } }))
    expect(g.recipes[0].reagents).toEqual([{ item: 2, qty: 2 }, { item: 3, qty: 4 }, { item: 99, qty: 1 }])
    expect(g.recipes[0].fromGame).toEqual({ seen: 1800000000, wowhead: { product: 1, qtyMin: 1, qtyMax: 1, reagents: game.recipes[0].reagents } })
    expect(g.recipes[1]).toBe(game.recipes[1])
    expect(g.items[99]).toEqual({ id: 99, name: 'New Thing' })
    expect(game.items[99]).toBeUndefined() // the original is untouched
    expect(gameChangedCount(g)).toBe(1)
  })

  it('changes nothing when the game agrees with Wowhead (any reagent order) or there is no file', () => {
    expect(applyGameRecipes(game, null)).toBe(game)
    expect(applyGameRecipes(game, file({ 10: { t: 1, name: 'Boots', profession: 'Leatherworking', product: 1, qtyMin: 1, qtyMax: 1, reagents: [[3, 4], [2, 6]] } }))).toBe(game)
    expect(applyGameRecipes(game, file({ 999: { t: 1, name: 'Gone', profession: 'Leatherworking', product: 1, qtyMin: 1, qtyMax: 1, reagents: [[3, 4]] } }))).toBe(game)
  })

  it('takes the quantity made; a product the app has never seen is not used', () => {
    const g = applyGameRecipes(game, file({ 11: { t: 1, name: 'Other', profession: 'Leatherworking', product: 555, qtyMin: 2, qtyMax: 3, reagents: [[3, 1]] } }))
    expect(g.recipes[1]).toMatchObject({ product: 1, qtyMin: 2, qtyMax: 3 })
  })

  it('reads only its own format', () => {
    expect(() => parseRecipeGame('{"format":"x"}')).toThrow(/unknown format/)
    expect(parseRecipeGame(JSON.stringify(file({}))).recipes).toEqual({})
  })
})
