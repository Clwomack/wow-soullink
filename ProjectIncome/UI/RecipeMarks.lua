-- Project Income - a gold * in the profession window's recipe list beside every recipe you could make
-- once you have bought what a vendor sells. Everything else it needs - ore, cloth, herbs, leather - is
-- in your bags already. Blizzard's own [n] beside a name still says how many you can make without
-- buying anything, so the two together answer "what can I make here, and what must I buy first".
--
-- Drawn on Blizzard's rows through the hook Blizzard gives addons for exactly this (ScrollUtil's
-- initialized-frame callback). Nothing of theirs is replaced or wrapped, so the list keeps working in
-- combat and nothing we do here can taint it.
local ADDON, SW = ...
local M = {}
SW.RecipeMarks = M

local bySpell                                       -- [recipe spell] = row from Data/Recipes.lua
local marks = setmetatable({}, { __mode = "k" })    -- [Blizzard's row] = our "*"
local routeMarks = setmetatable({}, { __mode = "k" }) -- [Blizzard's row] = our "< guide"
local chanceMarks = setmetatable({}, { __mode = "k" }) -- [Blizzard's row] = its skill-up chance
M.routeSpell = nil                                    -- the recipe the guide wants crafted now
M.rank = nil                                          -- the open profession's skill, for the chances
local hooked = false

local function Recipe(spell)
    if not bySpell then
        bySpell = {}
        for _, data in pairs(SW.Data.professions) do
            for _, r in ipairs(data[2]) do bySpell[r[1]] = r end
        end
    end
    return bySpell[spell]
end

--- Whether a vendor sells this item: a vendor reagent in the game data, or anything this account
--- has seen on a merchant.
function M.FromVendor(id)
    local facts = SW.Data.items[id]
    if facts and facts[1] > 0 then return true end
    return SW.DB().vendor[id] ~= nil
end

--- True when the bags hold enough of every material a vendor does NOT sell to make the recipe once.
--- A recipe our data does not have gets no mark: silence rather than a guess.
function M.Ready(spell)
    local r = spell and Recipe(spell)
    if not r then return false end
    local mats = r[10]
    if #mats == 0 then return false end
    for i = 1, #mats, 2 do
        local id, need = mats[i], mats[i + 1]
        if not M.FromVendor(id) and (C_Item.GetItemCount(id) or 0) < need then return false end
    end
    return true
end

-- Only our own professions. A guildie's linked recipe list, or an NPC crafting for us, is not
-- something the bags can make.
local function Mine()
    if not (Professions and Professions.InLocalCraftingMode) then return true end
    local ok, mine = pcall(Professions.InLocalCraftingMode)
    return ok and mine and true or false
end

-- "< guide" after the recipe the guide's current step wants, so it can be found in the list at a glance.
local function RouteMark(row, info, after)
    local m = routeMarks[row]
    local show = info and M.routeSpell and info.recipeID == M.routeSpell and Mine()
    if not show then
        if m then m:Hide() end
        return
    end
    if not m then
        m = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        m:SetText("|cff66bbff< guide|r")
        routeMarks[row] = m
    end
    m:ClearAllPoints()
    m:SetPoint("LEFT", after, "RIGHT", 4, 0)
    m:Show()
end

-- "72%" after a learned recipe that still gives skill: the chance one craft of it gives a point at your
-- skill now (Plan.SkillUpChance), as Skillet and the other levelling addons show it. Grey recipes get
-- none. Drawn again on every skill-up (PROFESSION_UPDATED), so it is always the next craft's chance.
local function ChanceMark(row, info, after)
    local m = chanceMarks[row]
    local p = info and info.learned and M.rank and SW.Settings().chanceMarks ~= false and Mine()
        and SW.Plan.SkillUpChance(info.recipeID, M.rank)
    if not (p and p > 0) then
        if m then m:Hide() end
        return
    end
    if not m then
        m = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        chanceMarks[row] = m
    end
    m:SetText(("|cffb0b0b0%s|r"):format(SW.Plan.ChanceText(p)))
    m:ClearAllPoints()
    m:SetPoint("LEFT", after, "RIGHT", 4, 0)
    m:Show()
end

local function Shown(fs)
    return fs and fs:IsShown() and fs or nil
end

local function Mark(row, node)
    local data = node and node.GetData and node:GetData()
    local info = type(data) == "table" and data.recipeInfo
    local after = (row.Count and row.Count:IsShown() and row.Count) or row.Label
    local star = marks[row]
    local show = info and info.learned and SW.Settings().recipeMarks and Mine() and M.Ready(info.recipeID)
    if show then
        if not star then
            star = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            star:SetText("*")
            marks[row] = star
        end
        -- After Blizzard's " [3] " when it is there (it ends in a space), else straight after the name.
        star:ClearAllPoints()
        if row.Count and row.Count:IsShown() then
            star:SetPoint("LEFT", row.Count, "RIGHT", 0, 0)
        else
            star:SetPoint("LEFT", row.Label, "RIGHT", 2, 0)
        end
        star:Show()
    elseif star then
        star:Hide()
    end
    if not row.Label then return end
    -- in a row: the name, Blizzard's [3], our *, "< guide", the chance
    RouteMark(row, info, Shown(star) or after)
    ChanceMark(row, info, Shown(routeMarks[row]) or Shown(star) or after)
end
M.Mark = Mark    -- for the offline tests

local function ScrollBox()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local list = page and page.RecipeList
    return list and list.ScrollBox
end

--- Redraw the marks on the rows already showing: the bags changed, or the setting did.
function M.Refresh()
    if not hooked then return end
    local prof = SW.Prof.OpenLine()
    M.routeSpell = prof and SW.PROFESSIONS[prof] and SW.CraftFlow and SW.CraftFlow.Want(prof) or nil
    M.rank = prof and SW.PROFESSIONS[prof] and SW.CharProf(prof).rank or nil
    local box = ScrollBox()
    if not box then return end
    box:ForEachFrame(function(row, node) Mark(row, node) end)
end

-- The recipe list exists once Blizzard's profession window has loaded, which is by the time it opens.
local function Hook()
    if hooked then return end
    local box = ScrollBox()
    if not (box and ScrollUtil and ScrollUtil.AddInitializedFrameCallback) then return end
    hooked = true
    ScrollUtil.AddInitializedFrameCallback(box, function(_, row, node) Mark(row, node) end, M, false)
end

SW.Listen("PROFESSION_OPEN", function()
    Hook()
    M.Refresh()
end)
SW.Listen("MERCHANT_CHANGED", M.Refresh)
SW.Listen("PROFESSION_UPDATED", function() SW.Coalesce("recipeMarksRoute", 0.3, M.Refresh) end)
SW.On("BAG_UPDATE_DELAYED", function()
    if hooked and ProfessionsFrame and ProfessionsFrame:IsShown() then
        SW.Coalesce("recipeMarks", 0.2, M.Refresh)
    end
end)
