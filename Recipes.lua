local _, ns = ...

local Recipes = {}
ns.Recipes = Recipes

local BASIC_REAGENT = Enum.CraftingReagentType and Enum.CraftingReagentType.Basic

-- spellID -> recipe, or false for spells that aren't recipes. Recipe definitions are
-- static, so this lives for the session only.
local recipeCache = {}

local function BuildRecipe(spellID)
  local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, spellID, false)
  if not ok or not schematic then
    return nil
  end

  local recipe = {
    spellID = spellID,
    name = schematic.name,
    outputItemID = schematic.outputItemID,
    outputQty = math.max(1, ((schematic.quantityMin or 1) + (schematic.quantityMax or 1)) / 2),
    reagents = {},
  }
  for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
    local reagent = slot.reagents and slot.reagents[1]
    if reagent and reagent.itemID and (BASIC_REAGENT == nil or slot.reagentType == BASIC_REAGENT) then
      table.insert(recipe.reagents, { itemID = reagent.itemID, qty = slot.quantityRequired or 1 })
    end
  end

  if not recipe.outputItemID and #recipe.reagents == 0 then
    return nil
  end
  return recipe
end

function Recipes.Get(spellID)
  if not spellID then
    return nil
  end
  local recipe = recipeCache[spellID]
  if recipe == nil then
    recipe = BuildRecipe(spellID) or false
    recipeCache[spellID] = recipe
  end
  return recipe or nil
end

-- Name index -----------------------------------------------------------------
-- Maps recipe names to spellIDs per profession so recipe items and trainer entries
-- can be resolved. Rebuilt only when a profession's recipe count changes.

local function IsOwnProfessionView()
  for _, check in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting" }) do
    local fn = C_TradeSkillUI[check]
    if fn and fn() then
      return false
    end
  end
  return true
end

local function UpdateNameIndex()
  if not IsOwnProfessionView() then
    return
  end
  local info = C_TradeSkillUI.GetBaseProfessionInfo()
  local professionID = info and info.professionID
  if not professionID or professionID == 0 then
    return
  end

  local recipeIDs = C_TradeSkillUI.GetAllRecipeIDs()
  if not recipeIDs or #recipeIDs == 0 then
    return
  end
  local entry = ns.db.nameIndex[professionID]
  local byName
  if entry and entry.count == #recipeIDs then
    ns.Debug("name index for profession %d up to date (%d recipes)", professionID, #recipeIDs)
  else
    byName = {}
  end

  -- Learned status changes without the recipe count changing, so this is rescanned every time.
  local recipes = {}
  local categoryNames = {}
  local loggedFields = false
  for _, recipeID in ipairs(recipeIDs) do
    local recipeInfo = C_TradeSkillUI.GetRecipeInfo(recipeID)
    if recipeInfo then
      if byName and recipeInfo.name then
        byName[recipeInfo.name] = recipeID
      end
      local learned = recipeInfo.learned ~= false
      if learned or not recipeInfo.hiddenUnlessLearned then
        if not loggedFields and not learned and ns.db.debug then
          loggedFields = true
          -- Shows which fields this client provides (e.g. if a skill requirement exists).
          local keys = {}
          for key, value in pairs(recipeInfo) do
            table.insert(keys, key .. "=" .. tostring(value))
          end
          table.sort(keys)
          ns.Debug("recipeInfo fields: %s", table.concat(keys, ", "))
        end
        local categoryID = recipeInfo.categoryID
        if categoryID and categoryNames[categoryID] == nil then
          local categoryInfo = C_TradeSkillUI.GetCategoryInfo and C_TradeSkillUI.GetCategoryInfo(categoryID)
          categoryNames[categoryID] = categoryInfo and categoryInfo.name or false
        end
        table.insert(recipes, {
          recipeID = recipeID,
          learned = learned or nil,
          icon = recipeInfo.icon,
          category = categoryID and categoryNames[categoryID] or nil,
        })
      end
    end
  end

  if byName then
    ns.db.nameIndex[professionID] = { count = #recipeIDs, name = info.professionName, byName = byName }
    ns.Debug("indexed %d recipes for profession %d", #recipeIDs, professionID)
  end

  local characterKey = ns.CharacterKey()
  ns.db.professions[characterKey] = ns.db.professions[characterKey] or {}
  ns.db.professions[characterKey][professionID] = { name = info.professionName, scanned = time(), recipes = recipes }
  ns.Debug("%d recipes saved for profession %d", #recipes, professionID)
  if ns.UI.RefreshRecipeList then
    ns.UI.RefreshRecipeList()
  end
end

-- Saved recipe lists -------------------------------------------------------------

-- professionID -> { name, scanned, recipes = { { recipeID, learned, icon, category } } }
-- for the current character.
function Recipes.GetProfessions()
  return ns.db.professions[ns.CharacterKey()] or {}
end

local IsSpellKnown = (C_SpellBook and C_SpellBook.IsSpellKnown) or IsPlayerSpell

function Recipes.IsLearned(recipeID)
  return IsSpellKnown and IsSpellKnown(recipeID) or false
end

-- Learning a recipe away from the profession window (e.g. at a trainer) doesn't rescan,
-- so mark it in the saved list directly.
local function OnSpellLearned(spellID)
  if type(spellID) ~= "number" then
    return
  end
  for _, profession in pairs(Recipes.GetProfessions()) do
    for _, saved in ipairs(profession.recipes) do
      if saved.recipeID == spellID and not saved.learned then
        saved.learned = true
        ns.Debug("learned recipe %d", spellID)
        if ns.UI.RefreshRecipeList then
          ns.UI.RefreshRecipeList()
        end
      end
    end
  end
end
ns.RegisterEvent("NEW_RECIPE_LEARNED", OnSpellLearned)
ns.RegisterEvent("LEARNED_SPELL_IN_SKILL_LINE", OnSpellLearned)

-- The event fires in bursts; handle each burst once.
local updatePending = false
ns.RegisterEvent("TRADE_SKILL_LIST_UPDATE", function()
  if updatePending then
    return
  end
  updatePending = true
  C_Timer.After(0, function()
    updatePending = false
    UpdateNameIndex()
  end)
end)

function Recipes.FindByName(name)
  for _, entry in pairs(ns.db.nameIndex) do
    local spellID = entry.byName[name]
    if spellID then
      return spellID
    end
  end
end

-- Recipe items -----------------------------------------------------------------

-- recipe itemID -> spellID from the baked game data.
local bakedItemSpells
local function GetBakedItemSpell(itemID)
  if not bakedItemSpells then
    bakedItemSpells = {}
    for spellID, baked in pairs(ns.RecipeData and ns.RecipeData.recipes or {}) do
      if baked[2] > 0 then
        bakedItemSpells[baked[2]] = spellID
      end
    end
  end
  return bakedItemSpells[itemID]
end

local recipeItemCache = {}

function Recipes.GetForRecipeItem(itemID, itemName)
  local spellID = recipeItemCache[itemID]
  if not spellID then
    local _, itemSpellID = C_Item.GetItemSpell(itemID)
    local bakedSpellID = GetBakedItemSpell(itemID)
    if bakedSpellID and Recipes.Get(bakedSpellID) then
      spellID = bakedSpellID
      ns.Debug("item %d -> spell %d (baked)", itemID, spellID)
    elseif itemSpellID and Recipes.Get(itemSpellID) then
      spellID = itemSpellID
      ns.Debug("item %d -> spell %d (item spell)", itemID, spellID)
    else
      itemName = itemName or C_Item.GetItemNameByID(itemID)
      if itemName then
        -- Strip the "Recipe: " / "Pattern: " / "Formula: " etc. prefix.
        spellID = Recipes.FindByName(itemName:match("^[^:]+:%s*(.+)$") or itemName)
        ns.Debug("item %d -> spell %s (name '%s')", itemID, tostring(spellID), itemName)
      end
    end
    -- Misses aren't cached: the name index may grow when another profession is opened.
    recipeItemCache[itemID] = spellID
  end
  return Recipes.Get(spellID)
end

-- Recipe item / skill requirement --------------------------------------------------
-- The game API has no link from a recipe to its recipe item or required skill. Both
-- are baked in from the game data (Data/RecipeData.lua), but trainer-only recipes
-- aren't covered there, so anything seen in game (recipe item tooltips, trainer
-- visits) is remembered too and takes precedence.

local bakedRecipes = ns.RecipeData and ns.RecipeData.recipes or {}

local function GetBaked(spellID, field)
  local baked = bakedRecipes[spellID]
  local value = baked and baked[field]
  return value and value > 0 and value or nil
end

local function GetExtra(spellID, create)
  local extra = ns.db.recipeExtra[spellID]
  if not extra and create then
    extra = {}
    ns.db.recipeExtra[spellID] = extra
  end
  return extra
end

local function SetSkillRequirement(spellID, skill)
  skill = tonumber(skill)
  if not skill or skill <= 0 then
    return
  end
  local extra = GetExtra(spellID, true)
  if extra.skill ~= skill then
    extra.skill = skill
    ns.Debug("recipe %d requires skill %d", spellID, skill)
  end
end

-- "Requires %s (%d)" -> "^Requires (.+) %((%d+)%)$"
local SKILL_PATTERN
if ITEM_MIN_SKILL then
  local pattern = ITEM_MIN_SKILL:gsub("([%(%)%.%-%+%[%]%^%$%*%?])", "%%%1")
  pattern = pattern:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
  SKILL_PATTERN = "^" .. pattern .. "$"
end

function Recipes.RememberRecipeItem(spellID, itemID, tooltipLines)
  local extra = GetExtra(spellID, true)
  extra.item = itemID
  if SKILL_PATTERN and tooltipLines then
    for _, line in ipairs(tooltipLines) do
      local _, skill = (line.leftText or ""):match(SKILL_PATTERN)
      if skill then
        SetSkillRequirement(spellID, skill)
        break
      end
    end
  end
end

function Recipes.GetRecipeItem(spellID)
  local extra = GetExtra(spellID)
  return extra and extra.item or GetBaked(spellID, 2)
end

function Recipes.GetSkillRequirement(spellID)
  local extra = GetExtra(spellID)
  return extra and extra.skill or GetBaked(spellID, 1)
end

-- Ranks where the recipe turns yellow, green and gray (no more skill ups), or nil.
function Recipes.GetDifficulty(spellID)
  local yellow, gray = GetBaked(spellID, 3), GetBaked(spellID, 4)
  if not gray then
    return nil
  end
  local green = yellow and math.floor((yellow + gray) / 2)
  return yellow, green, gray
end

-- Record the skill requirement of every recipe the trainer lists.
local function ScanTrainer()
  if not (GetNumTrainerServices and GetTrainerServiceSkillReq) then
    return
  end
  for index = 1, GetNumTrainerServices() do
    local name, _, serviceType = GetTrainerServiceInfo(index)
    local spellID = name and serviceType ~= "header" and Recipes.FindByName(name)
    if spellID then
      local _, skill = GetTrainerServiceSkillReq(index)
      SetSkillRequirement(spellID, skill)
    end
  end
  if ns.UI.RefreshRecipeList then
    ns.UI.RefreshRecipeList()
  end
end
ns.RegisterEvent("TRAINER_SHOW", ScanTrainer)
ns.RegisterEvent("TRAINER_UPDATE", ScanTrainer)

-- Trainer services ---------------------------------------------------------------

function Recipes.GetForTrainerService(index, tooltipData)
  local id = tooltipData and tooltipData.id
  ns.Debug("trainer service %d: tooltip type %s id %s", index, tostring(tooltipData and tooltipData.type), tostring(id))
  local recipe = id and Recipes.Get(id)
  if recipe then
    return recipe
  end
  local name = GetTrainerServiceInfo(index)
  return name and Recipes.Get(Recipes.FindByName(name))
end
