local _, ns = ...

-- Window listing the current character's recipes (scanned whenever a profession
-- window is opened) with their cost / value / profit, optionally unlearned only.

local UI = ns.UI

local ROW_HEIGHT = 22
local NAME_LEFT = 28
local GRAY = CreateColor(0.6, 0.6, 0.6)
local SORT_ARROW = "Interface\\Buttons\\UI-SortArrow"

-- right: offset of the column's right edge from the row's right edge.
local COLUMNS = {
  { key = "name", label = "Recipe", justify = "LEFT" },
  { key = "skill", label = "Skill", width = 40, right = -230, justify = "RIGHT" },
  { key = "cost", label = "Cost", width = 70, right = -156, justify = "RIGHT" },
  { key = "value", label = "Value", width = 70, right = -82, justify = "RIGHT" },
  { key = "profit", label = "Profit", width = 70, right = -8, justify = "RIGHT" },
}
local NAME_RIGHT = -276

-- skill line ID -> current skill rank, or nil if the character doesn't have it.
local function GetCurrentSkill(professionID)
  for _, index in pairs({ GetProfessions() }) do
    local _, _, rank, _, _, _, skillLine = GetProfessionInfo(index)
    if skillLine == professionID then
      return rank
    end
  end
end

-- Recipe difficulty colors, as in the profession window.
local DIFFICULTY_COLORS = {
  CreateColor(1, 0.5, 0.25), -- orange: guaranteed skill up
  CreateColor(1, 1, 0), -- yellow
  CreateColor(0.25, 0.75, 0.25), -- green
  CreateColor(0.5, 0.5, 0.5), -- gray: no skill up
}

-- "245 265 275 285" in difficulty colors (unknown ranks as "?"), or nil without data.
local function FormatDifficulty(learn, yellow, green, gray)
  if not (learn or gray) then
    return nil
  end
  local parts = {}
  for i, rank in ipairs({ learn or false, yellow or false, green or false, gray or false }) do
    parts[i] = rank and DIFFICULTY_COLORS[i]:WrapTextInColorCode(tostring(rank)) or GRAY:WrapTextInColorCode("?")
  end
  return table.concat(parts, " ")
end

local state = { sortKey = "profit", ascending = false, search = "", unlearnedOnly = true }
local frame

local function Compare(a, b)
  local key = state.sortKey
  if key == "name" then
    if a.name ~= b.name then
      if state.ascending then
        return a.name < b.name
      end
      return a.name > b.name
    end
  else
    local av, bv = a[key], b[key]
    if av ~= bv then
      -- Unpriced entries always go last.
      if av == nil then
        return false
      elseif bv == nil then
        return true
      elseif state.ascending then
        return av < bv
      end
      return av > bv
    end
    if a.name ~= b.name then
      return a.name < b.name
    end
  end
  return a.recipeID < b.recipeID
end

local function BuildEntries(professionID, profession)
  local entries = {}
  local unlearned = 0
  for _, saved in ipairs(profession.recipes) do
    local learned = saved.learned or ns.Recipes.IsLearned(saved.recipeID)
    local recipe = not (learned and state.unlearnedOnly) and ns.Recipes.Get(saved.recipeID)
    local name = recipe and (recipe.name or ("Recipe " .. saved.recipeID))
    if recipe and (state.search == "" or name:lower():find(state.search, 1, true)) then
      local result = ns.Pricing.GetRecipeProfit(recipe)
      if not learned then
        unlearned = unlearned + 1
      end
      table.insert(entries, {
        recipeID = saved.recipeID,
        recipe = recipe,
        learned = learned,
        professionID = professionID,
        skill = ns.Recipes.GetSkillRequirement(saved.recipeID),
        name = name,
        icon = saved.icon,
        category = saved.category,
        cost = result.cost,
        value = result.value,
        profit = result.profit,
        missing = #result.missing,
      })
    end
  end
  table.sort(entries, Compare)
  for index, entry in ipairs(entries) do
    entry.index = index
  end
  return entries, unlearned
end

-- Rows ------------------------------------------------------------------------

local GetQualityColor = (C_Item and C_Item.GetItemQualityColor) or GetItemQualityColor
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function ShowRowTooltip(row)
  local entry = row.entry
  if not entry then
    return
  end
  local recipe = entry.recipe
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  -- Prefer the recipe item's own tooltip (it shows the skill requirement); trainer-only
  -- recipes have none, so show the recipe spell, as trainers do.
  local recipeItemID = ns.Recipes.GetRecipeItem(entry.recipeID)
  if recipeItemID then
    -- Our own lines are added below; keep the recipe item hook from duplicating them.
    UI.suppressRecipeItemTooltip = true
    GameTooltip:SetItemByID(recipeItemID)
    UI.suppressRecipeItemTooltip = false
  else
    GameTooltip:SetSpellByID(entry.recipeID)
  end

  GameTooltip:AddLine(" ")
  if entry.category then
    GameTooltip:AddLine(GRAY:WrapTextInColorCode(entry.category))
  end
  if not (entry.learned or state.unlearnedOnly) then
    GameTooltip:AddLine("Not learned", RED_FONT_COLOR:GetRGB())
  end
  local difficulty = FormatDifficulty(entry.skill, ns.Recipes.GetDifficulty(entry.recipeID))
  if difficulty then
    GameTooltip:AddLine("Difficulty: " .. difficulty, 1, 1, 1)
  end
  GameTooltip:AddLine(NORMAL_FONT_COLOR:WrapTextInColorCode("Reagents"))
  for _, reagent in ipairs(recipe.reagents) do
    local name = C_Item.GetItemNameByID(reagent.itemID)
    if not name then
      C_Item.RequestLoadItemDataByID(reagent.itemID)
      name = RETRIEVING_ITEM_INFO or ("item:" .. reagent.itemID)
    end
    local unitCost = ns.Pricing.GetUnitCost(reagent.itemID)
    local cost = unitCost and ns.Pricing.FormatMoney(unitCost * reagent.qty) or GRAY:WrapTextInColorCode("unpriced")
    GameTooltip:AddDoubleLine(string.format("%dx %s", reagent.qty, name), cost, 1, 1, 1, 1, 1, 1)
  end

  GameTooltip:AddLine(" ")
  for _, line in ipairs(UI.GetProfitLines(recipe)) do
    GameTooltip:AddDoubleLine(line.label, line.text, 1, 0.82, 0, 1, 1, 1)
  end
  if recipe.outputItemID then
    GameTooltip:AddLine(GRAY:WrapTextInColorCode("Shift-click to link the crafted item"))
  end
  GameTooltip:Show()
end

local function OnRowClick(row)
  local recipe = row.entry and row.entry.recipe
  if not (recipe and recipe.outputItemID and IsModifiedClick("CHATLINK")) then
    return
  end
  local _, link = GetItemInfo(recipe.outputItemID)
  local insertLink = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
  if link and insertLink then
    insertLink(link)
  end
end

local function CreateRowWidgets(row)
  row.stripe = row:CreateTexture(nil, "BACKGROUND")
  row.stripe:SetAllPoints()
  row.stripe:SetColorTexture(1, 1, 1, 0.04)

  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
  row.icon:SetPoint("LEFT", 4, 0)

  row.columns = {}
  for _, column in ipairs(COLUMNS) do
    local text = row:CreateFontString(nil, "OVERLAY", column.key == "name" and "GameFontHighlight" or "GameFontHighlightSmall")
    text:SetJustifyH(column.justify)
    text:SetWordWrap(false)
    if column.key == "name" then
      text:SetPoint("LEFT", NAME_LEFT, 0)
      text:SetPoint("RIGHT", NAME_RIGHT, 0)
    else
      text:SetPoint("RIGHT", column.right, 0)
      text:SetWidth(column.width)
    end
    row.columns[column.key] = text
  end

  row:SetScript("OnEnter", ShowRowTooltip)
  row:SetScript("OnLeave", GameTooltip_Hide)
  row:SetScript("OnClick", OnRowClick)
end

local function InitRow(row, entry)
  if not row.columns then
    CreateRowWidgets(row)
  end
  row.entry = entry
  row.stripe:SetShown(entry.index % 2 == 0)
  row.icon:SetTexture(entry.icon or (entry.recipe.outputItemID and C_Item.GetItemIconByID(entry.recipe.outputItemID)) or 134400)
  -- With learned recipes listed too, unlearned ones get a desaturated icon.
  row.icon:SetDesaturated(not (entry.learned or state.unlearnedOnly))

  local name = row.columns.name
  name:SetText(entry.name)
  local quality = entry.recipe.outputItemID and C_Item.GetItemQualityByID(entry.recipe.outputItemID)
  if quality and GetQualityColor then
    -- Only take r, g, b: the 4th return is a hex string, not alpha.
    local r, g, b = GetQualityColor(quality)
    name:SetTextColor(r, g, b)
  else
    name:SetTextColor(1, 1, 1)
  end

  local Pricing = ns.Pricing
  local unsure = entry.missing > 0 and "?" or ""
  row.columns.cost:SetText(Pricing.FormatShort(entry.cost, true) .. unsure)
  row.columns.value:SetText(entry.value and Pricing.FormatShort(entry.value, true) or GRAY:WrapTextInColorCode("no price"))
  if entry.skill then
    local current = GetCurrentSkill(entry.professionID)
    local color = (not entry.learned and current and entry.skill > current) and RED_FONT_COLOR or HIGHLIGHT_FONT_COLOR
    row.columns.skill:SetText(color:WrapTextInColorCode(tostring(entry.skill)))
  else
    row.columns.skill:SetText(GRAY:WrapTextInColorCode("?"))
  end
  if entry.profit then
    row.columns.profit:SetText(UI.ProfitColor(entry.profit):WrapTextInColorCode(Pricing.FormatShort(entry.profit) .. unsure))
  else
    row.columns.profit:SetText(GRAY:WrapTextInColorCode("--"))
  end
end

-- Window ----------------------------------------------------------------------

local function SetTitle(text)
  if frame.SetTitle then
    frame:SetTitle(text)
  elseif frame.TitleText then
    frame.TitleText:SetText(text)
  elseif frame.TitleContainer and frame.TitleContainer.TitleText then
    frame.TitleContainer.TitleText:SetText(text)
  end
end

local function UpdateHeaders()
  for _, header in ipairs(frame.headers) do
    local active = header.key == state.sortKey
    header.text:SetTextColor((active and HIGHLIGHT_FONT_COLOR or NORMAL_FONT_COLOR):GetRGB())
    header.arrow:SetShown(active)
    if active then
      if state.ascending then
        header.arrow:SetTexCoord(0, 0.5625, 1, 0)
      else
        header.arrow:SetTexCoord(0, 0.5625, 0, 1)
      end
      header.arrow:ClearAllPoints()
      local offset = header.text:GetStringWidth() + 3
      if header.justify == "LEFT" then
        header.arrow:SetPoint("LEFT", header, "LEFT", offset, 0)
      else
        header.arrow:SetPoint("RIGHT", header, "RIGHT", -offset, 0)
      end
    end
  end
end

local function GetSortedProfessions()
  local list = {}
  for professionID, profession in pairs(ns.Recipes.GetProfessions()) do
    table.insert(list, { id = professionID, profession = profession })
  end
  table.sort(list, function(a, b)
    return (a.profession.name or "") < (b.profession.name or "")
  end)
  return list
end

local Refresh

local function UpdateProfessionButtons(list)
  local previous
  for index, item in ipairs(list) do
    local button = frame.professionButtons[index]
    if not button then
      button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
      button:SetHeight(22)
      button:SetScript("OnClick", function(self)
        state.selected = self.professionID
        Refresh()
      end)
      frame.professionButtons[index] = button
    end
    button.professionID = item.id
    button:SetText(item.profession.name or tostring(item.id))
    button:SetWidth(button:GetFontString():GetStringWidth() + 24)
    button:ClearAllPoints()
    if previous then
      button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
    else
      button:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -30)
    end
    if item.id == state.selected then
      button:LockHighlight()
    else
      button:UnlockHighlight()
    end
    button:Show()
    previous = button
  end
  for index = #list + 1, #frame.professionButtons do
    frame.professionButtons[index]:Hide()
  end
end

function Refresh()
  if not (frame and frame:IsShown()) then
    return
  end

  local list = GetSortedProfessions()
  local selected
  for _, item in ipairs(list) do
    if item.id == state.selected then
      selected = item
    end
  end
  selected = selected or list[1]
  state.selected = selected and selected.id
  UpdateProfessionButtons(list)
  UpdateHeaders()

  local profession = selected and selected.profession
  local title = state.unlearnedOnly and "Unlearned Recipes" or "Recipes"
  SetTitle(profession and (title .. " - " .. (profession.name or "")) or title)

  local entries, unlearned = {}, 0
  if profession then
    entries, unlearned = BuildEntries(selected.id, profession)
  end
  frame.scrollBox:SetDataProvider(CreateDataProvider(entries), ScrollBoxConstants.RetainScrollPosition)

  if not profession then
    frame.emptyText:SetText("Open a profession window to scan its recipes.")
  elseif #entries == 0 then
    frame.emptyText:SetText(state.search ~= "" and "No matching recipes."
      or (state.unlearnedOnly and "No unlearned recipes." or "No recipes."))
  end
  frame.emptyText:SetShown(#entries == 0)

  if profession then
    local count = state.unlearnedOnly and string.format("%d recipes", #entries)
      or string.format("%d recipes (%d unlearned)", #entries, unlearned)
    frame.status:SetText(string.format("%s · scanned %s", count, date("%b %d %H:%M", profession.scanned)))
  else
    frame.status:SetText("")
  end
end
UI.RefreshRecipeList = Refresh

local function CreateHeaders()
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetPoint("BOTTOMLEFT", frame.Inset, "TOPLEFT", 4, 2)
  bar:SetPoint("BOTTOMRIGHT", frame.Inset, "TOPRIGHT", -26, 2)
  bar:SetHeight(18)

  frame.headers = {}
  for _, column in ipairs(COLUMNS) do
    local header = CreateFrame("Button", nil, bar)
    header.key = column.key
    header.justify = column.justify
    header:SetHeight(18)
    if column.key == "name" then
      header:SetPoint("LEFT", NAME_LEFT, 0)
      header:SetPoint("RIGHT", NAME_RIGHT, 0)
    else
      header:SetPoint("RIGHT", column.right, 0)
      header:SetWidth(column.width)
    end
    header.text = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header.text:SetAllPoints()
    header.text:SetJustifyH(column.justify)
    header.text:SetText(column.label)
    header.arrow = header:CreateTexture(nil, "OVERLAY")
    header.arrow:SetTexture(SORT_ARROW)
    header.arrow:SetSize(9, 8)
    header:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    header:SetScript("OnClick", function()
      if state.sortKey == column.key then
        state.ascending = not state.ascending
      else
        state.sortKey = column.key
        state.ascending = column.key == "name" or column.key == "skill"
      end
      Refresh()
    end)
    table.insert(frame.headers, header)
  end
end

local function CreateWindow()
  frame = CreateFrame("Frame", "ProfessionRecipeProfitRecipeListFrame", UIParent, "ButtonFrameTemplate")
  -- New frames start shown; start hidden so the first toggle opens it (and fires OnShow).
  frame:Hide()
  if ButtonFrameTemplate_HidePortrait then
    ButtonFrameTemplate_HidePortrait(frame)
  end
  frame:SetSize(600, 560)
  frame:SetPoint("CENTER")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetScript("OnShow", Refresh)
  tinsert(UISpecialFrames, frame:GetName())
  frame.professionButtons = {}

  frame.Inset:ClearAllPoints()
  frame.Inset:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -78)
  frame.Inset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, 28)

  local scrollBox = CreateFrame("Frame", nil, frame.Inset, "WowScrollBoxList")
  scrollBox:SetPoint("TOPLEFT", 4, -4)
  scrollBox:SetPoint("BOTTOMRIGHT", -26, 4)
  local scrollBar = CreateFrame("EventFrame", nil, frame.Inset, "MinimalScrollBar")
  scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 8, 0)
  scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 8, 0)
  local view = CreateScrollBoxListLinearView()
  view:SetElementExtent(ROW_HEIGHT)
  view:SetElementInitializer("Button", InitRow)
  ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
  frame.scrollBox = scrollBox

  frame.emptyText = frame.Inset:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  frame.emptyText:SetPoint("CENTER")

  CreateHeaders()

  frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  frame.status:SetPoint("BOTTOMLEFT", 14, 10)

  local search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
  search:SetSize(150, 20)
  search:SetPoint("BOTTOMRIGHT", -12, 5)
  search:SetAutoFocus(false)
  search:HookScript("OnTextChanged", function(self)
    state.search = strtrim(self:GetText()):lower()
    Refresh()
  end)

  local unlearnedOnly = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  unlearnedOnly:SetSize(24, 24)
  unlearnedOnly:SetPoint("RIGHT", search, "LEFT", -100, 0)
  local label = unlearnedOnly.Text or unlearnedOnly.text or unlearnedOnly:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:ClearAllPoints()
  label:SetPoint("LEFT", unlearnedOnly, "RIGHT", 0, 1)
  label:SetFontObject("GameFontNormalSmall")
  label:SetText("Unlearned only")
  unlearnedOnly:SetScript("OnClick", function(self)
    state.unlearnedOnly = self:GetChecked() and true or false
    Refresh()
  end)
  frame.unlearnedOnly = unlearnedOnly
end

-- Opens the window listing unlearned recipes only, or all of them. Running the same
-- command again closes it; the other one switches the list.
function UI.ToggleRecipeList(unlearnedOnly)
  if not frame then
    CreateWindow()
  end
  if frame:IsShown() and state.unlearnedOnly == unlearnedOnly then
    frame:Hide()
    return
  end
  state.unlearnedOnly = unlearnedOnly
  frame.unlearnedOnly:SetChecked(unlearnedOnly)
  if frame:IsShown() then
    Refresh()
  else
    frame:Show()
  end
end
