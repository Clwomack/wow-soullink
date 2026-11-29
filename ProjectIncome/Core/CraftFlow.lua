-- Project Income - from the guide straight to the right line of the profession window.
--
-- The player's job on every step is the same three moves: open the profession, find the recipe in a
-- list of a hundred, type how many. This file does all three:
--
--   * Open: a real click on a secure button that casts the profession, exactly like clicking it in the
--     spellbook. It is laid invisibly over the guide's own "Open" button only while the mouse is on it
--     and only out of combat, so nothing protected ever lives inside the guide's own frames (a secure
--     child would lock the whole guide in combat).
--   * Find: Blizzard's recipe list selects and scrolls to the recipe (its own SelectRecipe), with the
--     page's SelectRecipe as the fallback when a search or a filter hides the line.
--   * Amount: the "Create All" spinner gets the number of crafts the step still needs. Blizzard clamps
--     it to what the bags can make, so what is shown is always something the Create button can do.
--
-- With "follow the route" on (the default) the same happens when the player opens the profession
-- window themselves, and again whenever the step changes while it is open - but only while the
-- selection is still the one we made, so a player browsing other recipes is never yanked back.
local ADDON, SW = ...
local CF = {}
SW.CraftFlow = CF

local pending          -- { prof, spell, n, at } waiting for the profession window to be ready
local lastAuto         -- the recipe we selected last
local lastN            -- and the amount we filled in
local overlay          -- the secure button, created out of combat on first use

local function Page()
    return ProfessionsFrame and ProfessionsFrame.CraftingPage
end

--- The profession window is open, showing this profession of ours.
function CF.OpenFor(prof)
    return ProfessionsFrame and ProfessionsFrame:IsShown() and SW.Prof.IsOpen(prof) or false
end

--- The spell that opens a profession (Mining's window is Smelting).
function CF.SpellName(prof)
    if prof == 186 then
        local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(2656)
        return name or "Smelting"
    end
    return SW.ProfName(prof)
end

--- What the guide wants crafted right now: the recipe (or the tool before it) and how many.
function CF.Want(prof)
    local cur = prof and SW.Plan.Current(prof)
    if not cur or cur.done or not cur.step then return nil end
    local tool = cur.tool
    if tool and tool.buy then return nil end
    local spell = tool and tool.spell or cur.step.spell
    local n = tool and 1 or cur.left
    return spell, n, cur
end

--- The recipe the profession window is showing, when the client says.
function CF.Selected()
    local page = Page()
    local form = page and page.SchematicForm
    if form and form.GetRecipeInfo then
        local ok, info = pcall(form.GetRecipeInfo, form)
        if ok and info then return info.recipeID end
    end
    return nil
end

local function SetAmount(n)
    local page = Page()
    local box = page and page.CreateMultipleInputBox
    if not (box and box.SetValue and n and n > 0) then return end
    pcall(box.SetValue, box, n)
end

--- Select a learned recipe in the open profession window and fill in how many. True when it worked.
function CF.Select(spell, n)
    local page = Page()
    if not page or not spell then return false end
    local info = C_TradeSkillUI.GetRecipeInfo(spell)
    if not info or not info.learned then return false end
    local done = false
    local list = page.RecipeList
    if list and list.SelectRecipe then
        local ok, found = pcall(list.SelectRecipe, list, info, true)
        done = ok and found ~= nil
    end
    if not done and page.SelectRecipe then
        local ok = pcall(page.SelectRecipe, page, info)
        done = ok
    end
    if not done then
        SW.dbg("craft flow: could not select %s", tostring(spell))
        return false
    end
    lastAuto, lastN = spell, n
    -- Blizzard resets the spinner when a recipe is selected, sometimes a frame later: set it after.
    SetAmount(n)
    C_Timer.After(0, function() SetAmount(n) end)
    C_Timer.After(0.2, function() SetAmount(n) end)
    if SW.RecipeMarks and SW.RecipeMarks.Refresh then SW.RecipeMarks.Refresh() end
    return true
end

--- Show this step in the profession window: select it now when the window is open, else remember it
--- for when the window opens.
function CF.Show(prof, spell, n)
    if CF.OpenFor(prof) then
        return CF.Select(spell, n)
    end
    pending = { prof = prof, spell = spell, n = n, at = GetTime() }
    return false
end

local function ApplyPending(prof)
    if not pending or pending.prof ~= prof or GetTime() - pending.at > 30 then
        pending = nil
        return false
    end
    local p = pending
    pending = nil
    -- the list fills in over a frame or two after the profession's data arrives
    local function try(left)
        if CF.Select(p.spell, p.n) or left <= 0 then return end
        C_Timer.After(0.15, function() try(left - 1) end)
    end
    try(4)
    return true
end

local function Follow()
    return SW.Settings().followRoute ~= false
end

-- The player opened the window (or our button did): go to the step.
SW.Listen("PROFESSION_OPEN", function(prof)
    if ApplyPending(prof) then return end
    if not Follow() or not SW.PROFESSIONS[prof] then return end
    local spell, n = CF.Want(prof)
    if spell and SW.Prof.Knows(prof, spell) then
        C_Timer.After(0.05, function() CF.Select(spell, n) end)
    end
end)

-- A craft finished, a recipe was learned: when the step moved on and the window still shows the
-- recipe we picked, move with it. Anything else on screen is the player's choice and stays.
SW.Listen("PROFESSION_UPDATED", function(prof)
    if not Follow() or not CF.OpenFor(prof) then return end
    SW.Coalesce("craftFlowFollow", 0.3, function()
        local spell, n = CF.Want(prof)
        if not spell or not SW.Prof.Knows(prof, spell) then return end
        local shown = CF.Selected()
        if shown and lastAuto and shown ~= lastAuto then return end    -- the player's own pick
        if spell == shown then
            -- same recipe, fewer crafts left (or the next step of it): keep the amount honest
            if n ~= lastN then
                lastN = n
                SetAmount(n)
            end
            return
        end
        CF.Select(spell, n)
    end)
end)

-- ---------------------------------------------------------------------------
-- The secure "open the profession" click
-- ---------------------------------------------------------------------------
local function RecipeName(spell)
    if SW.UI and SW.UI.RecipeName then return SW.UI.RecipeName(spell) end
    return tostring(spell)
end

local function Overlay()
    if overlay then return overlay end
    if InCombatLockdown() then return nil end
    overlay = CreateFrame("Button", "ProjectIncomeOpenProfession", UIParent, "SecureActionButtonTemplate")
    overlay:SetFrameStrata("TOOLTIP")
    overlay:RegisterForClicks("AnyUp", "AnyDown")
    overlay:SetAttribute("type", "spell")
    overlay:Hide()
    -- the mouse is on the overlay now, not on the guide's button: keep its tooltip and highlight
    overlay:SetScript("OnEnter", function(self)
        local under = self.under
        if under and under.flowTooltip then under.flowTooltip(self, under) end
    end)
    overlay:SetScript("OnLeave", function(self)
        if self.under then self.under:UnlockHighlight() end
        GameTooltip:Hide()
        self.under = nil
        if not InCombatLockdown() then self:Hide() end
    end)
    overlay:SetScript("PreClick", function(self)
        if InCombatLockdown() then return end
        local under = self.under
        local open = self.prof and CF.OpenFor(self.prof)
        -- already open on this profession: casting it again would close it
        self:SetAttribute("type", (not open) and "spell" or nil)
        if under and under.flowSpell and not open then
            pending = { prof = under.flowProf, spell = under.flowSpell, n = under.flowN, at = GetTime() }
        end
    end)
    overlay:SetScript("PostClick", function(self, _, down)
        if down then return end
        local under = self.under
        if under and under.flowSpell and CF.OpenFor(under.flowProf) and not pending then
            CF.Select(under.flowSpell, under.flowN)
        end
    end)
    return overlay
end

--- Called from the guide's Open button OnEnter: lay the secure click over it (out of combat).
--- Returns true when the overlay is in place; the button's own OnClick is then never reached.
function CF.Cover(btn)
    if CF.OpenFor(btn.flowProf) then return false end
    local o = Overlay()
    if not o or InCombatLockdown() then return false end
    o.prof, o.under = btn.flowProf, btn
    o:SetAttribute("spell", CF.SpellName(btn.flowProf))
    -- Placed by screen position, not anchored to the button: a protected frame anchored to the guide
    -- would make the guide's own frames unmovable in combat.
    local left, bottom, w, h = btn:GetLeft(), btn:GetBottom(), btn:GetWidth(), btn:GetHeight()
    if not (left and bottom and w and h) then return false end
    local k = btn:GetEffectiveScale() / UIParent:GetEffectiveScale()
    o:ClearAllPoints()
    o:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * k, bottom * k)
    o:SetSize(w * k, h * k)
    o:Show()
    if not btn.flowHideHooked then
        btn.flowHideHooked = true
        btn:HookScript("OnHide", function(self)
            if overlay and overlay.under == self and not InCombatLockdown() then
                overlay.under = nil
                overlay:Hide()
            end
        end)
    end
    btn:LockHighlight()
    if btn.flowTooltip then btn.flowTooltip(o, btn) end
    return true
end

--- Take the overlay off whatever it covers. It is placed by screen position, so when the rows under it
--- scroll or are redrawn it would sit over a different recipe than the one it was laid for.
function CF.Uncover()
    if not (overlay and overlay:IsShown()) or InCombatLockdown() then return end
    if overlay.under then overlay.under:UnlockHighlight() end
    overlay.under = nil
    overlay:Hide()
    GameTooltip:Hide()
end

--- The guide's Open button: what it does when the overlay is not on it (combat, or the window is
--- already open) - select straight away, or say what to do.
function CF.Click(btn)
    local prof, spell, n = btn.flowProf, btn.flowSpell, btn.flowN
    if CF.OpenFor(prof) then
        if not CF.Select(spell, n) then
            SW.msg("couldn't find %s in the list - clear the window's search box and filters.", RecipeName(spell))
        end
        return
    end
    if InCombatLockdown() then
        SW.msg("|cffff6060can't open a profession in combat|r - after the fight, click again.")
        return
    end
    -- the overlay missed the click (very first hover in combat): queue it and say how
    pending = { prof = prof, spell = spell, n = n, at = GetTime() }
    SW.msg("open %s - Project Income will go straight to the recipe and fill in %d.", CF.SpellName(prof), n or 1)
end

-- Combat is about to lock secure frames: put the overlay away while it still can be.
SW.On("PLAYER_REGEN_DISABLED", function()
    if overlay and overlay:IsShown() then
        if overlay.under then overlay.under:UnlockHighlight() end
        overlay.under = nil
        overlay:Hide()
    end
end)

-- Test hooks for the offline harness.
CF._pending = function() return pending end
CF._overlay = function() return overlay end

--- /pi check: whether this client has every hook the craft flow uses. Open a profession first.
function CF.Check()
    local page = Page()
    local function yes(v) return v and "|cff40bf40yes|r" or "|cffff6060no|r" end
    SW.msg("craft flow check (open a profession window first for the last four):")
    SW.msg("  SecureActionButtonTemplate: %s   C_TradeSkillUI.GetRecipeInfo: %s",
        yes(true), yes(C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo))
    SW.msg("  ProfessionsFrame: %s   CraftingPage: %s", yes(ProfessionsFrame), yes(page))
    SW.msg("  RecipeList:SelectRecipe: %s   page:SelectRecipe: %s",
        yes(page and page.RecipeList and page.RecipeList.SelectRecipe), yes(page and page.SelectRecipe))
    SW.msg("  SchematicForm:GetRecipeInfo: %s   CreateMultipleInputBox:SetValue: %s",
        yes(page and page.SchematicForm and page.SchematicForm.GetRecipeInfo),
        yes(page and page.CreateMultipleInputBox and page.CreateMultipleInputBox.SetValue))
    local prof = SW.Prof.OpenLine()
    if prof then
        local spell, n = CF.Want(prof)
        SW.msg("  open: %s - the guide wants %s x%s; selected now: %s", SW.ProfName(prof), tostring(spell),
            tostring(n), tostring(CF.Selected()))
    end
end
