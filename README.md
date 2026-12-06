# Profession Recipe Profit

WoW Forever addon that shows estimated crafting profit using [Auctionator](https://www.curseforge.com/wow/addons/auctionator) prices:

- **Profession window**: Cost / Value / Profit under the selected recipe's reagents, plus a profit tag on each recipe row.
- **Trainer**: profit lines on the tooltip of trainable recipes.
- **Recipe items**: profit lines on recipe tooltips (bags, AH, vendors).
- **Recipe list** (`/prp all`, or `/prp unlearned` for unlearned only): a window listing your character's recipes per profession, with an "Unlearned only" toggle (unlearned recipes get a desaturated icon when all are shown), sortable Cost / Value / Profit columns, a search box, and reagent breakdowns on hover. Each profession's list is saved per character when you open its profession window. Required skill, recipe item and difficulty breakpoints (orange / yellow / green / gray) come from game data baked into the addon (`Data/RecipeData.lua`); the window shows the recipe item's tooltip when there is one. Trainer-only recipes aren't in that data, so their skill level is picked up when you visit a trainer.

Profit = output AH price × quantity × 0.95 (AH cut) − reagent cost. Reagent cost uses the cheaper of the AH price and the merchant price Auctionator has seen (Auctionator records a vendor's prices when you open it). `?` / "unpriced" means some reagents have no price yet, so cost is understated.

Recipe items are matched to recipes through the baked data. Trainer entries (and recipe items missing from that data) are matched by name, using an index built the first time you open each profession window (rebuilt only when that profession's recipe count changes). Until then, recipe tooltips show a hint.

## Commands

- `/prp` — open options (also under Options → AddOns): toggle tooltip Cost/Value/Profit lines and recipe-list profit
- `/prp all` (or `/prp a`) — toggle the recipe list showing all recipes
- `/prp unlearned` (or `/prp u`) — toggle the recipe list showing unlearned recipes only
- `/prp status` — list indexed professions
- `/prp debug` — toggle debug output (how recipe items/trainer entries were resolved)

## Development

Mirror the addon into the game's AddOns folder and keep it synced while you edit:

```bash
powershell -ExecutionPolicy Bypass -File scripts/watch.ps1
```

Pass `-AddOnsPath "<path>\Interface\AddOns"` to target a different install. It deploys to `AddOns\ProfessionRecipeProfit`, skipping `scripts/` and dot-files.

### Recipe data

`Data/RecipeData.lua` is generated from [wago.tools](https://wago.tools) DB2 exports (SkillLine, SkillLineAbility, ItemEffect, ItemXItemEffect, ItemSparse). Regenerate it after a patch:

```bash
python scripts/build_recipe_data.py                  # latest wowf build
python scripts/build_recipe_data.py --build 1.60.1.71309
```
