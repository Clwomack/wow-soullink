-- Project Income - the guide window: Guide / Route / Shopping / Trainers / Income (+ Settings).
-- Opens beside the profession window for that profession, or on its own from /pi and the minimap button.
local ADDON, SW = ...
local U = SW.UI
local Plan = SW.Plan

-- The main panel's width and the window's height. The player can drag the corner to resize; what
-- they choose is saved (ProjectIncomeDB.size) and these follow it.
local W, H = 400, 560
local MIN_W, MIN_H, MAX_W, MAX_H = 400, 420, 900, 1100
-- [local mod: shopping beside the route] the window grows to the right by this much and the shopping
-- list gets its own panel there, so the route and what to buy for it are on screen together.
local SHOP_W = 300
local function SplitShop() return SW.Settings().splitShop ~= false end
local function FullW() return W + (SplitShop() and SHOP_W or 0) end
-- The goblin-gold header: the treasure-chest badge sits on the top-left corner, half off the frame
-- like a seal, with the title beside it in a row of its own. Everything under that row - the
-- profession picker, the tabs, the page - starts TOP lower than it did under Blizzard's frame.
local TOP = 14
-- Where the tabs, the page and the price note start, measured like TOP. It was TOP and two rows of
-- switches more (Vendor / AH return, then luck) until 1.5 left one route with only luck to choose,
-- which sits on the profession row where Cheapest / Fastest was.
local DOWN = TOP
local LOGO = 80
local BAND_H = 70          -- the darker band behind the title and profession rows
local BAND_MINI_H = 44     -- the minimal window has the title row only
local ROW = 26
-- A list is a column of facts and sits tighter than the route's own steps, which are things to go
-- and do. These are row HEIGHTS, and the step between rows is the same number - the two drifted
-- apart once and every row overlapped the next by eight pixels.
local TIGHT = 18
local HEADER = 22
local STATUS_W = 16      -- the Route's status column: one icon per step (STEP_STATUS)
local CRAFTS_W = 34      -- the Route's crafts column, beside the skill: about how many crafts a step takes

-- What a route step's status icon means, in the order the legend lists them. The column replaced
-- "*" and "*?" in front of names, which needed a legend under the list to be read at all.
local STEP_STATUS = {
    known   = { tex = "Interface\\RaidFrame\\ReadyCheck-Ready",       text = "You know it" },
    trainer = { tex = "Interface\\GossipFrame\\TrainerGossipIcon",    text = "Learn it at a trainer" },
    guess   = { tex = "Interface\\Icons\\INV_Misc_QuestionMark",      text = "Learn it at a trainer - the skill it needs is our estimate" },
    npc     = { tex = "Interface\\Icons\\INV_Misc_Book_09",           text = "Only one NPC teaches it - click for a map pin" },
    quests  = { tex = "Interface\\GossipFrame\\AvailableQuestIcon",   text = "Do that NPC's quests first - click for a map pin" },
    recipe  = { tex = "Interface\\Icons\\INV_Scroll_03",              text = "Buy or find the recipe item" },
    quest   = { tex = "Interface\\GossipFrame\\ActiveQuestIcon",      text = "A quest teaches it" },
}
local STATUS_ORDER = { "known", "trainer", "guess", "npc", "quests", "recipe", "quest" }

-- The chance one craft of the step's recipe gives a point at `rank` (Plan.SkillUpChance), written into
-- `fmt` ("%s" is the "72%"), or "" when there is nothing to say: no colours, or grey. It moves with every
-- skill-up, as the card is drawn again on each one.
local function ChanceNote(step, rank, fmt)
    if not (step and step.yellow and step.grey and rank) then return "" end
    local p = SW.Solver.Chance(step.yellow, step.grey, rank)
    if p <= 0 then return "" end
    return fmt:format(Plan.ChanceText(p))
end

local win
local views = {}          -- [id] = { frame, build, refresh }
-- Items a row is waiting on for something other than the name (quality, use level): the redraw that
-- finishes the row comes when the client sends them (GET_ITEM_INFO_RECEIVED, at the end of this file).
local itemWaits = {}
local NO_ONE = {}         -- "none of your other characters has any": shared, never written to
-- The settings live in the YippYapp window (LibForever); the gear in the corner opens them. Without the
-- lib they stay a tab of our own, so nothing is stranded.
local HOSTED_SETTINGS = false
-- Five tabs. The Route comes first and is where the window opens: it is the whole plan, and every
-- row of it acts (open the recipe, go and train). The Guide is the one step in front of you, with
-- its materials and the Craft button. Then what to buy, who teaches it, and what the profession
-- earns once it is levelled. "now" is the Guide's id.
local DEFAULT_VIEW = "route"
local VIEW_ORDER = { { value = "route", label = "Route" }, { value = "now", label = "Guide" },
                     { value = "shop", label = "Shopping" },
                     { value = "trainers", label = "Trainers" },
                     { value = "income", label = "Income" },
                     { value = "settings", label = "Settings" } }
-- ids from before the tabs were merged (saved views, slash commands, other callers)
local VIEW_ALIAS = { learn = "trainers", arcanite = "income", xmute = "income" }

local AltMenu   -- "or make this instead" (defined below, used by the Now view's widgets)

-- A price we do not have. Project Income never invents one: vendor prices and an auction scan are facts,
-- and everything else is simply unknown until the player scans.
local function NoPrice(src) return src == "unknown" or src == nil end

-- "12g 30s", or plain words when the price is not something we know.
local function Cost(copper, partial)
    if copper == nil then return "|cff8a8a8ano price|r" end
    return (partial and "|cff8a8a8aat least|r " or "") .. SW.MoneyShort(copper)
end

-- "1g 04s", "12s 40c", "35c", without colours, so a whole amount can take one: a profit's green or a
-- loss's red.
local function Coins(copper)
    copper = math.floor(math.abs(copper or 0) + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then return ("%dg %02ds"):format(g, s) end
    if s > 0 then return ("%ds %02dc"):format(s, c) end
    return ("%dc"):format(c)
end

-- A profit or a loss: green "+12s 40c", red "-1g 04s"; a trailing "?" when a material had no price, so
-- the loss is at least that.
local function PL(net, known)
    return (net >= 0 and "|cff8fd35a+" or "|cffff6060-") .. Coins(net) .. "|r" .. (known == false and "|cff8a8a8a?|r" or "")
end

-- The route rows' two profit/loss columns, planned then actual, at the row's right end, with the crafts
-- and cost moved in to their left.
local PL_W = 64

local function SetPL(r, planned, actual)
    if not r.pl then r.pl = U.Text(r, "GameFontHighlightSmall", "RIGHT") end
    if not r.plActual then r.plActual = U.Text(r, "GameFontHighlightSmall", "RIGHT") end
    r.plActual:ClearAllPoints()
    r.plActual:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    r.plActual:SetWidth(PL_W)
    r.plActual:SetText(actual or "")
    r.plActual:Show()
    r.pl:ClearAllPoints()
    r.pl:SetPoint("RIGHT", r.plActual, "LEFT", -6, 0)
    r.pl:SetWidth(PL_W)
    r.pl:SetText(planned or "")
    r.pl:Show()
    r.right:ClearAllPoints()
    r.right:SetPoint("RIGHT", r.pl, "LEFT", -8, 0)
end

-- An actual column with nothing made there yet
local NOT_YET = "|cff8a8a8a-|r"

local function TierOf(rank)
    for _, t in ipairs(SW.TIERS) do
        if rank < t.cap then return t end
    end
    return SW.TIERS[#SW.TIERS]
end

-- An item's name, while the client is still loading it, and if it never arrives.
local function ItemText(id)
    local name, waits = SW.ItemName(id)
    if name then return U.ItemQualityColor(id) .. name .. "|r" end
    if waits > 6 then return ("|cff8a8a8aUnknown item (%d)|r"):format(id) end
    return "|cff8a8a8aLoading...|r"
end

-- Tier-1 camp recipes: the quest "Camping 101: <Profession>" (from a camping NPC, not the trainer) at skill 20.
local CAMP_QUEST_HINT = "taught by the quest \"Camping 101\" from a camping NPC (not the trainer) once your "
    .. "skill is 20."

-- What "we think skill N" is worth, measured against the 45 trainer requirements this addon has
-- recorded from the game itself, plus four First Aid ones cross-checked against wowhead: the only
-- property we hold to is that it is never EARLY. See DECISIONS.md for what that cost and why.
local GUESS_NOTE = "We only know the trainer's real number once you have stood in front of one. Until "
    .. "then we go by when the recipe turns yellow, which in every requirement we have been able to "
    .. "check is at or after the real one - so we would rather say later than send you to a trainer "
    .. "who will not teach you. Open any trainer for this profession once and the plan turns exact."

-- Why part of a bill has no price: before any auction prices it's a hint to scan; after a scan, the item
-- simply wasn't listed (or Auctionator/TSM has no price for it).
local function NoPriceNote()
    local status = SW.Prices.Status()
    if status == "none" or status == "stale" then
        return "Only vendor prices are known. Open the auction house and press Scan prices for the rest."
    end
    return "Materials nobody was selling have no price - they are counted as unknown, not guessed."
end

-- True only when every material has a real vendor price behind it.
local function AllFromVendor(mats)
    if not mats or #mats == 0 then return false end
    for _, m in ipairs(mats) do
        if m.priceSource ~= "vendor" then return false end
    end
    return true
end

-- Tags on a route row have to read plainly on their own: if one needs explaining, it is the wrong words.
local function SourceTag(src)
    if src == "r" then return "|cff8a8a8a(you need the recipe first)|r" end
    if src == "q" then return "|cff8a8a8a(from a quest)|r" end
    if src == "c" then return "|cff8a8a8a(from the camping quest)|r" end
    local spec = src and src:match("^s:(.+)$")
    if spec then return ("|cff8a8a8a(needs %s)|r"):format(spec) end
    return ""
end

-- Where a step's recipe comes from, for one you don't know yet: the trainer, or a recipe item -
-- and what it costs when one is for sale (that price is in the route's total).
local function StepSource(s, known)
    if known then return "" end
    if s.buyRecipe then
        -- a vendor recipe says which vendor (Data/RecipeVendors.lua): "vendor" alone sends nobody anywhere
        local where = s.buyRecipe.src == "vendor" and SW.RecipeVendorWhere(s.buyRecipe.item)
        return ("|cff66bbff(buy recipe: %s %s)|r"):format(where or (s.buyRecipe.src == "vendor" and "vendor" or "AH"),
            SW.MoneyShort(s.buyRecipe.cost))
    end
    local sp = SW.Special and SW.Special.For(s.spell)
    if sp then return "" end   -- said by the marker in front of the name (UniquePrefix)
    if s.source == "t" or s.source == "a" then return "|cff8a8a8a(trainer)|r" end
    return SourceTag(s.source)
end

-- The marker in front of a recipe only one NPC teaches, in place of "*" / "*?": a map pin
-- and that NPC's name. nil for anything else.
-- A yellow "!" like the game's quest giver when the NPC wants quests done first, a book otherwise.
local QUEST_ICON = "|TInterface\\GossipFrame\\AvailableQuestIcon:18:18|t"
local BOOK_ICON = "|TInterface\\Icons\\INV_Misc_Book_09:18:18|t"
local function UniquePrefix(spell, known)
    if known then return nil end
    local sp = SW.Special and SW.Special.For(spell)
    if not sp then return nil end
    return ("%s |cffff9933%s%s:|r "):format(sp.unlocked and BOOK_ICON or QUEST_ICON, sp.who,
        sp.unlocked and "" or " (quests first)")
end

-- Special trainers and map pins, for every row that names an NPC.
local PIN_RGB = { 0.4, 0.73, 1 }
local function PinTip(tt, who)
    tt:AddLine(("Click for a map pin to %s."):format(who), PIN_RGB[1], PIN_RGB[2], PIN_RGB[3], true)
end
local Q_DONE = "|TInterface\\RaidFrame\\ReadyCheck-Ready:16:16|t"
local Q_TODO = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:16:16|t"
-- The quests a special NPC wants first: done or not, and for the open ones what to bring (have / need).
local function QuestLines(tt, sp)
    if not sp.quests then return end
    tt:AddLine(" ")
    tt:AddLine(sp.unlock or "Quests first:", 1, 0.82, 0.3, true)
    for _, q in ipairs(sp.quests) do
        tt:AddDoubleLine(("%s %s"):format(q.done and Q_DONE or Q_TODO, q.name),
            q.done and "|cff40d040done|r" or ("|cff8a8a8alevel %d|r"):format(q.level or 1), 1, 1, 1, 1, 1, 1)
        if not q.done then
            for _, it in ipairs(q.items or {}) do
                local have = C_Item.GetItemCount(it[1], true) or 0
                tt:AddDoubleLine(("      %dx %s"):format(it[2], ItemText(it[1])),
                    (have >= it[2] and "|cff40d040" or "|cffffffff") .. ("%d/%d|r"):format(math.min(have, it[2]), it[2]),
                    0.85, 0.85, 0.85, 1, 1, 1)
            end
            if not q.items and q.need then tt:AddLine("      " .. q.need, 0.85, 0.85, 0.85, true) end
            if q.note then tt:AddLine("      " .. q.note, 0.6, 0.6, 0.6, true) end
        end
    end
end

local function SpecialTip(tt, sp)
    tt:AddLine(" ")
    tt:AddLine(("Not at the normal trainer: %s, %s (skill %d)."):format(sp.who, sp.where, sp.learn or 0),
        1, 0.6, 0.2, true)
    if sp.note then tt:AddLine(sp.note, 0.85, 0.85, 0.85, true) end
    QuestLines(tt, sp)
    PinTip(tt, sp.who)
end
-- The tooltip and click for a recipe row: a special trainer adds its lines and a map pin.
-- A recipe you know, with its profession window open: clicking the row selects it there, with `n`
-- (the step's crafts) filled in.
local function SpecialRow(r, spell, known, baseTip, prof, n)
    local sp = (not known) and SW.Special and SW.Special.For(spell)
    if sp then
        r.tipExtra = function(tt) if baseTip then baseTip(tt) end SpecialTip(tt, sp) end
        r:SetScript("OnMouseUp", function() SW.Pins.Drop(sp.who, sp.where) end)
    elseif known and prof and SW.CraftFlow then
        r.tipExtra = function(tt)
            if baseTip then baseTip(tt) end
            if SW.CraftFlow.OpenFor(prof) then
                tt:AddLine("Click: show it in your profession window.", 0.4, 0.73, 1, true)
            end
        end
        r:SetScript("OnMouseUp", function(self)
            -- a route row that opens its recipe: the overlay missed (combat) or the window is open
            if self.flowSpell then SW.CraftFlow.Click(self) return end
            if SW.CraftFlow.OpenFor(prof) and not InCombatLockdown() then SW.CraftFlow.Select(spell, n) end
        end)
    else
        r.tipExtra = baseTip
        r:SetScript("OnMouseUp", nil)
    end
end

-- A step that makes its own intermediates says which and how many: those are crafts of their own, and
-- the skill they give is already counted in the plan (Solver "make your own").
local function MakeList(step, crafts)
    local parts = {}
    for _, m in ipairs(step.make or {}) do
        -- the items, not the crafts: Cured Rugged Hide comes two at a time, so 10 needed is 5 crafts
        local made = math.ceil(crafts * m.per - 1e-6) * (m.qty or 1)
        parts[#parts + 1] = ("%d %s"):format(made, SW.ItemName(m.item) or ("item " .. m.item))
    end
    return table.concat(parts, ", ")
end

local function MakeTag(step, crafts)
    -- intermediates made up front (Solver "make them first"): every one the route uses after this
    if step.madeFor then
        local names, seen = {}, {}
        for _, u in ipairs(step.madeFor.users) do
            local name = SW.ItemName(u.item) or U.RecipeName(u.spell)
            if name and not seen[name] then seen[name] = true; names[#names + 1] = name end
        end
        local extra = step.madeFor.extra or 0
        return (" |cff8fd35a(%s %d the route uses%s%s)|r"):format(extra > 0 and "the" or "all", step.madeFor.need,
            #names > 0 and (": " .. table.concat(names, ", ")) or "",
            extra > 0 and ("; and %d more for skill - sell them"):format(extra) or "")
    end
    -- and the steps that use them: on their list, made, not bought
    for _, m in ipairs(step.mats or {}) do
        if m.priceSource == "made" then
            return (" |cff8fd35a(uses %d %s you made)|r"):format(math.ceil((m.per or 0) * crafts - 1e-6),
                SW.ItemName(m.id) or ("item " .. m.id))
        end
    end
    if not step.make then return "" end
    return (" |cff8fd35a(make the %s yourself)|r"):format(MakeList(step, crafts))
end

-- What the materials for a step mean for the player: already in the bags, or simply buyable.
local MatsTag
function SW.MatsTagForTest(step) return MatsTag(step) end
MatsTag = function(step)
    if step.haveMats then
        -- "have" counts the bank, but a craft takes from the bags: say so before anyone buys more
        for _, m in ipairs(step.mats or {}) do
            if (C_Item.GetItemCount(m.id) or 0) < (m.per or 0) * (step.crafts or 1) then
                return " |cff40bf40(you have the mats,|r |cff6fa8ffsome in your bank|r|cff40bf40)|r"
            end
        end
        return " |cff40bf40(you have the mats)|r"
    end
    if step.vendorOnly and AllFromVendor(step.mats) then return " |cff40bf40(mats from a vendor)|r" end
    return ""
end

-- ---------------------------------------------------------------------------
-- Now
-- ---------------------------------------------------------------------------
-- Click on an enchant's target slot (full and minimal view): pick the item from a menu, right-click clears.
local function TargetSlotClick(self, button)
    local spell = self.spell
    if not spell then return end
    if button == "RightButton" then
        SW.Enchant.choice[spell] = false
        SW.RefreshWindow()
        return
    end
    local current, targets = SW.Enchant.Target(spell)
    if not targets or #targets == 0 then return end
    MenuUtil.CreateContextMenu(self, function(_, root)
        root:CreateTitle("Enchant onto")
        for _, t in ipairs(targets) do
            local label = ("|T%s:16|t %s%s"):format(U.ItemIcon(t.id), t.link or ItemText(t.id),
                t.equipped and " |cffff6060(worn)|r" or "")
            root:CreateRadio(label, function() return current and current.guid == t.guid end, function()
                SW.Enchant.choice[spell] = t.guid
                SW.RefreshWindow()
            end)
        end
        root:CreateRadio("No target", function() return current == nil end, function()
            SW.Enchant.choice[spell] = false
            SW.RefreshWindow()
        end)
    end)
end

-- The Craft button's job for a step (full and minimal view): what it crafts and what it says.
local function CraftClick(self)
    if not (self.spell and self.n and self.n > 0) then return end
    if SW.CraftFlow and not InCombatLockdown() and SW.CraftFlow.Selected() ~= self.spell then
        SW.CraftFlow.Select(self.spell, self.n)
    end
    SW.CraftStep(self.spell, self.n, self.enchant)
end

-- "Open <profession> (n)": the profession window on this step's recipe, with the amount filled in.
-- The click itself is a secure one laid over the button while the mouse is on it (Core/CraftFlow.lua).
local function OpenButton(parent, w)
    local b = U.Button(parent, "Open", w, 24)
    b.flowTooltip = function(owner, btn)
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
        GameTooltip:AddLine(("Open %s on this recipe"):format(SW.ProfName(btn.flowProf)), 1, 0.82, 0.3)
        GameTooltip:AddLine(("Opens your profession window on |cffffffff%s|r with |cffffffff%d|r filled in. "
            .. "Then press Create (or Craft here). As you level, the window moves to the next recipe "
            .. "on its own."):format(U.RecipeName(btn.flowSpell), btn.flowN or 1), 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end
    b:SetScript("OnEnter", function(self)
        if not SW.CraftFlow.Cover(self) then self.flowTooltip(self, self) end
    end)
    b:SetScript("OnLeave", function(self)
        local o = SW.CraftFlow._overlay()
        if o and o.under == self and o:IsShown() then return end
        GameTooltip:Hide()
    end)
    b:SetScript("OnClick", function(self) SW.CraftFlow.Click(self) end)
    return b
end

local function SetupOpenButton(b, prof, cur, short)
    local tool = cur.tool
    b.flowProf, b.flowSpell, b.flowN = prof, tool and tool.spell or cur.step.spell, tool and 1 or cur.left
    b:SetText(short and ("Open %s (%d)"):format(SW.ProfName(prof), b.flowN)
        or ("Open %s  |cffffffff(%d)|r"):format(SW.ProfName(prof), b.flowN))
end

local function SetupCraftButton(btn, cur, prof)
    local s, tool = cur.step, cur.tool
    local isEnchant = not tool and SW.Enchant.IsEnchant(s)
    local n = cur.craftable
    btn.spell, btn.n, btn.enchant = tool and tool.spell or s.spell, n, isEnchant
    if n <= 0 then
        return false                                    -- nothing to press: the caller says so in words
    elseif isEnchant and SW.Enchant.OneAtATime(s.spell) then
        btn:SetText(("Enchant  (%d left)"):format(cur.left))   -- onto an item the game takes one click per cast
    else
        btn:SetText(("Craft %d"):format(n))
    end
    btn:SetEnabled(true)
    return true
end

-- ---------------------------------------------------------------------------
-- The journey strip: where you are, where you are going, and the three things every step asks
-- (have the recipe, have the materials, craft). Sits above the Guide's card and never scrolls.
-- ---------------------------------------------------------------------------
local JOURNEY_H = 62
local STAGE_DONE = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t"
local STAGE_TODO = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14:14|t"
local STAGE_NOW = "|TInterface\\ChatFrame\\ChatFrameExpandArrow:14:14|t"

local SelectViewRef      -- SelectView, defined further down
local ShowIntro          -- the first-run walkthrough, defined below

local function StagePill(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(20)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.text = U.Text(b, "GameFontHighlightSmall", "LEFT", false)
    b.text:SetPoint("LEFT", 6, 0)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    b:SetScript("OnEnter", function(self)
        if not self.tipTitle then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(self.tipTitle, 1, 0.82, 0.3)
        if self.tipText then GameTooltip:AddLine(self.tipText, 0.85, 0.85, 0.85, true) end
        if self.tipHint then GameTooltip:AddLine(self.tipHint, 0.4, 0.73, 1, true) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self) if self.action then self.action() end end)
    return b
end

local function BuildJourney(f)
    local j = CreateFrame("Frame", nil, f)
    j:SetPoint("TOPLEFT", 0, 0)
    j:SetPoint("TOPRIGHT", -2, 0)
    j:SetHeight(JOURNEY_H)
    j.left = U.Text(j, "GameFontNormal", "LEFT")
    j.left:SetPoint("TOPLEFT", 4, -2)
    j.right = U.Text(j, "GameFontHighlightSmall", "RIGHT")
    j.right:SetPoint("TOPRIGHT", -26, -4)
    j.help = CreateFrame("Button", nil, j)
    j.help:SetSize(18, 18)
    j.help:SetPoint("TOPRIGHT", -2, 0)
    local q = j.help:CreateTexture(nil, "ARTWORK")
    q:SetAllPoints()
    q:SetTexture("Interface\\FriendsFrame\\InformationIcon")
    local qh = j.help:CreateTexture(nil, "HIGHLIGHT")
    qh:SetAllPoints()
    qh:SetColorTexture(1, 1, 1, 0.15)
    j.help:SetScript("OnClick", function() if ShowIntro then ShowIntro(f, true) end end)
    j.help:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("How Project Income works", 1, 0.82, 0.3)
        GameTooltip:AddLine("A one-page walkthrough of the guide.", 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    j.help:SetScript("OnLeave", function() GameTooltip:Hide() end)

    j.bar = CreateFrame("StatusBar", nil, j)
    j.bar:SetPoint("TOPLEFT", 4, -20)
    j.bar:SetPoint("TOPRIGHT", -4, -20)
    j.bar:SetHeight(10)
    j.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    j.bar:SetStatusBarColor(0.95, 0.7, 0.2)
    j.bar:SetMinMaxValues(0, 1)
    j.bar.bg = j.bar:CreateTexture(nil, "BACKGROUND")
    j.bar.bg:SetAllPoints()
    j.bar.bg:SetColorTexture(0, 0, 0, 0.5)
    j.bar.text = U.Text(j.bar, "GameFontHighlightSmall", "CENTER")
    j.bar.text:SetPoint("CENTER", 0, 0)
    j.bar.text:SetFont(j.bar.text:GetFont(), 9, "OUTLINE")
    j.pills = {}
    for i = 1, 3 do j.pills[i] = StagePill(j) end
    f.journey = j
end

-- ---------------------------------------------------------------------------
-- Stuck at a rank's cap: nothing crafted counts until the next rank is trained, so that is the
-- one thing the Guide says first - who teaches it, where, and what it needs.
-- ---------------------------------------------------------------------------
-- The character level each rank needs in Classic, which Forever keeps.
local TIER_LEVEL = { Journeyman = 10, Expert = 20, Artisan = 35 }
local BANNER_H = 66

local function RankBlock(prof)
    local cp = prof and SW.CharProf(prof)
    if not (cp and cp.has) then return nil end
    local rank, max = SW.Prof.Rank(prof), cp.max or 0
    if max <= 0 or rank < max then return nil end
    if max >= math.min(SW.Target(prof), SW.Ceiling(prof)) then return nil end
    local tier, idx
    for i, t in ipairs(SW.TIERS) do
        if t.cap > max then tier, idx = t, i break end
    end
    if not tier then return nil end
    -- Classic titles run one rank ahead: an "Artisan Alchemist" teaches Expert. So a rank's teachers
    -- are the trainers ranked one above it, or higher.
    local mine = UnitFactionGroup and UnitFactionGroup("player") == "Horde" and "H" or "A"
    local hint = SW.Special and SW.Special.RankTrainer(prof, tier.name)
    local who = {}
    for _, t in ipairs(SW.Data.trainerList or {}) do
        if t.p == prof and (t.r or 0) >= idx + 1 and (t.f == mine or t.f == "AH") then who[#who + 1] = t end
    end
    table.sort(who, function(a, b)
        local ah, bh = hint and a.n == hint.who or false, hint and b.n == hint.who or false
        if ah ~= bh then return ah end
        if (a.r or 0) ~= (b.r or 0) then return (a.r or 0) < (b.r or 0) end
        return a.n < b.n
    end)
    return { tier = tier, max = max, rank = rank, level = TIER_LEVEL[tier.name], trainers = who, hint = hint,
             extra = SW.Special and SW.Special.ExtraRankTrainer(prof, tier.name) }
end
SW.RankBlockForTest = RankBlock

local function BuildBanner(f)
    local b = CreateFrame("Button", nil, f)
    b:SetPoint("TOPLEFT", 0, -JOURNEY_H)
    b:SetPoint("TOPRIGHT", -2, -JOURNEY_H)
    b:SetHeight(BANNER_H)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(0.25, 0.1, 0.02, 0.55)
    b.edge = b:CreateTexture(nil, "BORDER")
    b.edge:SetPoint("TOPLEFT")
    b.edge:SetPoint("BOTTOMLEFT")
    b.edge:SetWidth(3)
    b.edge:SetColorTexture(1, 0.5, 0.25, 0.95)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.06)
    b.head = U.Text(b, "GameFontNormal", "LEFT")
    b.head:SetPoint("TOPLEFT", 10, -7)
    b.body = U.Text(b, "GameFontHighlightSmall", "LEFT", true)
    b.body:SetPoint("TOPLEFT", b.head, "BOTTOMLEFT", 0, -3)
    b.body:SetPoint("RIGHT", b, "RIGHT", -8, 0)
    b.pin = U.Text(b, "GameFontHighlightSmall", "LEFT", true)
    b.pin:SetPoint("TOPLEFT", b.body, "BOTTOMLEFT", 0, -3)
    b.pin:SetPoint("RIGHT", b, "RIGHT", -8, 0)
    b:SetScript("OnClick", function(self)
        local t = self.first
        if t and t.m then SW.Pins.DropAt(t.m, t.x, t.y, t.n)
        elseif t and t.who then SW.Pins.Drop(t.who, t.where) end
    end)
    b:SetScript("OnEnter", function(self)
        local blk = self.blk
        if not blk then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(("Who teaches %s %s"):format(blk.tier.name, self.profName), 1, 0.82, 0.3)
        for i, t in ipairs(blk.trainers) do
            if i > 6 then break end
            GameTooltip:AddDoubleLine(t.n, t.z, 1, 1, 1, 0.7, 0.7, 0.7)
        end
        if blk.extra then GameTooltip:AddDoubleLine(blk.extra.who, blk.extra.where, 1, 1, 1, 0.7, 0.7, 0.7) end
        GameTooltip:AddLine("From the game's NPC titles (Classic): Forever may have moved some. The Trainers tab "
            .. "lists every trainer with a map pin.", 0.6, 0.6, 0.6, true)
        PinTip(GameTooltip, self.first and (self.first.n or self.first.who))
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    f.banner = b
end

local function DrawBanner(f, prof)
    local blk = RankBlock(prof)
    local b = f.banner
    local top = JOURNEY_H
    if blk and b then
        local name = SW.ProfName(prof)
        local level = UnitLevel and UnitLevel("player") or 0
        b.blk, b.profName = blk, name
        b.head:SetText(("|cffff8040Train %s %s first|r"):format(blk.tier.name, name))
        local needs = {}
        if blk.tier.need and blk.rank < blk.tier.need then needs[#needs + 1] = ("skill %d"):format(blk.tier.need) end
        if blk.level then
            needs[#needs + 1] = level >= blk.level and ("level %d |cff40bf40(you're %d)|r"):format(blk.level, level)
                or ("|cffff6060level %d (you're %d)|r"):format(blk.level, level)
        end
        b.body:SetText(("Your skill is capped at %d - nothing you craft counts until you train %s (to %d).%s")
            :format(blk.max, blk.tier.name, blk.tier.cap, #needs > 0 and (" Needs " .. table.concat(needs, ", ") .. ".") or ""))
        local first = blk.trainers[1] or (blk.hint and { who = blk.hint.who, where = blk.hint.where })
        b.first = first
        if first then
            b.pin:SetText(("|cff66bbff%s - %s  (click for a map pin)|r"):format(first.n or first.who, first.z or first.where or ""))
        else
            b.pin:SetText("|cff8a8a8aAsk a city's profession trainer - the Trainers tab lists them all.|r")
        end
        b:Show()
        top = JOURNEY_H + BANNER_H + 4
    elseif b then
        b:Hide()
    end
    if f.sf then
        f.sf:ClearAllPoints()
        f.sf:SetPoint("TOPLEFT", 0, -top)
        f.sf:SetPoint("BOTTOMRIGHT", -22, 0)
    end
    return blk
end

-- One pill: done / the step to do now / still ahead.
local function SetPill(b, state, label, title, text, hint, action)
    local icon = state == "done" and STAGE_DONE or state == "now" and STAGE_NOW or STAGE_TODO
    local col = state == "done" and "|cff8a8a8a" or state == "now" and "|cffffd100" or "|cffb0b0b0"
    b.text:SetText(icon .. " " .. col .. label .. "|r")
    if state == "now" then b.bg:SetColorTexture(1, 0.82, 0.3, 0.14) else b.bg:SetColorTexture(0, 0, 0, 0.3) end
    b.tipTitle, b.tipText, b.tipHint, b.action = title, text, hint, action
    b:Show()
end

local function DrawJourney(f, prof, cur, blk)
    local j = f.journey
    if not j then return end
    local rank = prof and SW.PlanRank(prof) or 0
    local target = prof and SW.Target and SW.Target(prof) or SW.MAX_RANK
    local name = prof and SW.ProfName(prof) or ""
    j.left:SetText(("%s  |cffffffff%d|r |cff8a8a8a/ %d|r"):format(name, rank, target))
    j.bar:SetValue(target > 0 and math.min(1, rank / target) or 0)
    j.bar.text:SetText(("%d%%"):format(target > 0 and math.floor(math.min(1, rank / target) * 100) or 0))
    local crafts, cost, priced = 0, 0, true
    if prof and cur and not cur.done then crafts, cost, priced = Plan.Remaining(prof) end
    if cur and cur.done then
        j.right:SetText("|cff40bf40target reached|r")
    elseif crafts > 0 then
        j.right:SetText(("|cffffffff%d|r |cff8a8a8acrafts ·|r %s%s |cff8a8a8ato go|r"):format(crafts,
            SW.MoneyShort(cost), priced and "" or "|cff8a8a8a+|r"))
    else
        j.right:SetText("")
    end
    for _, b in ipairs(j.pills) do b:Hide() end
    if not (prof and cur and not cur.done and cur.step) then return end

    local s, tool = cur.step, cur.tool
    local have = SW.CharProf(prof).has
    local recipeName = U.RecipeName((tool and tool.spell) or s.spell)
    -- 1. have the recipe
    local known = cur.known or (tool and tool.buy)
    local sp = SW.Special and not known and SW.Special.For(s.spell)
    local learnText, learnHint, learnAction
    if known then
        learnText = ("You know %s."):format(recipeName)
    elseif s.buyRecipe then
        local where = s.buyRecipe.src == "vendor" and SW.RecipeVendorWhere(s.buyRecipe.item)
        learnText = where and ("Buy the recipe from %s (%s - cheaper than the auction house) and use it.")
                :format(where, SW.Money(s.buyRecipe.cost))
            or ("Buy the recipe (%s, about %s) and use it."):format(
                s.buyRecipe.src == "vendor" and "vendor" or "auction house", SW.Money(s.buyRecipe.cost))
        learnHint = "Click: the Shopping list."
        learnAction = function() SelectViewRef(SplitShop() and "route" or "shop") end
    elseif sp then
        learnText = ("Only %s teaches it (%s)%s."):format(sp.who, sp.where or "", sp.unlocked and "" or ", after her quests")
        learnHint = "Click: map pin."
        learnAction = function() SW.Pins.Drop(sp.who, sp.where) end
    else
        learnText = ("%s %s trainer teaches %s%s."):format(name:match("^[AEIOUaeiou]") and "An" or "A", name, recipeName,
            s.learn and (" at skill " .. s.learn) or "")
        learnHint = "Click: the Trainers tab, with every trainer and a map pin for each."
        learnAction = function() SelectViewRef("trainers") end
    end
    -- 2. have the materials
    local short, shortCost = 0, cur.missingCost or 0
    for _, m in ipairs(cur.mats or {}) do if m.short > 0 then short = short + 1 end end
    -- Short partway through a step is luck (skill-ups came slower than planned), and the answer is to buy
    -- the rest for THIS recipe - the route does not swap it for one that eats later steps' materials.
    local midStep = cur.step and cur.step.from and cur.rank and cur.rank > cur.step.from
    local shortWhat = ("%d material%s short%s"):format(short, short == 1 and "" or "s",
        shortCost > 0 and (", about " .. SW.Money(shortCost)) or "")
    local matsText = cur.enough and "Everything for this step is in your bags or bank."
        or (midStep and ("Ran short: skill-ups came slower than planned. %s - buy them to finish this step; the "
            .. "route stays as it is."):format(shortWhat)
        or (shortWhat .. "."))
    -- a step that makes its own intermediates: those come first, and each can give a point
    if cur.step and cur.step.make and not tool then
        matsText = ("First make %s from their materials: each can give a skill point. "):format(
            MakeList(cur.step, cur.left or 1)) .. matsText
    end
    -- 3. craft
    local n = tool and 1 or cur.left
    local open = SW.CraftFlow and SW.CraftFlow.OpenFor(prof)
    local craftText = ("Make %d x %s. %s"):format(n, recipeName, open
        and "Your profession window is open on it - press Create, or Craft below."
        or "The Open button below takes your profession window straight to it with the amount filled in.")

    local learnState = known and "done" or "now"
    local matsState = (not known) and "todo" or (cur.enough and "done" or "now")
    local craftState = (known and cur.enough) and "now" or "todo"
    if not have then learnState, matsState, craftState = "todo", "todo", "todo" end
    if blk then
        -- the rank is the blocker: the first pill is the trainer, the rest wait for it
        SetPill(j.pills[1], "now", "Train " .. blk.tier.name, "1. Train the next rank",
            ("Skill is capped at %d. Train %s %s to keep levelling."):format(blk.max, blk.tier.name, name),
            "Click: map pin to the trainer.", function() if f.banner then f.banner:Click() end end)
        if matsState == "now" then matsState = "todo" end
        craftState = "todo"
    end
    local width = ((j:GetWidth() or 0) > 50 and j:GetWidth() or 370) - 8
    local pw = math.floor((width - 8) / 3)
    if not blk then
        SetPill(j.pills[1], learnState, known and "Recipe known" or "Learn recipe", "1. Have the recipe", learnText, learnHint, learnAction)
    end
    SetPill(j.pills[2], matsState, cur.enough and "Materials ready" or ("Get materials" .. (short > 0 and (" (" .. short .. ")") or "")),
        "2. Have the materials", matsText, "Click: the Shopping list.",
        function() SelectViewRef(SplitShop() and "route" or "shop") end)
    SetPill(j.pills[3], craftState, ("Craft %d"):format(n), "3. Craft", craftText, nil, nil)
    for i, b in ipairs(j.pills) do
        b:SetWidth(pw)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", j, "TOPLEFT", 4 + (i - 1) * (pw + 4), -36)
    end
end

-- The first-run walkthrough, over the Guide. Once per account; the (i) on the journey strip
-- brings it back.
local INTRO = {
    { "Set your target", "Type the skill you are going for in |cffffd100Target skill|r at the top "
        .. "(275 for Arcanite, 300 for the cap). The route, the cost and the shopping list all stop there." },
    { "Follow the Route", "Every step from your skill to your target, in order. The step you are on "
        .. "is highlighted, and a |cffffd100Train|r line appears when there is something to learn." },
    { "Craft in one click", "Click a recipe in the Route (or |cffffd100Open|r on the Guide) and your "
        .. "profession window goes to it with the amount filled in. Press Create." },
    { "Shop once", "The Shopping list has every material for the whole route. At the auction house press "
        .. "|cffffd100Scan prices|r (or use Auctionator) and the route plans with real prices." },
    { "Learn and earn", "|cffffd100Trainers|r lists who teaches what - click any for a map pin. "
        .. "|cffffd100Income|r shows what your transmutes and cooldowns make per day." },
}

ShowIntro = function(f, force)
    local db = SW.DB()
    if not force and db.introSeen then
        if f.intro then f.intro:Hide() end
        return
    end
    if not f.intro then
        local o = CreateFrame("Frame", nil, f)
        o:SetAllPoints()
        o:SetFrameLevel(f:GetFrameLevel() + 20)
        o:EnableMouse(true)
        o.bg = o:CreateTexture(nil, "BACKGROUND")
        o.bg:SetAllPoints()
        o.bg:SetColorTexture(0.05, 0.04, 0.03, 0.96)
        o.title = U.Text(o, "GameFontNormalLarge", "LEFT")
        o.title:SetPoint("TOPLEFT", 10, -10)
        o.title:SetText("Welcome to Project Income")
        o.sub = U.Text(o, "GameFontHighlightSmall", "LEFT", true)
        o.sub:SetPoint("TOPLEFT", o.title, "BOTTOMLEFT", 0, -4)
        o.sub:SetPoint("RIGHT", o, "RIGHT", -10, 0)
        o.sub:SetText("|cff8a8a8aThe cheapest road to the skill you want, one step at a time.|r")
        o.items = {}
        local prev = o.sub
        for i, it in ipairs(INTRO) do
            local num = U.Text(o, "GameFontNormalLarge", "CENTER")
            num:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", prev == o.sub and 0 or -26, -12)
            num:SetWidth(20)
            num:SetText(("|cffffd100%d|r"):format(i))
            local head = U.Text(o, "GameFontNormal", "LEFT")
            head:SetPoint("TOPLEFT", num, "TOPRIGHT", 6, 0)
            head:SetText(it[1])
            local body = U.Text(o, "GameFontHighlightSmall", "LEFT", true)
            body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -3)
            body:SetPoint("RIGHT", o, "RIGHT", -12, 0)
            body:SetText(it[2])
            prev = body
        end
        o.go = U.Button(o, "Let's go", 110, 24)
        o.go:SetPoint("BOTTOMRIGHT", -10, 10)
        o.go:SetScript("OnClick", function()
            SW.DB().introSeen = true
            o:Hide()
        end)
        f.intro = o
    end
    f.intro:Show()
end

local function BuildNow(f)
    BuildJourney(f)
    BuildBanner(f)
    local sf = U.Scroll(f)
    sf:SetPoint("TOPLEFT", 0, -JOURNEY_H)
    sf:SetPoint("BOTTOMRIGHT", -22, 0)
    local c = sf.child
    f.sf, f.c = sf, c
    -- The one handle anything outside this file has on the Now card. The offline harness had been
    -- reaching for ProjectIncomeFrame.card, which never existed, so its card assertions were passing
    -- without ever looking at a card.
    if win then win.card = c end

    c.icon = U.IconButton(c, 40)
    c.icon:SetPoint("TOPLEFT", 4, -4)
    c.title = U.Text(c, "GameFontNormalLarge", "LEFT", true)
    c.title:SetPoint("RIGHT", c, "RIGHT", -4, 0)   -- left edge depends on whether there is an icon
    c.sub = U.Text(c, "GameFontHighlight", "LEFT", true)
    c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -4)
    c.sub:SetPoint("RIGHT", c, "RIGHT", -4, 0)

    c.learn = U.Text(c, "GameFontHighlightSmall", "LEFT", true)
    c.why = U.Text(c, "GameFontHighlightSmall", "LEFT", true)   -- why this card differs from the route
    -- Recipes that are the same for the plan (Rough Sharpening Stone / Rough Weightstone): the player picks
    c.alts = CreateFrame("Button", nil, c)
    c.alts:SetHeight(22)
    c.alts.bg = c.alts:CreateTexture(nil, "BACKGROUND")
    c.alts.bg:SetAllPoints()
    c.alts.bg:SetColorTexture(1, 0.82, 0.3, 0.07)
    c.alts.edge = c.alts:CreateTexture(nil, "BORDER")
    c.alts.edge:SetPoint("TOPLEFT")
    c.alts.edge:SetPoint("BOTTOMLEFT")
    c.alts.edge:SetWidth(2)
    c.alts.edge:SetColorTexture(1, 0.82, 0.3, 0.55)
    c.alts.hl = c.alts:CreateTexture(nil, "HIGHLIGHT")
    c.alts.hl:SetAllPoints()
    c.alts.hl:SetColorTexture(1, 1, 1, 0.10)
    c.altsText = U.Text(c.alts, "GameFontHighlightSmall", "LEFT", true)
    c.altsText:SetPoint("TOPLEFT", 8, -4)   -- width set where it is measured, never by anchors
    c.altsChev = U.Text(c.alts, "GameFontNormalSmall", "RIGHT", false)
    c.altsChev:SetPoint("TOPRIGHT", -7, -4)
    c.altsChev:SetText("|cffffd100v|r")
    c.alts:SetScript("OnClick", function(self)
        win.altsShowAll = false      -- every fresh open starts short again
        AltMenu(self)
    end)
    c.alts:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Make something else", 1, 0.82, 0.3)
        GameTooltip:AddLine("Click for every recipe that would raise this skill right now - what each "
            .. "one costs, and how many you could make from what is already in your bags. Pick one and "
            .. "Project Income remembers it for this profession.", 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    c.alts:SetScript("OnLeave", function() GameTooltip:Hide() end)
    c.matsHead = U.Heading(c, "Materials for this step")
    c.mats = {}
    c.info = U.Text(c, "GameFontHighlightSmall", "LEFT", true)

    c.craftBtn = U.Button(c, "Craft", 110, 24)
    c.craftBtn:SetScript("OnClick", CraftClick)

    -- Open the profession window on this step's recipe with the amount filled in. The click itself
    -- is a secure one laid over this button while the mouse is on it (Core/CraftFlow.lua).
    c.openBtn = OpenButton(c, 120)

    -- Enchants: the item it goes on, as a slot like the profession window's "Optional Target"
    c.targetLabel = U.Text(c, "GameFontNormal")
    c.targetLabel:SetText("Optional Target:")
    local slot = CreateFrame("Button", nil, c)
    slot:SetSize(36, 36)
    slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    slot.bg = slot:CreateTexture(nil, "BACKGROUND")
    slot.bg:SetAllPoints()
    slot.bg:SetTexture("Interface\\PaperDoll\\UI-Backpack-EmptySlot")
    slot.icon = slot:CreateTexture(nil, "ARTWORK")
    slot.icon:SetPoint("TOPLEFT", 2, -2)
    slot.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    slot.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    slot.plus = slot:CreateFontString(nil, "OVERLAY", "GameFontGreenLarge")
    slot.plus:SetPoint("BOTTOMRIGHT", -1, 0)
    slot.plus:SetText("+")
    local shl = slot:CreateTexture(nil, "HIGHLIGHT")
    shl:SetAllPoints()
    shl:SetColorTexture(1, 1, 1, 0.12)
    slot:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.link then
            GameTooltip:SetHyperlink(self.link)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click: choose another item.  Right-click: no target.", 0.7, 0.7, 0.7, true)
        else
            GameTooltip:AddLine("Select Item to Enchant", 1, 0.82, 0.3)
            GameTooltip:AddLine("Pick an item from your bags for Craft to enchant.", 0.85, 0.85, 0.85, true)
        end
        GameTooltip:Show()
    end)
    slot:SetScript("OnLeave", function() GameTooltip:Hide() end)
    slot:SetScript("OnClick", TargetSlotClick)
    c.targetSlot = slot
    c.targetText = U.Text(c, "GameFontHighlight", "LEFT", true)
    -- Same setting as in Settings, right where it matters
    c.autoCB = U.Checkbox(c, "Say Yes to \"replace enchant\" automatically")
    U.SetFont(c.autoCB.label, "GameFontHighlightSmall")
    c.autoCB:SetScript("OnClick", function(self)
        SW.Settings().autoReplaceEnchant = self:GetChecked() and true or false
    end)
    c.autoCB:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Replace enchant", 1, 0.82, 0.3)
        GameTooltip:AddLine("Every cast onto the same item asks whether to replace the enchant it already has. "
            .. "With this on, Project Income answers Yes - only for casts started from its own Craft button, and "
            .. "never for gear you are wearing.", 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    c.autoCB:SetScript("OnLeave", function() GameTooltip:Hide() end)
    c.buyBtn = U.Button(c, "Buy materials", 120, 24)
    c.buyBtn:SetScript("OnClick", function(self) SW.Prices.ConfirmBuy(self.list) end)
    c.buyBtn:SetScript("OnEnter", function(self) SW.Prices.BuyTooltip(self, self.list) end)
    c.buyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- "Go and learn this": the panel that takes over the page when a recipe has to be trained first,
    -- because that is what actually blocks the route.
    c.learnBox = CreateFrame("Frame", nil, c)
    c.learnBox.bg = c.learnBox:CreateTexture(nil, "BACKGROUND")
    c.learnBox.bg:SetAllPoints()
    c.learnBox.bg:SetColorTexture(0, 0, 0, 0.35)
    c.learnBox.edge = c.learnBox:CreateTexture(nil, "BORDER")
    c.learnBox.edge:SetPoint("TOPLEFT")
    c.learnBox.edge:SetPoint("BOTTOMLEFT")
    c.learnBox.edge:SetWidth(3)
    c.learnBox.edge:SetColorTexture(1, 0.5, 0.25, 0.9)
    c.learnBox.head = U.Text(c.learnBox, "GameFontNormalLarge", "LEFT", true)
    c.learnBox.head:SetPoint("TOPLEFT", 10, -8)   -- width is set where it is measured, never by anchors
    c.learnBox.rows = {}
    for i = 1, 4 do
        local r = CreateFrame("Frame", nil, c.learnBox)
        r:SetHeight(22)
        r.icon = U.IconButton(r, 20)
        r.icon:SetPoint("TOPLEFT", 0, 0)
        r.text = U.Text(r, "GameFontHighlight", "LEFT", true)
        r.text:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, -2)
        -- Only a guessed requirement has anything to say, and it has a lot: see GUESS_NOTE.
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            if not self.guess then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Our guess, not the trainer's number", 1, 0.82, 0.3)
            GameTooltip:AddLine(GUESS_NOTE, 0.85, 0.85, 0.85, true)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:Hide()
        c.learnBox.rows[i] = r
    end
    c.learnBox.where = U.Text(c.learnBox, "GameFontHighlight", "LEFT", true)
    c.learnBox:Hide()

    c.trainBtn = U.Button(c, "Train", 120, 24)
    c.trainBtn:SetScript("OnClick", function(self) SW.Trainer.Train(self.list or {}) end)


end

local function MatCell(c, i)
    local cell = c.mats[i]
    if cell then return cell end
    cell = U.IconButton(c, 34)
    cell.count = U.Text(cell, "GameFontHighlightSmall", "CENTER")
    cell.count:SetPoint("TOP", cell, "BOTTOM", 0, -2)
    c.mats[i] = cell
    return cell
end

-- A row's tooltip, owned by the row or by the secure overlay laid over it (Core/CraftFlow.lua).
-- A row with flowSpell set is a recipe you know: clicking it opens the profession window on it.
local function RowTooltip(owner, row)
    if not (row.tipItem or row.tipSpell or row.tipExtra or row.flowSpell) then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if row.tipItem and row.tipItem > 0 then
        GameTooltip:SetItemByID(row.tipItem)
    elseif row.tipSpell then
        GameTooltip:SetSpellByID(row.tipSpell)
    end
    if row.tipExtra then row.tipExtra(GameTooltip) end
    if row.statusTip then GameTooltip:AddLine(row.statusTip, 1, 0.82, 0.3, true) end
    if row.flowSpell and not SW.CraftFlow.OpenFor(row.flowProf) then
        GameTooltip:AddLine(("Click: open %s on this recipe with %d filled in."):format(
            SW.ProfName(row.flowProf), row.flowN or 1), 0.4, 0.73, 1, true)
    end
    GameTooltip:Show()
end

-- A row with an icon and a line of text (Up next, gap options).
local function LineRow(parent, pool, i)
    local r = pool[i]
    if r then return r end
    r = CreateFrame("Button", nil, parent)
    r:SetHeight(20)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT", 2, 0)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.text = U.Text(r, "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.right = U.Text(r, "GameFontHighlightSmall", "RIGHT")
    r.right:SetPoint("RIGHT", -2, 0)
    r.text:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetAtlas("Options_List_Hover")
    r.flowTooltip = RowTooltip
    r:SetScript("OnEnter", function(self)
        -- a known recipe: the secure click goes over the row and writes the tooltip itself
        if self.flowSpell and SW.CraftFlow.Cover(self) then return end
        RowTooltip(self, self)
    end)
    r:SetScript("OnLeave", function(self)
        local o = SW.CraftFlow._overlay()
        if o and o.under == self and o:IsShown() then return end
        GameTooltip:Hide()
    end)
    r:SetScript("OnClick", function(self) if self.tipItem then U.HandleItemClick(self.tipItem) end end)
    pool[i] = r
    return r
end

local function HidePool(pool, from)
    for i = from, #pool do pool[i]:Hide() end
end

-- The "or make this instead" menu: every recipe that is interchangeable here, with what it costs, plus
-- "whichever is cheapest" to forget the choice.
AltMenu = function(owner)
    local prof = win.prof
    local cur = Plan.Current(prof)
    local step = cur and cur.step
    if not step then return end
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    local rank = math.max(1, SW.PlanRank(prof))
    -- WHAT THE MENU WILL NOT OFFER. A grey recipe gives nothing, ever - listing it is offering the
    -- player a way to waste materials. Below that, the solver already refuses to PLAN anything under
    -- CHANCE_FLOOR, and a menu that offers what the planner would reject is the guide arguing with
    -- itself. The exception is a recipe you can make right now from what is in your bags: that is a
    -- "use these up" offer rather than a plan, which is why it says how much skill it is worth.
    local function worthOffering(yellow, grey, canMake)
        if not (yellow and grey) then return true end     -- nothing to judge it on: leave it in
        local chance = SW.Solver.Chance(yellow, grey, rank)
        if chance <= 0 then return false end
        return chance >= SW.Solver.CHANCE_FLOOR or (canMake or 0) > 0
    end
    -- Built as a list first, because how many there are decides how many are shown.
    local rows = {}
    local function row(spell, label) rows[#rows + 1] = { spell = spell, label = label } end
    do
        -- everything that is a guaranteed skill-up right now, cheapest-to-finish first
        local listed = {}
        local leftovers       -- worked out once, when the first option that can be made needs it
        for _, o in ipairs(cur.orange or {}) do
            listed[o.spell] = true
            if worthOffering(o.yellow, o.grey, o.canMake) then
                local mats = {}
                for i = 1, #o.mats, 2 do
                    mats[#mats + 1] = ("%dx %s"):format(o.mats[i + 1], U.ItemName and U.ItemName(o.mats[i])
                        or (SW.ItemName(o.mats[i]) or ("item " .. o.mats[i])))
                end
                local label = ("%s%s  |cff8a8a8a%s|r"):format(U.RecipeName(o.spell),
                    ChanceNote(o, rank, " |cffffffff%s|r"), table.concat(mats, " + "))
                if (o.canMake or 0) > 0 then
                    label = label .. ("  |cff40bf40you can make %d|r"):format(o.canMake)
                    -- and what those are worth, so "might as well use them up" has a number on it
                    leftovers = leftovers or Plan.Leftovers(prof) or {}
                    for _, e in ipairs(leftovers) do
                        if e.spell == o.spell then
                            label = label .. (e.points >= 0.75
                                and ("|cff8a8a8a, about %d skill|r"):format(math.floor(e.points + 0.5))
                                or "|cff8a8a8a, probably no skill|r")
                            break
                        end
                    end
                end
                if (o.missing or 0) > 0 then
                    label = label .. ("  |cff8a8a8a%s to buy|r"):format(SW.MoneyShort(o.missing))
                end
                row(o.spell, label)
            end
        end
        -- and the recipes that are interchangeable for the plan itself
        for _, a in ipairs(step.alts or {}) do
            if not listed[a.spell] and worthOffering(a.yellow, a.grey, 0) then
                local extra = (a.cost or 0) - (step.costEach or 0)
                local label = U.RecipeName(a.spell)
                if extra > 0 then
                    label = label .. ("  |cff8a8a8a+%s each|r"):format(SW.MoneyShort(extra))
                elseif extra < 0 then
                    label = label .. ("  |cff40bf40%s less each|r"):format(SW.MoneyShort(-extra))
                end
                row(a.spell, label)
            end
        end
    end

    -- HOW MANY TO SHOW. At Blacksmithing 97 there are two dozen recipes that would all give a
    -- skill point, and a menu of two dozen is not a choice, it is a wall - the second time the
    -- user has said a page of this addon shows too much. The list is already sorted by what you
    -- would still have to buy, so the top of it is the part worth reading; the rest is one click
    -- away rather than gone. A recipe you have already picked is always shown, whatever it costs.
    local SHOW = 8
    local shown = rows
    if not win.altsShowAll and #rows > SHOW + 1 then
        shown = {}
        for _, r in ipairs(rows) do
            if #shown < SHOW or Plan.Preferred(prof, r.spell) then shown[#shown + 1] = r end
        end
    end

    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Make instead")
        root:CreateRadio("Let Project Income choose", function() return not Plan.Preferred(prof, step.spell)
            and not step.chosenByPlayer end, function() Plan.Prefer(prof, nil) end)
        for _, r in ipairs(shown) do
            root:CreateRadio(r.label, function() return Plan.Preferred(prof, r.spell) end,
                function() Plan.Prefer(prof, r.spell) end)
        end
        if #shown < #rows then
            root:CreateButton(("|cff8a8a8aShow all %d|r"):format(#rows), function()
                win.altsShowAll = true
                AltMenu(owner)
            end)
        end
    end)
end

-- Exposed so the offline test can build tooltips: hover code is otherwise never exercised.
local StepTooltip
function SW.StepTooltipForTest(step) return StepTooltip(step) end
StepTooltip = function(step)
    return function(tt)
        tt:AddLine(" ")
        tt:AddLine(("Skill %d-%d: about %d crafts"):format(step.from or 0, step.to or 0, step.crafts or 0),
            1, 0.82, 0.3)
        -- the skill-up chance a craft, where the step starts and where it ends (Plan.SkillUpChance)
        if step.yellow and step.grey and step.from and step.to and step.to > step.from then
            local first = SW.Solver.Chance(step.yellow, step.grey, step.from)
            local last = SW.Solver.Chance(step.yellow, step.grey, step.to - 1)
            if first > 0 then
                tt:AddLine(first == last and ("Each craft: %s a skill point"):format(Plan.ChanceText(first))
                    or ("Each craft: %s a skill point at %d, %s at %d"):format(Plan.ChanceText(first),
                        step.from, Plan.ChanceText(last), step.to - 1), 0.7, 0.7, 0.7)
            end
        end
        -- a tooltip runs on hover, where a mistake is only ever seen by the player: it degrades, never throws
        for _, m in ipairs(step.mats or {}) do
            local n = m.count or m.per
            local left = n and (n .. " x " .. ItemText(m.id)) or ItemText(m.id)
            local price = m.full or m.unit                  -- what a shop charges, not what we ranked by
            local right = m.priceSource == "made" and "|cff8fd35amade earlier|r"
                or ((n and price) and Cost(n * price, false) or "")
            tt:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
        end
        if step.vendorOnly then
            tt:AddLine("Every material comes from a vendor.", 0.4, 0.8, 0.4)
        end
        if step.source == "c" then
            tt:AddLine((CAMP_QUEST_HINT:gsub("^%l", string.upper)), 0.7, 0.7, 0.7, true)
        elseif step.source ~= "r" and step.source ~= "q" then
            tt:AddLine(("Learn at a trainer from skill %d%s"):format(step.learn or 1,
                step.learnEstimated and " (estimate)" or ""), 0.7, 0.7, 0.7)
        end
    end
end

local function RefreshNow(f)
    local c = f.c
    local prof = win.prof
    local cur = Plan.Current(prof)
    local blk
    if not win.noGuideFor and prof then blk = DrawBanner(f, prof) elseif f.banner then f.banner:Hide() end
    DrawJourney(f, (not win.noGuideFor) and prof or nil, cur, blk)
    ShowIntro(f)
    local width = f.sf:GetWidth()
    c:SetWidth(width)
    local y = -4
    -- The alts line wraps, and a wrapped line only reports its real height once something has said
    -- how wide it is. Placing and sizing it in one place keeps the three callers honest.
    -- One place sizes and shows it, so the three callers cannot drift apart - and the text is
    -- measured at the width it will really have, inside the panel and clear of the chevron.
    local function showAlts(text)
        c.altsText:SetText(text)
        c.alts:SetWidth(width - 10)
        c.altsText:SetWidth(width - 10 - 8 - 18)
        c.alts:SetHeight(math.max(22, c.altsText:GetStringHeight() + 8))
        c.alts:Show()
    end

    local function place(widget, x, gap, h)
        widget:ClearAllPoints()
        widget:SetPoint("TOPLEFT", c, "TOPLEFT", x or 4, y - (gap or 0))
        if widget.GetStringHeight and not widget.line then widget:SetWidth(width - (x or 4) - 6) end
        widget:Show()
        local hh = h or (widget.GetStringHeight and widget:GetStringHeight()) or widget:GetHeight()
        y = y - (gap or 0) - hh
    end

    -- the recipe card is as tall as its (wrapping) title and subtitle, at least the icon
    -- Where the title starts: beside the icon, or at the card's own margin when there is none.
    -- Every branch that shows or hides the icon calls this, or it inherits the last render's anchor.
    local function titleAt(hasIcon)
        c.title:ClearAllPoints()
        c.title:SetPoint("RIGHT", c, "RIGHT", -4, 0)
        if hasIcon then
            c.title:SetPoint("TOPLEFT", c.icon, "TOPRIGHT", 10, -1)
        else
            c.title:SetPoint("TOPLEFT", c, "TOPLEFT", 4, -5)
        end
    end

    local function headerY()
        -- no icon, no 48 pixels of icon to clear
        local floor = c.icon:IsShown() and 48 or 20
        return -math.max(floor, c.title:GetStringHeight() + c.sub:GetStringHeight() + 14)
    end
    -- lay action buttons out left to right, sized to their text, wrapping to a new row when full
    local bx, rowUsed = 4, false
    local function placeButton(btn)
        local fs = btn:GetFontString()
        btn:SetWidth(math.max(96, (fs and fs:GetStringWidth() or 60) + 28))
        if bx > 4 and bx + btn:GetWidth() > width - 4 then
            y = y - 30
            bx = 4
        end
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", c, "TOPLEFT", bx, y - 8)
        btn:Show()
        bx = bx + btn:GetWidth() + 6
        rowUsed = true
    end

    local cp = SW.CharProf(prof)
    local have = cp.has
    for _, w in ipairs({ c.learn, c.why, c.alts, c.learnBox, c.matsHead, c.info, c.craftBtn, c.buyBtn, c.trainBtn,
                         c.targetLabel, c.targetSlot, c.targetText, c.autoCB, c.openBtn }) do
        w:Hide()
        if w.line then w.line:Hide() end
    end
    HidePool(c.mats, 1)

    if win.noGuideFor then
        c.icon:Hide()
        titleAt(false)
        local plannable = {}
        for _, id in ipairs(SW.Prof.All()) do plannable[#plannable + 1] = SW.ProfName(id) end
        c.title:SetText(("Project Income has no guide for %s"):format(SW.ProfName(win.noGuideFor)))
        c.sub:SetText(("|cff8a8a8aIt plans crafting professions: %s. Open one of those, or pick it above.|r")
            :format(table.concat(plannable, ", ")))
        c:SetHeight(80)
        return
    end

    if not cur then
        c.icon:Hide()
        titleAt(false)
        local solving = Plan.Solving(prof)
        c.title:SetText(solving and "Working out your route..." or "No data for this profession")
        c.sub:SetText(solving and "|cff8a8a8aA moment - this only happens when the plan changes.|r" or "")
        c:SetHeight(60)
        return
    end
    local route = cur.route

    if cur.done then
        c.icon:Set(nil, nil)
        c.icon.tex:SetTexture(SW.ProfIcon(prof))
        c.icon:Show()
        titleAt(true)
        if route.gapAt then
            c.title:SetText("No trainer recipe left")
            c.sub:SetText(("Nothing you can learn raises %s past %d yet."):format(SW.ProfName(prof), route.gapAt))
        else
            c.title:SetText(("%s is done"):format(SW.ProfName(prof)))
            c.sub:SetText(("Skill %d."):format(cur.rank))
        end
        y = headerY()
    else
        local s = cur.step
        local tool = cur.tool
        -- What the card is about: a tool to make/buy first, or the step's recipe.
        local subject = tool or s
        -- Needed up here as well as below: the header must not describe a recipe they cannot make yet
        -- as though it were today's work.
        local needsTraining = have and not cur.known and not (tool and tool.buy)
        if tool then
            titleAt(true)
            c.icon:Show()
            c.icon:Set(tool.item, tool.spell)
            c.title:SetText(("|cffffd100First:|r %s"):format(ItemText(tool.item)))
            c.sub:SetText(("%s one - |cffffffff%s|r needs it."):format(tool.buy and "Buy" or "Make", U.RecipeName(s.spell)))
        else
            -- The action is the headline. Naming the recipe here, in the place and colour the card
            -- uses for "make this", read as "you have this" - and it kept the eye off the panel that
            -- says what to actually do. The recipe is still named one line down, in a sentence, and
            -- it has its own row with its own icon inside that panel.
            if needsTraining then
                c.icon:Hide()
                titleAt(false)
                local spNow = SW.Special and SW.Special.For(s.spell)   -- 
                c.title:SetText(spNow and ("Go to |cffffd100%s|r"):format(spNow.who)
                    or ("Go to %s %s trainer"):format(SW.ProfName(prof):match("^[AEIOUaeiou]") and "an" or "a", SW.ProfName(prof)))
                if cur.forRoute then      -- a make-first step still open behind your skill (Plan.MadeShort)
                    c.sub:SetText(("|cff8a8a8aThe next steps use|r |cffffd100%s|r|cff8a8a8a, which you "
                        .. "haven't learned:|r |cffffffff%d|r |cff8a8a8astill to make.|r")
                        :format(U.RecipeName(s.spell), cur.left))
                else
                c.sub:SetText(("|cff8a8a8aThe next step is|r |cffffd100%s|r|cff8a8a8a, which you "
                    .. "haven't learned. About|r |cffffffff%d|r |cff8a8a8aof them would take you from "
                    .. "skill|r |cffffffff%d|r |cff8a8a8ato|r |cffffffff%d|r|cff8a8a8a.|r")
                    :format(U.RecipeName(s.spell), cur.left, cur.rank, s.to))
                end
            else
                c.icon:Set(s.item, s.spell, StepTooltip(s))
                c.icon:Show()
                titleAt(true)
                -- A recipe the PLAYER asked for is named as theirs, on the line that names it.
                -- The marker used to sit at the end of the "Make instead" sentence, which names a
                -- DIFFERENT recipe - so a chosen step at 158 crafts read as the guide recommending
                -- 158 crafts over the 31 in the very next line. It also fired on `swapped`, which
                -- is the guide substituting a recipe by itself: not the player's doing, and not
                -- something to hand them the blame for.
                local yours = ""
                if Plan.Preferred(prof, s.spell) then
                    yours = "  |cff40bf40(your choice)|r"
                elseif cur.swapped then
                    yours = "  |cff8a8a8a(swapped in - you cannot make the route's recipe)|r"
                end
                c.title:SetText(U.Colored(cur.color, U.RecipeName(s.spell))
                    .. (s.qty > 1 and (" |cff8a8a8ax" .. s.qty .. "|r") or "") .. yours)
                if cur.forRoute then
                    -- a make-first step whose skill is behind you (Plan.MadeShort): these are for the
                    -- steps after it, and "takes you from 215 to 215" would be nonsense
                    c.sub:SetText(("|cffffffff%d|r |cff8a8a8astill to make: the next steps use them. "
                        .. "They give no skill now.|r"):format(cur.left))
                else
                c.sub:SetText(("|cff8a8a8aAbout|r |cffffffff%d|r |cff8a8a8aof these takes you from skill|r "
                    .. "|cffffffff%d|r |cff8a8a8ato|r |cffffffff%d|r"):format(cur.left, cur.rank, s.to)
                    .. ChanceNote(s, cur.rank, " |cff8a8a8a·|r |cffffffff%s|r |cff8a8a8aa craft now|r"))
                end
            end
        end
        y = headerY()

        -- Learned? Where from?
        local learn
        if not have then
            learn = ("|cffffd100Preview|r - you don't have %s. The plan starts from skill 1."):format(SW.ProfName(prof))
        elseif tool and tool.buy then
            learn = "Sold by vendors (tools usually sit with the trade supplies)."
        elseif cur.known then
            learn = nil                                  -- the normal case needs no words
        else
            local svc = SW.Trainer.services[subject.spell]
            if svc and svc.type == "available" then
                learn = "|cffff8040Not learned yet|r - this trainer teaches it."
            elseif subject.source == "c" then
                learn = "|cffff8040Not learned yet|r - " .. CAMP_QUEST_HINT
            elseif subject.source and subject.source:match("^s:") then
                learn = ("|cffff8040Not learned yet|r - a %s specialization recipe."):format(subject.source:sub(3))
            elseif SW.Special and SW.Special.For(subject.spell) then   -- 
                local sp = SW.Special.For(subject.spell)
                learn = ("|cffff8040Not learned yet|r - only |cffffd100%s|r teaches it (%s, skill %d)%s."):format(
                    sp.who, sp.where, sp.learn or 0, sp.unlocked and "" or ", after her quests")
            else
                learn = subject.learnEstimated
                    and ("|cffff8040Not learned yet|r - a trainer teaches it. We think around skill %d; "
                         .. "that is our own guess and it usually reads late."):format(subject.learn or 1)
                    or ("|cffff8040Not learned yet|r - learn it at a trainer (needs skill %d)."):format(
                        subject.learn or 1)
            end
        end
        -- Not learned yet: the whole point of the page is "go and learn it", so say it loudly.
        if needsTraining then
            local box = c.learnBox
            local due = Plan.TrainingDue(prof)
            local spBox = not due and SW.Special and SW.Special.For(s.spell)   -- 
            box.head:SetText(due and ("Train |cffffd100%s %s|r first"):format(due.name, SW.ProfName(prof))
                or (spBox and not spBox.unlocked and ("Do |cffffd100%s|r's quests first (%s): %s. |cff66bbffClick here for a map pin.|r")
                    :format(spBox.who, spBox.where, SW.Special.QuestLine(spBox) or ""))
                or (spBox and ("Not at the normal trainer: |cffffd100%s|r, %s. |cff66bbffClick here for a map pin.|r")
                    :format(spBox.who, spBox.where))
                or "Learn this at a trainer")
            box:EnableMouse(spBox and true or false)
            box:SetScript("OnMouseUp", spBox and function() SW.Pins.Drop(spBox.who, spBox.where) end or nil)
            -- Width first, then measure - the same order place() uses, and the only one that reports a
            -- wrapped line's real height. Getting it the other way round is what drew these lines on
            -- top of each other.
            local lineW = width - 8 - 18
            box.head:SetWidth(lineW)
            local by = -8 - box.head:GetStringHeight() - 6
            local function boxLine(fs, gap)
                fs:ClearAllPoints()
                fs:SetWidth(lineW)
                fs:SetPoint("TOPLEFT", box, "TOPLEFT", 10, by - gap)
                fs:Show()
                by = by - gap - fs:GetStringHeight()
            end

            -- this recipe, then the next few the route needs and the character doesn't know
            local list = { { spell = subject.spell, item = subject.item, learn = subject.learn,
                             est = subject.learnEstimated } }
            if route then
                for i = cur.idx + 1, #route.steps do
                    local st = route.steps[i]
                    if not SW.Prof.Knows(prof, st.spell) and st.spell ~= subject.spell then
                        list[#list + 1] = { spell = st.spell, item = st.item, learn = st.learn, est = st.learnEstimated }
                        if #list >= #box.rows then break end
                    end
                end
            end
            -- The header reads as an instruction for THIS trip, so the list under it must only mean
            -- that. The player walked to Ironforge with four of these and could learn one: every
            -- number was right and nothing said which of them were for later.
            local rank = cur.rank or 0
            local now, later = {}, {}
            for _, e in ipairs(list) do
                local svc = SW.Trainer.services[e.spell]
                -- the trainer standing in front of us beats any number we hold
                if (svc and svc.type == "available") or (e.learn or 1) <= rank then
                    now[#now + 1] = e
                else
                    later[#later + 1] = e
                end
            end
            local i = 0
            local function draw(e, dim)
                i = i + 1
                local r = box.rows[i]
                if not r then return end
                r.icon:Set(e.item, e.spell, nil)
                r.guess = e.est
                local svc = SW.Trainer.services[e.spell]
                local cost = SW.DB().trainerCost and SW.DB().trainerCost[e.spell]
                local src = SW.RecipeSource(e.spell)
                if src and src.kind == "vendor" then cost = cost or src.price end
                -- A guessed number is not the game's number, and ours is 20 skill late as often as
                -- not - so it is never printed the way a recorded one is.
                local req = e.est and ("|cff8a8a8a(we think skill %d)|r"):format(e.learn or 1)
                    or ("|cff8a8a8a(skill %d)|r"):format(e.learn or 1)
                r.text:SetText(("%s%s|r  %s%s%s"):format(dim and "|cff8a8a8a" or "", U.RecipeName(e.spell), req,
                    cost and ("  |cff8a8a8a" .. SW.MoneyShort(cost) .. "|r") or "",
                    (svc and svc.type == "available") and "  |cff40bf40this trainer has it|r" or ""))
                r.text:SetWidth(lineW - 28)                 -- measure what will actually be drawn
                local h = math.max(22, r.text:GetStringHeight() + 4)
                r:SetHeight(h)
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", box, "TOPLEFT", 10, by)
                r:SetPoint("RIGHT", box, "RIGHT", -8, 0)
                r:Show()
                by = by - h
            end
            -- what this trip is for, and nothing for a later one (the Route lists those in place);
            -- with nothing learnable yet, just the recipe this step needs
            for _, e in ipairs(now) do draw(e, false) end
            if #now == 0 and later[1] then draw(later[1], true) end
            for j = i + 1, #box.rows do box.rows[j]:Hide() end

            -- where: what we have seen ourselves first, Classic knowledge last, nothing invented
            -- A recipe we have seen on sale beats everything: it names the shop and the town.
            local sold = SW.RecipeSource(subject.spell)
            local where, seen = SW.Trainer.WhereIs(prof, due and due.name or "Expert")
            if sold and sold.kind == "vendor" then
                local place = sold.spot and sold.zone and ("%s, %s"):format(sold.zone, sold.spot) or sold.zone or "?"
                box.where:SetText(("|cffffd100Sold by:|r %s - %s%s"):format(sold.who, place,
                    sold.limited and ("  |cffff8040limited stock (%d)|r"):format(sold.limited) or ""))
                where, seen = nil, true
            elseif SW.Trainer.prof == prof then
                box.where:SetText("|cff40bf40You are at the right trainer.|r")
            elseif where then
                -- seen ourselves, or the Classic location in grey: both answer "where"
                box.where:SetText(("|cffffd100Where:|r %s%s|r"):format(seen and "" or "|cff8a8a8a", where))
            else
                box.where:SetText("|cffffd100Where:|r |cff8a8a8aask a guard in a capital city.|r")
            end
            boxLine(box.where, 6)
            box:SetHeight(math.max(60, -by + 10))
            place(box, 4, 8)
            box:SetPoint("RIGHT", c, "RIGHT", -4, 0)
            box:Show()
        else
            if learn then
                c.learn:SetText(learn)
                place(c.learn, 4, 6)
            end
        end

        -- The route wanted something the character cannot make yet: say so, name it, and say what would
        -- unblock it. Without this the page silently suggests a different recipe from the Route tab.
        if cur.blockedBy then
            local b = cur.blockedBy
            local svc = SW.Trainer.services[b.spell]
            local how
            if svc and svc.type == "available" then
                how = "this trainer teaches it"
            elseif b.source == "c" then
                how = "the camping quest teaches it"
            elseif b.source == "r" then
                how = "you need to find the recipe"
            else
                how = b.learnEstimated
                    and ("a trainer teaches it - we think around skill %d, which is a guess"):format(b.learn or 1)
                    or ("a trainer teaches it from skill %d"):format(b.learn or 1)
            end
            -- Two different situations, two different sentences. When they can walk in and learn it, the
            -- card gives an instruction and the numbers that make it obviously right; when they cannot,
            -- describing the block is the useful thing, because nothing is actionable yet.
            local canLearnNow = (cur.rank or 0) >= (b.learn or 1) and b.source ~= "r"
            if canLearnNow then
                local compare = (b.crafts and cur.left and b.crafts < cur.left)
                    and (" |cff8a8a8a- %d crafts to %d instead of %d.|r"):format(b.crafts, s.to, cur.left)
                    or "."
                local lead = (svc and svc.type == "available")
                    and ("|cff40bf40Learn|r |cffffd100%s|r |cff40bf40from this trainer, right here|r")
                        :format(U.RecipeName(b.spell))
                    or ("|cff40bf40Go and learn|r |cffffd100%s|r |cff40bf40at a trainer|r")
                        :format(U.RecipeName(b.spell))
                c.why:SetText(lead .. compare .. "\n|cff8a8a8aUntil then, this is the best you can make.|r")
            else
                c.why:SetText(("|cffffd100The route wants|r %s |cffffd100here|r |cff8a8a8a- you have not "
                    .. "learned it yet (%s). Until then this is the best you can make.|r")
                    :format(U.RecipeName(b.spell), how))
            end
            place(c.why, 4, 6)
        end

        -- Several recipes are guaranteed skill-ups right now: name the runner-up and let them choose
        local orange = cur.orange
        if orange and #orange > 1 then
            local other
            for _, o in ipairs(orange) do
                if o.spell ~= s.spell then other = o break end
            end
            if other then
                local mine = orange[1].spell == s.spell and orange[1] or nil
                local bits = {}
                if other.guaranteed then bits[#bits + 1] = "always works" end
                if other.crafts then bits[#bits + 1] = ("about %d crafts"):format(other.crafts or 0) end
                if (other.canMake or 0) > 0 then
                    bits[#bits + 1] = ("you can make %d"):format(other.canMake)
                elseif (other.missing or 0) > 0 then
                    bits[#bits + 1] = ("%s to buy"):format(SW.MoneyShort(other.missing))
                end
                showAlts(("|cff8a8a8aMake instead:|r |cffffd100%s|r |cff8a8a8a- %s%s|r")
                    :format(U.RecipeName(other.spell), table.concat(bits, ", "),
                        #orange > 2 and (", +%d more"):format(#orange - 2) or ""))
                place(c.alts, 4, 4)
            end
        elseif s.alts and #s.alts > 0 then
            local a = s.alts[1]
            local extra = (a.cost or 0) - (s.costEach or 0)
            local tail = extra > 0 and (", %s more each"):format(SW.MoneyShort(extra))
                or (extra < 0 and (", %s less each"):format(SW.MoneyShort(-extra)) or ", same cost")
            local more = #s.alts > 1 and (" |cff8a8a8a(+%d more)|r"):format(#s.alts - 1) or ""
            showAlts(("|cff8a8a8aMake instead:|r |cffffd100%s|r |cff8a8a8a- same skill-ups%s|r%s")
                :format(U.RecipeName(a.spell), tail, more))
            place(c.alts, 4, 4)
        elseif (#(cur.orange or {}) > 0) or #(Plan.Leftovers(prof, s.spell) or {}) > 0 then
            -- nothing worth naming, but there IS something else you could make: say so plainly, so the
            -- menu is reachable instead of hidden behind a sentence that had no reason to appear
            showAlts("|cff8a8a8aMake something else instead|r")
            place(c.alts, 4, 4)
        else
            c.alts:Hide()
        end

        -- The rank cap is not repeated here: at the cap the banner says it, and before it the Route
        -- has the "Train now" row in its place.

        -- Materials
        place(c.matsHead, 4, 14, 14)
        c.matsHead.line:Show()
        local perRow = math.max(1, math.floor((width - 8) / 64))
        local rowY = y - 6
        local vendorBuy, partial = {}, false
        for i, m in ipairs(cur.mats) do
            local cell = MatCell(c, i)
            local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
            cell:ClearAllPoints()
            cell:SetPoint("TOPLEFT", c, "TOPLEFT", 14 + col * 64, rowY - row * 56)
            cell:Set(m.id, nil, function(tt)
                tt:AddLine(" ")
                tt:AddDoubleLine("Have / need", ("%d / %d"):format(m.have, m.need), 1, 0.82, 0.3, 1, 1, 1)
                if m.bank > 0 then tt:AddLine(("%d of those are in your bank."):format(m.bank), 0.5, 0.65, 1) end
                local each = m.full or m.unit
                tt:AddDoubleLine("Price each", each and Cost(each, false) or "|cff8a8a8ano price|r",
                    0.7, 0.7, 0.7, 1, 1, 1)
            end)
            cell.count:SetText(("%s%d|r/%d"):format(m.have >= m.need and "|cff40bf40" or "|cffff6060", m.have, m.need))
            cell:Show()
            if m.short > 0 then SW.Prices.AddToBuy(vendorBuy, m.id, m.short, m.full or m.unit) end
            if NoPrice(m.priceSource) then partial = true end
        end
        local rows = math.ceil(#cur.mats / perRow)
        y = rowY - rows * 56

        if tool and tool.buy then SW.Prices.AddToBuy(vendorBuy, tool.item, 1, tool.cost or 0) end

        local info = {}
        if tool then
            info[#info + 1] = tool.cost and ("It costs about %s. You only need one."):format(SW.MoneyShort(tool.cost))
                or "You only need one."
        elseif cur.enough then
            info[#info + 1] = "|cff40bf40You already have the materials for this.|r"
        else
            -- one money line: what is still to buy. The grid above already says what is short.
            local out = (cur.missingCost or 0) > 0 and cur.missingCost or (Plan.StepCost(s) * cur.left)
            info[#info + 1] = ("Still to buy: %s."):format(Cost(out, partial))
        end
        c.info:SetText(table.concat(info, "\n"))
        place(c.info, 4, 4)

        -- Enchants: which item it goes on
        for _, w in ipairs({ c.targetLabel, c.targetSlot, c.targetText, c.autoCB }) do w:Hide() end
        local isEnchant = not tool and SW.Enchant.IsEnchant(s)
        if isEnchant and have and SW.Prof.IsOpen(prof) then
            local target, targets = SW.Enchant.Target(s.spell)
            if targets then
                c.targetLabel:ClearAllPoints()
                c.targetLabel:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y - 12)
                c.targetLabel:Show()
                local slot = c.targetSlot
                slot.spell = s.spell
                slot.link = target and target.link
                slot.icon:SetShown(target ~= nil)
                if target then slot.icon:SetTexture(U.ItemIcon(target.id)) end
                slot.plus:SetShown(target == nil and #targets > 0)
                slot:ClearAllPoints()
                slot:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y - 30)
                slot:Show()
                c.targetText:ClearAllPoints()
                c.targetText:SetPoint("LEFT", slot, "RIGHT", 8, 0)
                c.targetText:SetWidth(width - 70)
                if target then
                    c.targetText:SetText((target.link or ItemText(target.id)) .. (target.equipped and " |cffff6060(worn)|r" or ""))
                elseif #targets == 0 then
                    c.targetText:SetText("|cff8a8a8aNothing in your bags this can go on.|r")
                else
                    c.targetText:SetText("Select Item to Enchant")
                end
                c.targetText:Show()
                y = y - 72
                c.autoCB:SetChecked(SW.Settings().autoReplaceEnchant and true or false)
                c.autoCB:ClearAllPoints()
                c.autoCB:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y + 2)
                c.autoCB:Show()
                y = y - 22
            end
        end

        -- Actions. With the profession window open on this profession: Craft. Without: Open, which
        -- takes the window to the recipe with the amount filled in.
        if have and cur.known and not (tool and tool.buy) and not blk then
            if SW.Prof.IsOpen(prof) then
                if SetupCraftButton(c.craftBtn, cur, prof) then placeButton(c.craftBtn) end
            else
                SetupOpenButton(c.openBtn, prof, cur)
                placeButton(c.openBtn)
            end
        end
        if #vendorBuy > 0 then
            c.buyBtn.list = vendorBuy
            placeButton(c.buyBtn)
        end
        local svcs = SW.Trainer.RouteServices(prof, route)
        if #svcs > 0 then
            c.trainBtn.list = svcs
            c.trainBtn:SetText(("Train %d recipe%s"):format(#svcs, #svcs == 1 and "" or "s"))
            placeButton(c.trainBtn)
        end
        if rowUsed then y = y - 36 end
        -- Nothing after the buttons: what comes next, the rank cap and the two modes' disagreements
        -- all live on the Route, which is the plan. This page is the one step in front of you.
    end

    c:SetHeight(-y + 10)
end

-- ---------------------------------------------------------------------------
-- Route
-- ---------------------------------------------------------------------------
-- One tile of the Route's summary: a small grey label over a large value, with a tooltip that holds
-- the explanation (tile.tip(tt)) and an optional right-click (tile.onRight).
local TILE_H = 40
local function SummaryTile(parent)
    local t = CreateFrame("Button", nil, parent)
    t:SetHeight(TILE_H)
    t:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    -- a gold-topped card: panel, soft gold edge, and a brighter gold line along the top
    U.Box(t, U.T.panel, U.T.trimSoft, 1)
    t.edge = t:CreateTexture(nil, "BORDER")
    t.edge:SetPoint("TOPLEFT")
    t.edge:SetPoint("TOPRIGHT")
    t.edge:SetHeight(2)
    U.Color(t.edge, U.T.goldTop)
    local hl = t:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.06)
    t.label = U.Text(t, "GameFontDisableSmall", "LEFT")
    t.label:SetPoint("TOPLEFT", 7, -5)
    t.value = U.Text(t, "GameFontHighlightLarge", "LEFT")
    t.value:SetPoint("BOTTOMLEFT", 7, 6)
    t.value:SetPoint("RIGHT", -4, 0)
    t:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        self.tip(GameTooltip)
        GameTooltip:Show()
    end)
    t:SetScript("OnLeave", function() GameTooltip:Hide() end)
    t:SetScript("OnClick", function(self, button)
        if button == "RightButton" and self.onRight then self.onRight() end
    end)
    return t
end

-- Spent against plan, for a tile's value and tooltip: { plan, had, spent, still, projected, over }.
-- projected = what was in the bags at the start + spent since + still to buy: the route's real cost.
local function SpentNumbers(prof)
    local j = SW.Spent.Ensure(prof)
    if not j then return nil end
    local still = SW.Spent.ToBuy(prof)
    local had, spent = j.had or 0, j.spent or 0
    local projected = had + spent + still
    return { plan = j.plan or 0, had = had, spent = spent, still = still, projected = projected,
             over = projected - (j.plan or 0), from = j.from, to = j.to, at = j.at }
end

local function BuildRoute(f)
    -- "Plan around what I own", above the list so it never scrolls away: everything in the bags and
    -- bank counts as free, so the route is built to use it up. Off: owned units are cheap, not free.
    local owned = U.Checkbox(f, "Plan around what I own")
    owned:SetPoint("TOPLEFT", -2, 2)
    U.SetFont(owned.label, "GameFontHighlightSmall")
    owned:SetScript("OnClick", function(self)
        local s = SW.Settings()
        s.ownedFirst = self:GetChecked() and true or false
        if s.ownedFirst then s.useOwned = true end
        Plan.Invalidate()
        SW.RefreshWindow()
    end)
    owned:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Plan around what I own", 1, 0.82, 0.3)
        GameTooltip:AddLine("On: materials already in your bags and bank count as free, so the route "
            .. "picks recipes that use them up and only buys what is missing.", 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("Off: what you own counts as cheap, not free - the route still prefers the "
            .. "recipes that are cheapest overall.", 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("Materials over 1g each, and rare ones, are never counted.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    owned:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.ownedCB = owned

    -- "Lock route", beside it: the route stays exactly as it is until unlocked (Plan.SetLocked)
    local lock = U.Checkbox(f, "Lock route")
    lock:SetPoint("LEFT", owned.label, "RIGHT", 12, 0)
    U.SetFont(lock.label, "GameFontHighlightSmall")
    lock:SetScript("OnClick", function(self)
        if win.prof then Plan.SetLocked(win.prof, self:GetChecked()) end
        SW.RefreshWindow()
    end)
    lock:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Lock route", 1, 0.82, 0.3)
        GameTooltip:AddLine("On: the route and its shopping list stay exactly as they are. New auction "
            .. "prices, scans and what you buy only update the costs; the steps move on only as your "
            .. "skill passes them.", 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("Off: the route is planned again when prices move - and still only swaps a "
            .. "recipe for a clearly cheaper one.", 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("For this character and profession. Also /pi lock.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    lock:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.lockCB = lock

    -- "Start at skill": plan from another skill than this character's - the guide for an alt. On the
    -- same row as the checkbox, at its other end.
    local from = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    from:SetSize(34, 20)
    from:SetAutoFocus(false)
    from:SetNumeric(true)
    from:SetMaxLetters(3)
    from:SetJustifyH("CENTER")
    from:SetPoint("TOPRIGHT", -26, 0)
    f.fromLabel = U.Text(f, "GameFontNormalSmall", "RIGHT")
    f.fromLabel:SetText("Start at skill")
    f.fromLabel:SetPoint("RIGHT", from, "LEFT", -8, 0)
    function from:Show_()
        local v = win.prof and SW.From(win.prof)
        self:SetText(v and tostring(v) or "")
    end
    from:SetScript("OnEnterPressed", function(self)
        -- Read the number BEFORE letting go of the box: losing focus refills it from the saved value
        -- (OnEditFocusLost), which wiped what was typed and applied nothing.
        local n = tonumber(self:GetText())
        self:ClearFocus()
        if win.prof then SW.SetFrom(win.prof, n) end
        self:Show_()
        SW.RefreshWindow()
    end)
    from:SetScript("OnEscapePressed", function(self) self:ClearFocus() self:Show_() end)
    from:SetScript("OnEditFocusLost", function(self) self:Show_() end)
    from:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Start at skill", 1, 0.82, 0.3)
        GameTooltip:AddLine("Plan the route from another skill than yours - to see the guide for an alt. "
            .. "Type their skill and press Enter; clear the box to plan from your own. Also /pi from 150.",
            0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("The shopping list still counts what this character has in their bags and bank.",
            0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    from:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.fromBox = from

    -- The summary, above the list where it is seen first: crafts left, gold still to buy, and spent
    -- against plan. It used to be grey lines under the last step, where nobody scrolled to.
    f.tiles = {}
    for i = 1, 4 do f.tiles[i] = SummaryTile(f) end

    local sf = U.Scroll(f)
    sf:SetPoint("TOPLEFT", 0, -(24 + TILE_H + 6))
    sf:SetPoint("BOTTOMRIGHT", -22, 0)
    f.sf, f.c = sf, sf.child
    f.rows = {}
    f.note = U.Text(sf.child, "GameFontHighlightSmall", "LEFT", true)
    -- the open-click sits at a screen position: scrolling would slide a different recipe under it
    sf:HookScript("OnVerticalScroll", function() SW.CraftFlow.Uncover() end)
    -- the only handle on the Route page from outside this file. Like win.card, which existed for
    -- the same reason: without one the page cannot be asked anything.
    win.routePage = f
end

-- `numberFirst` puts the skill column ahead of the icon, which is what a column you sort by wants.
-- Applied on every call, not once at build: these rows are pooled, and the same frame is a list row
-- on one pass and a route step on the next.
local function RouteRow(f, i, numberFirst)
    local r = f.rows[i]
    if r then
        r:Layout(numberFirst)
        return r
    end
    r = LineRow(f.c, f.rows, i)
    r:SetHeight(ROW)
    r.icon:SetSize(22, 22)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    -- Not Options_List_Active: that atlas is not in this client, which is how the selected
    -- mode button ended up with no marking at all. These rows had no background for the same
    -- reason, and nobody noticed because a missing atlas simply draws nothing.
    U.Color(r.bg, U.T.panel, 0.92)
    -- rows touch (a row's height is the step between rows), so a line of the window's colour
    -- along the bottom is what parts one card from the next
    r.sep = r:CreateTexture(nil, "BORDER")
    r.sep:SetPoint("BOTTOMLEFT")
    r.sep:SetPoint("BOTTOMRIGHT")
    r.sep:SetHeight(1)
    U.Color(r.sep, U.T.bg)
    r.range = U.Text(r, "GameFontNormalSmall")
    r.range:SetWidth(52)
    -- the status column: known, learn at a trainer, buy the recipe, quests first ... (StepStatus)
    r.status = r:CreateTexture(nil, "ARTWORK")
    r.status:SetSize(STATUS_W, STATUS_W)
    function r:Layout(numberFirst)
        -- these rows are pooled: a frame that was a dark group header on one pass is an ordinary
        -- row on the next, and must not keep the bar or the rarity border with it
        U.Color(self.bg, U.T.panel, 0.92)
        if self.rarity then self.rarity:Hide() end
        -- A ROW'S HEIGHT AND THE STEP BETWEEN ROWS ARE THE SAME MEASUREMENT. The list's spacing
        -- was tightened to TIGHT and the rows left at ROW with a 22-pixel icon, so every row
        -- overlapped the next by eight and every icon leaned into the line below.
        local h = numberFirst and TIGHT or ROW
        self:SetHeight(h)
        self.icon:SetSize(h - 4, h - 4)
        self.icon:ClearAllPoints()
        self.range:ClearAllPoints()
        self.text:ClearAllPoints()
        if numberFirst then
            self.range:SetWidth(26)
            self.range:SetJustifyH("RIGHT")
            self.range:SetPoint("LEFT", 2, 0)
            self.icon:SetPoint("LEFT", self.range, "RIGHT", 6, 0)
            self.textAfter, self.textLeft = self.icon, 2 + 26 + 6 + (h - 4) + 6
        else
            self.range:SetWidth(52)
            self.range:SetJustifyH("LEFT")
            self.icon:SetPoint("LEFT", 2, 0)
            self.range:SetPoint("LEFT", self.icon, "RIGHT", 6, 0)
            -- the status column sits between the skill and the name, empty unless a step fills it
            self.status:ClearAllPoints()
            self.status:SetPoint("LEFT", self.range, "RIGHT", 0, 0)
            self.textAfter, self.textLeft = self.status, 2 + (h - 4) + 6 + 52 + STATUS_W + 6
        end
        self.status:SetShown(not numberFirst)
        if self.unlock then self.unlock:Hide() end   -- the cooldown rows' unlock column, theirs alone
        if self.craftsCol then self.craftsCol:Hide() end   -- the Route's crafts column, likewise
        -- and the route rows' profit/loss column, with the right-hand text back at the row's end
        if self.pl then self.pl:Hide() end
        if self.plActual then self.plActual:Hide() end
        self.right:ClearAllPoints()
        self.right:SetPoint("RIGHT", -2, 0)
        self.status:SetTexture(nil)
        self.statusTip = nil
        self.text:SetPoint("LEFT", self.textAfter, "RIGHT", 6, 0)
        -- LEFT, always. A FontString that is right-justified and too long for its box keeps
        -- the END of the string and clips the start, so "Silver Rod" came out as "er Rod". These
        -- rows are pooled and everything else about them is set per call; this was not.
        self.text:SetJustifyH("LEFT")
        self.text:SetWordWrap(false)
        self.text:SetPoint("RIGHT", self.right, "LEFT", -6, 0)
        -- a row that opened a recipe on the last pass may be a header or a quest on this one
        self.flowProf, self.flowSpell, self.flowN = nil, nil, nil
    end
    -- The Route's crafts column, between the skill and the status icon. Route rows only (after
    -- Layout, once per pass); Layout puts the status icon back beside the skill for every other list.
    function r:SetCrafts(text)
        if not self.craftsCol then self.craftsCol = U.Text(self, "GameFontHighlightSmall", "RIGHT") end
        self.craftsCol:ClearAllPoints()
        self.craftsCol:SetPoint("LEFT", self.range, "RIGHT", 0, 0)
        self.craftsCol:SetWidth(CRAFTS_W)
        self.craftsCol:SetText(text or "")
        self.craftsCol:Show()
        self.status:ClearAllPoints()
        self.status:SetPoint("LEFT", self.craftsCol, "RIGHT", 6, 0)
        self.textLeft = self.textLeft + CRAFTS_W + 6
    end
    -- Layout and nothing after it. Three lines from before Layout existed used to follow here and
    -- re-anchor the name to the skill number - on a list row that is where the icon sits, so the
    -- first Route tab after a /reload drew every name under its icon until the next redraw, which
    -- takes the rows from the pool and calls Layout alone.
    r:Layout(numberFirst)
    return r
end

-- A route row's text wraps instead of running off the end, and the row grows to hold it. Measured
-- at an explicit width: a wrapped FontString only knows its height once it knows how wide it is,
-- and anchors are not resolved yet on the pass that lays the rows out. `rowW` is the row's width.
local function FitRow(r, rowW, minH)
    local rightText = r.right:GetText()
    local rightW = (rightText and rightText ~= "") and (r.right:GetStringWidth() + 6) or 0
    if r.pl and r.pl:IsShown() then rightW = rightW + PL_W + 8 end
    r.text:ClearAllPoints()
    r.text:SetPoint("LEFT", r.textAfter, "RIGHT", 6, 0)
    r.text:SetWordWrap(true)
    r.text:SetWidth(math.max(60, rowW - r.textLeft - rightW - 4))
    local h = math.max(minH, math.ceil(r.text:GetStringHeight()) + 10)
    r:SetHeight(h)
    return h
end

-- How wide a route row is: the scroll child less the two pixels the rows keep off its right edge.
-- Before the first layout the child can still be 1 wide; the window's own width stands in for it.
local function RouteWidth(c)
    local w = c:GetWidth() or 0
    return (w > 100 and w or (W - 60)) - 2
end

-- A list is a column of facts, not a page of cards: these rows sit closer together than the
-- route's own steps, which are things to go and do.


-- WHAT'S TRAINABLE, in the three groups the class trainer's own panel uses: what you can learn
-- standing at the trainer, what is close, and what is a long way off. Collapsed by default - the
-- page is for the route, and this is a reference list you go and open.
-- Four labels of the same shape: what you do about this group, in two or three words. They used
-- to be "Learn at a trainer" / "Find the recipe" / "Not enough skill yet" / "Too late to help",
-- which is four different kinds of phrase and reads as four unrelated ideas.
local TRAIN_GROUPS = {
    { key = "now",    label = "Learn now",      live = true },
    { key = "recipe", label = "Find the recipe", live = true },
    { key = "soon",   label = "Not yet" },
    { key = "dead",   label = "Outgrown",        dim = true },
}

-- An icon's border carries rarity, the way the game carries it everywhere else. That leaves the
-- text free for craft difficulty, which is what a profession list is for - the two were fighting
-- over one colour before, and I had swapped between them twice.
local function RarityBorder(r, item)
    if not r.rarity then
        r.rarity = r:CreateTexture(nil, "BACKGROUND")
        r.rarity:SetColorTexture(1, 1, 1, 1)
    end
    r.rarity:ClearAllPoints()
    r.rarity:SetPoint("TOPLEFT", r.icon, "TOPLEFT", -1, 1)
    r.rarity:SetPoint("BOTTOMRIGHT", r.icon, "BOTTOMRIGHT", 1, -1)
    local q = item and item > 0 and C_Item and C_Item.GetItemQualityByID
        and C_Item.GetItemQualityByID(item)
    local c = q and q > 1 and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c then
        r.rarity:SetColorTexture(c.r, c.g, c.b, 0.9)
        r.rarity:Show()
    else
        r.rarity:Hide()          -- common and poor get no border, as in the bags
    end
end

local function DrawTrainable(f, prof, c, y, n)
    local list = Plan.Trainable(prof)
    if not list then return y, n end
    local total = #list.now + #list.recipe + #list.soon
    if total == 0 then return y, n end

    local groupOpen, drawnGroups = SW.Settings().trainGroupOpen or {}, 0
    for _, g in ipairs(TRAIN_GROUPS) do
        local rows = list[g.key]
        if #rows > 0 then
            local shownGroup = groupOpen[g.key] and true or false
            -- A header is not a row with a different colour. Full width, a solid bar, the label
            -- at the left and the count at the far right, and air above it so the groups read as
            -- groups - but not above the first one, which already has the column heading over it.
            if drawnGroups > 0 then y = y - 6 end
            drawnGroups = drawnGroups + 1
            n = n + 1
            local h = RouteRow(f, n, true)
            h.bg:Show()
            h.bg:SetColorTexture(0, 0, 0, 0.45)
            h.icon:SetTexture(nil)
            if h.rarity then h.rarity:Hide() end
            h.range:SetText("")
            -- The column label lives here, in the one row that was always going to be drawn.
            -- It used to have a bar of its own above a section heading that had a bar of its own,
            -- which is three stacked bars before the first recipe.
            h.range:SetText("|cff8a8a8askill|r")
            h.text:SetText(("%s |cffffd100%s|r"):format(shownGroup and "-" or "+", g.label))
            h.right:SetText(("|cff8a8a8a%d|r"):format(#rows))
            h.tipExtra = function(tt)
                tt:AddLine(g.label, 1, 0.82, 0.3)
                tt:AddLine("|cff8a8a8askill|r on the left: what you need to learn it.",
                    0.85, 0.85, 0.85, true)
                tt:AddLine("The number on the right of each row is the skill it stops giving you "
                    .. "anything at. The further that is from where you are, the longer it pays.",
                    0.85, 0.85, 0.85, true)
                tt:AddLine(("The name is the colour the trade window gives it: %s always, %s "
                    .. "usually, %s sometimes, %s never."):format(
                    U.Colored("orange", "orange"), U.Colored("yellow", "yellow"),
                    U.Colored("green", "green"), U.Colored("grey", "grey")), 0.6, 0.6, 0.6, true)
            end
            h.tipItem, h.tipSpell = nil, nil
            h:SetHeight(HEADER)
            h:SetScript("OnMouseUp", function()
                local open = SW.Settings().trainGroupOpen
                open[g.key] = not open[g.key] or nil
                SW.RefreshWindow()
            end)
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
            h:SetPoint("RIGHT", c, "RIGHT", 0, 0)
            h:Show()
            y = y - HEADER

            for _, row in ipairs(shownGroup and rows or {}) do
                local reach = row.need <= list.rank
                n = n + 1
                local r = RouteRow(f, n, true)
                r.bg:Hide()
                r.icon:SetTexture(U.RecipeIcon(row.item, row.spell))
                RarityBorder(r, row.item)
                -- The skill it takes to learn, first, because that is what the list is sorted
                -- by - and coloured by what the recipe is worth at your level, which is the one
                -- place that colour is about the same thing the number is.
                r.range:SetText(U.Colored(row.colour, tostring(row.need)))
                -- The name says what the ITEM is. Difficulty moved to the number, which is
                -- already about skill, so the two are not fighting over one colour any more.
                local spRow = SW.Special and SW.Special.For(row.spell)   -- 
                r.text:SetText((UniquePrefix(row.spell, false) or "")
                    .. (row.item and row.item > 0 and U.ItemQualityColor(row.item)
                    or "|cffffffff") .. U.RecipeName(row.spell) .. "|r")
                r.text:SetAlpha(g.dim and 0.5 or 1)
                -- and the level you need to USE it, which is the "can I wear this" question. Not
                -- in our data - Items.lua carries itemLevel, which is a different number - so it
                -- comes from the client, and a row it has not cached shows nothing there rather
                -- than a wrong number.
                local useLevel
                if row.item and row.item > 0 and C_Item and C_Item.GetItemInfo then
                    local name, _, _, _, level = C_Item.GetItemInfo(row.item)
                    useLevel = level
                    -- not loaded yet: the client sends it, and the redraw then finishes this row
                    if not name then itemWaits[row.item] = true end
                end
                r.right:SetText((row.estimated and "|cffff8040*?|r " or "")
                    .. ((useLevel and useLevel > 1) and ("|cff8a8a8alvl %d|r"):format(useLevel) or ""))
                r.tipItem, r.tipSpell = row.item, row.spell
                SpecialRow(r, row.spell, false, nil)   -- special trainer: callout + map pin
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", c, "TOPLEFT", 12, y)
                r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
                r:Show()
                y = y - TIGHT
            end
        end
    end
    return y - 4, n
end

-- A quest-gated special trainer's open quests, drawn as steps of the route: what to bring,
-- the level, live done/not done, and a click for a map pin. Returns n, y.
local function QuestRows(f, n, y, sp)
    for _, q in ipairs(sp.quests or {}) do
        if not q.done then
            n = n + 1
            local r = RouteRow(f, n)
            r.bg:Hide()
            r.icon:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon")
            r.range:SetText("|cffffd100quest|r")
            r.text:SetText(("%s |cff8a8a8a- %s|r"):format(q.name, q.need or ""))
            r.right:SetText(("|cff8a8a8alvl %d|r"):format(q.level or 1))
            r.tipItem, r.tipSpell = nil, nil
            r.tipExtra = function(tt)
                tt:AddLine(q.name, 1, 0.82, 0.3)
                tt:AddLine(("From %s, %s."):format(sp.who, sp.where), 0.85, 0.85, 0.85, true)
                QuestLines(tt, sp)
                PinTip(tt, sp.who)
            end
            r:SetScript("OnMouseUp", function() SW.Pins.Drop(sp.who, sp.where) end)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", f.c, "TOPLEFT", 0, y)
            r:SetPoint("RIGHT", f.c, "RIGHT", -2, 0)
            r:Show()
            y = y - FitRow(r, RouteWidth(f.c), ROW) - 1
        end
    end
    return n, y
end

-- Recipes still ahead on the route that the character can learn now. Standing at this profession's
-- trainer, only what that trainer offers counts, each with the service to buy; anywhere else, the
-- ordinary trainer recipes whose skill requirement is already met.
local function RecipesToTrain(prof, route, rank)
    local atTrainer = SW.Trainer.prof == prof
    local out, seen = {}, {}
    for _, s in ipairs(route.steps) do
        if s.to > rank and not seen[s.spell] and not SW.Prof.Knows(prof, s.spell) then
            seen[s.spell] = true
            local svc = SW.Trainer.services[s.spell]
            if atTrainer then
                if svc and svc.type == "available" then out[#out + 1] = { step = s, svc = svc } end
            elseif (s.source == "t" or s.source == "a") and not s.buyRecipe
                and not (SW.Special and SW.Special.For(s.spell)) and (s.learn or 1) <= rank then
                out[#out + 1] = { step = s }
            end
        end
    end
    return out, atTrainer
end

-- The "go and train" line at the top of the route. At the trainer it is the Guide's Train button:
-- one click learns every route recipe on offer. Away from one it says so and opens the Trainers tab.
local function TrainNowRow(f, prof, route, rank, n, y)
    local list, atTrainer = RecipesToTrain(prof, route, rank)
    if #list == 0 then return n, y end
    local names = {}
    for i, e in ipairs(list) do
        if i <= 3 then names[#names + 1] = U.RecipeName(e.step.spell) end
    end
    local more = #list > 3 and (" +%d more"):format(#list - 3) or ""
    local count = ("%d recipe%s"):format(#list, #list == 1 and "" or "s")
    n = n + 1
    local r = RouteRow(f, n)
    r.bg:Show()
    r.bg:SetColorTexture(0.25, 0.75, 0.25, 0.16)
    r.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
    if r.rarity then r.rarity:Hide() end
    r.range:SetText(atTrainer and "|cff40bf40train|r" or "|cffffd100train|r")
    r.text:SetText(("%s |cff8a8a8a- %s%s|r"):format(
        atTrainer and ("|cff40bf40Click to learn %s here|r"):format(count)
            or ("|cffffd100Go learn %s at a %s trainer|r"):format(count, SW.ProfName(prof)),
        table.concat(names, ", "), more))
    r.right:SetText("")
    r.tipItem, r.tipSpell = nil, nil
    r.tipExtra = function(tt)
        tt:AddLine(atTrainer and "Learn them here" or "Ready to learn", 1, 0.82, 0.3)
        for _, e in ipairs(list) do
            tt:AddDoubleLine(U.RecipeName(e.step.spell), ("for %d-%d"):format(e.step.from, e.step.to),
                1, 1, 1, 0.6, 0.6, 0.6)
        end
        tt:AddLine(atTrainer and "Click: learn all of them from this trainer."
            or "Your skill is high enough for these. Click: the Trainers tab, with a map pin for each trainer.",
            0.4, 0.73, 1, true)
    end
    r:SetScript("OnMouseUp", function()
        if atTrainer then
            local svcs = {}
            for _, e in ipairs(list) do svcs[#svcs + 1] = e.svc end
            SW.Trainer.Train(svcs)
        else
            SelectViewRef("trainers")
        end
    end)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", f.c, "TOPLEFT", 0, y)
    r:SetPoint("RIGHT", f.c, "RIGHT", -2, 0)
    r:Show()
    return n, y - FitRow(r, RouteWidth(f.c), ROW) - 3
end

-- Which STEP_STATUS a step shows. A trainer recipe whose skill we only estimate gets its own icon:
-- a corner badge on the trainer icon was too small to see at the window's size.
local function StepStatus(s, known)
    if known then return "known" end
    local sp = SW.Special and SW.Special.For(s.spell)
    if sp then return sp.unlocked and "npc" or "quests" end
    if s.buyRecipe or s.source == "r" then return "recipe" end
    if s.source == "q" or s.source == "c" then return "quest" end
    return s.learnEstimated and "guess" or "trainer"
end

local function SetStepStatus(r, s, known)
    local key = StepStatus(s, known)
    local st = STEP_STATUS[key]
    r.status:SetTexture(st.tex)
    r.status:Show()
    r.statusTip = key == "guess"
        and ("Learn it at a trainer - from about skill %d. That number is our estimate: open the trainer "
            .. "once and it turns exact."):format(s.learn or 1)
        or (st.text .. ".")
end

-- The legend, for the column's header: what each icon means, drawn with the icons themselves.
local function StatusLegend(tt)
    tt:AddLine(" ")
    for _, key in ipairs(STATUS_ORDER) do
        local st = STEP_STATUS[key]
        tt:AddLine(("|T%s:14:14|t  %s"):format(st.tex, st.text), 0.85, 0.85, 0.85)
    end
    tt:AddLine("|cff8a8a8aat least|r  Some of its materials have no price yet", 0.85, 0.85, 0.85)
end

-- The four summary tiles over the route: crafts left, still to buy, materials against plan, and profit /
-- loss planned against actual. Their tooltips carry everything that used to be printed under the list.
local function DrawPL(tile, plTotal)
    local t = plTotal or { cost = 0, value = 0, known = true, mCost = 0, mValue = 0, mKnown = true, mCrafts = 0 }
    local planned, actual = t.value - t.cost, t.mValue - t.mCost
    tile.label:SetText("P/L planned / actual")
    tile.value:SetText(("%s |cff8a8a8a/|r %s"):format(PL(planned, t.known),
        t.mCrafts > 0 and PL(actual, t.mKnown) or NOT_YET))
    tile.tip = function(tt)
        tt:AddLine("Profit / loss, the whole route", 1, 0.82, 0.3)
        tt:AddLine("Planned - the crafts still to make", 1, 0.82, 0.3)
        tt:AddDoubleLine("Materials", Coins(t.cost), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("What the crafts sell for", Coins(t.value), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Planned P/L", PL(planned, t.known), 1, 0.82, 0.3, 1, 1, 1)
        tt:AddLine(" ")
        tt:AddLine(("Actual - the %d crafts you have made in these tiers"):format(t.mCrafts), 1, 0.82, 0.3)
        if t.mCrafts > 0 then
            tt:AddDoubleLine("Materials", Coins(t.mCost), 0.85, 0.85, 0.85, 1, 1, 1)
            tt:AddDoubleLine("What they sell for", Coins(t.mValue), 0.85, 0.85, 0.85, 1, 1, 1)
            tt:AddDoubleLine("Actual P/L", PL(actual, t.mKnown), 1, 0.82, 0.3, 1, 1, 1)
            tt:AddDoubleLine("Planned + actual", PL(planned + actual, t.known and t.mKnown), 1, 0.82, 0.3, 1, 1, 1)
        else
            tt:AddLine("Nothing yet: crafts are counted as you make them.", 0.6, 0.6, 0.6, true)
        end
        tt:AddLine("The totals of the tiers' lines below. Crafts sold to a vendor.", 0.6, 0.6, 0.6, true)
    end
end

local function DrawSummary(f, prof, route, rank, restCrafts, restCost, why, plTotal)
    local fw = f:GetWidth() or 0
    if fw < 100 then fw = W - 40 end
    local gap = 4
    local count = #f.tiles
    local tw = math.floor((fw - 22 - gap * (count - 1)) / count)   -- clear of the scrollbar's column
    for i, t in ipairs(f.tiles) do
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * (tw + gap), -24)
        t:SetWidth(tw)
        t.edge:SetColorTexture(1, 0.82, 0.3, 0.5)
        t.onRight = nil
        t:Show()
    end
    local crafts, buy, spent = f.tiles[1], f.tiles[2], f.tiles[3]
    DrawPL(f.tiles[4], plTotal)

    -- the luck the counts are planned for, named on the tile when it is not the average, and switched
    -- with a right-click (also Settings, and /pi luck)
    local luck = SW.Solver.Luck()
    crafts.label:SetText(luck == "average" and "Crafts left" or ("Crafts left  |cff6fa8ff%s luck|r"):format(luck))
    crafts.value:SetText(rank >= route.to and "|cff40bf40done|r" or tostring(restCrafts))
    crafts.onRight = function()
        local nextLuck = { good = "average", average = "bad", bad = "good" }
        SW.SetLuck(nextLuck[luck])
        SW.RefreshWindow()
    end
    crafts.tip = function(tt)
        tt:AddLine(("Skill %d to %d"):format(rank, route.to), 1, 0.82, 0.3)
        tt:AddLine(("About %d crafts, and %s of materials at today's prices."):format(restCrafts,
            SW.MoneyShort(restCost)), 0.85, 0.85, 0.85, true)
        tt:AddLine(" ")
        tt:AddLine(({
            good = "Planned for good luck: the whole list lasts in about 1 run in 10. Buy less, and top up if you run short.",
            average = "Planned for average luck: the whole list lasts to the end in about half of runs.",
            bad = "Planned for bad luck: the whole list lasts in about 9 runs in 10. Buy once; you may have some left over.",
        })[luck], 0.44, 0.66, 1, true)
        tt:AddLine("Right-click: good, average or bad luck (also in Settings, and /pi luck).", 0.6, 0.6, 0.6, true)
        for _, line in ipairs(why) do
            tt:AddLine(" ")
            tt:AddLine(line, 0.7, 0.7, 0.7, true)
        end
    end

    local short, total, unpriced = SW.Spent.ToBuy(prof)
    buy.label:SetText("Still to buy")
    buy.value:SetText(SW.MoneyShort(short) .. (unpriced > 0 and " |cff8a8a8a+?|r" or ""))
    buy.tip = function(tt)
        tt:AddLine("Still to buy", 1, 0.82, 0.3)
        tt:AddDoubleLine("Everything the route uses", SW.MoneyShort(total), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Already in your bags or bank", SW.MoneyShort(total - short), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Still to buy", SW.MoneyShort(short), 1, 0.82, 0.3, 1, 1, 1)
        if unpriced > 0 then
            tt:AddLine(" ")
            tt:AddLine(("%d material%s with no price %s not in these numbers. %s"):format(unpriced,
                unpriced == 1 and "" or "s", unpriced == 1 and "is" or "are", NoPriceNote()), 0.6, 0.6, 0.6, true)
        end
        tt:AddLine("The Shopping list has each one.", 0.4, 0.73, 1, true)
    end

    local sp = SpentNumbers(prof)
    spent.label:SetText("Materials / plan")
    if not sp then
        spent.value:SetText("|cff8a8a8a-|r")
        spent.tip = function(tt)
            tt:AddLine("Spent against plan", 1, 0.82, 0.3)
            tt:AddLine("Starts once you have this profession and a route: what the plan says to buy, "
                .. "against what you really spend on it.", 0.85, 0.85, 0.85, true)
        end
        return
    end
    -- the route's whole material bill as it now stands (what you had, what you bought, what is still to
    -- buy) against the plan's - the spending alone left out what was already in the bags
    spent.value:SetText(("%s |cff8a8a8a/|r %s"):format(SW.MoneyShort(sp.projected), SW.MoneyShort(sp.plan)))
    if sp.over > 0 then spent.edge:SetColorTexture(1, 0.38, 0.38, 0.8) else spent.edge:SetColorTexture(0.25, 0.75, 0.25, 0.8) end
    spent.tip = function(tt)
        tt:AddLine(("Materials against plan, skill %d to %d"):format(sp.from or rank, sp.to or route.to), 1, 0.82, 0.3)
        tt:AddDoubleLine("Plan: the route's cost when you started", SW.MoneyShort(sp.plan), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Already in your bags then", SW.MoneyShort(sp.had), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Spent on the route since", SW.MoneyShort(sp.spent), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Still to buy", SW.MoneyShort(sp.still), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Heading for", SW.MoneyShort(sp.projected), 1, 0.82, 0.3, 1, 1, 1)
        if sp.over > 0 then
            tt:AddDoubleLine("Over plan", SW.MoneyShort(sp.over), 1, 0.38, 0.38, 1, 0.38, 0.38)
        else
            tt:AddDoubleLine("Under plan", SW.MoneyShort(-sp.over), 0.25, 0.75, 0.25, 0.25, 0.75, 0.25)
        end
        tt:AddLine(" ")
        tt:AddLine("Counted: gold paid at a merchant or the auction house for something this route uses. "
            .. "Repairs, deposits and anything else are not.", 0.6, 0.6, 0.6, true)
        tt:AddLine("A new plan starts when you change the target. Right-click: start one from here.",
            0.4, 0.73, 1, true)
    end
    spent.onRight = function() SW.Spent.Reset(prof) end
end

local function RefreshRoute(f)
    local prof = win.prof
    if f.fromBox and not f.fromBox:HasFocus() then f.fromBox:Show_() end
    local route = Plan.Route(prof)
    local c = f.c
    c:SetWidth(f.sf:GetWidth())
    f.ownedCB:SetChecked(SW.Settings().ownedFirst and true or false)
    f.lockCB:SetChecked(Plan.Locked(prof))
    -- the rows are about to move under the secure open-click; it goes back on at the end
    SW.CraftFlow.Uncover()
    HidePool(f.rows, 1)
    if not route then
        for _, t in ipairs(f.tiles) do t:Hide() end
        f.note:SetText(Plan.Solving(prof) and "|cff8a8a8aWorking out your route...|r" or "")
        return
    end
    local rowW = RouteWidth(c)
    local hasProf = SW.CharProf(prof).has
    local rank = math.max(1, SW.PlanRank(prof))
    local y, n = -2, 0
    -- HOW MUCH OF THE ROUTE TO DRAW. All of it pushed everything under it off the page, and the
    -- list below went unseen. The steps that do not fit are named in a line rather than dropped.
    local SHOW_STEPS = 999   -- was 8: the whole route, now the trainer lists have their own tab
    local drawnSteps, skippedSteps = 0, 0
    local routeOpen = SW.Settings().routeOpen ~= false

    -- The route folds away like the groups below it: same bar, same + and -, same saved state.
    n = n + 1
    local rhead = RouteRow(f, n)   -- the steps' own layout, so its column names sit over theirs
    rhead:SetHeight(HEADER)
    rhead.bg:Show()
    rhead.bg:SetColorTexture(0, 0, 0, 0.45)
    rhead.icon:SetTexture(nil)
    if rhead.rarity then rhead.rarity:Hide() end
    rhead.range:SetText("|cff8a8a8askill|r")
    rhead.text:SetText(("%s |cffffd100The route|r  |cff8a8a8a(i)  %d to %d|r"):format(routeOpen and "-" or "+",
        rank, route.to))
    -- the columns' headers, over the crafts-and-cost text and the two profit / loss columns
    rhead:SetCrafts("|cff8a8a8acrafts|r")
    rhead.right:SetText("|cff8a8a8acost|r")
    SetPL(rhead, "|cff8a8a8aplanned P/L|r", "|cff8a8a8aactual P/L|r")
    rhead.tipItem, rhead.tipSpell = nil, nil
    rhead.tipExtra = function(tt)
        tt:AddLine("The route", 1, 0.82, 0.3)
        tt:AddLine("What to make next, in order, from where you are to your target. Click to fold it "
            .. "away.", 0.85, 0.85, 0.85, true)
        tt:AddLine(" ")
        tt:AddLine("Crafts: about how many each step takes, at the luck you plan for - on the step you are "
            .. "on, how many are left.", 0.85, 0.85, 0.85, true)
        tt:AddLine("Planned P/L: what the crafts still to make should come to. Actual P/L: what the crafts "
            .. "you have made came to - counted as you craft, at the same prices, so the two differ by how "
            .. "many crafts it really took.", 0.85, 0.85, 0.85, true)
        StatusLegend(tt)
    end
    rhead:SetScript("OnMouseUp", function()
        SW.Settings().routeOpen = not routeOpen
        SW.RefreshWindow()
    end)
    rhead:ClearAllPoints()
    rhead:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
    rhead:SetPoint("RIGHT", c, "RIGHT", 0, 0)
    rhead:Show()
    y = y - HEADER
    if not routeOpen then SHOW_STEPS = 0 end
    if routeOpen and hasProf then n, y = TrainNowRow(f, prof, route, rank, n, y) end
    local owned = Plan.OwnedTools()
    local questsShown = {}   -- one set of quest steps per special NPC
    -- Profit and loss, totalled per skill tier and drawn as a line when the tier ends: at the trainer
    -- visit that closes it, or at the end of the list.
    local acc = { cost = 0, value = 0, steps = 0, known = true }
    -- the whole route's planned and actual profit / loss, for the summary tile: the tiers' totals added up
    local plTotal = { cost = 0, value = 0, known = true, mCost = 0, mValue = 0, mKnown = true, mCrafts = 0 }
    -- one pricer for every tier's actuals, made only when something has been crafted
    local madePrice
    local function pricer()
        madePrice = madePrice or SW.Solver.NewPricer(prof, Plan.Options(prof))
        return madePrice
    end
    local returnsNote = "Products sold to a vendor."
    local function flushTier()
        if acc.steps == 0 or not acc.tier then return end
        n = n + 1
        local r = RouteRow(f, n)
        r.bg:Show()
        U.Color(r.bg, U.T.banner, 0.95)
        r.icon:SetTexture(nil)
        r.range:SetText("|cffe6b93ftotal|r")
        r:SetCrafts(("|cffe6b93f%d|r"):format(acc.crafts or 0))
        local t, cost, value, known = acc.tier, acc.cost, acc.value, acc.known
        -- the tier's skill range, for what was really made in it (finished steps included)
        local lo = 1
        for i, tier in ipairs(SW.TIERS) do
            if tier == t then lo = i > 1 and SW.TIERS[i - 1].cap or 1 end
        end
        local mCost, mValue, mKnown, mCrafts = Plan.MadeProfit(prof, lo, t.cap, pricer)
        plTotal.cost, plTotal.value = plTotal.cost + cost, plTotal.value + value
        plTotal.known = plTotal.known and known
        plTotal.mCost, plTotal.mValue = plTotal.mCost + mCost, plTotal.mValue + mValue
        plTotal.mKnown, plTotal.mCrafts = plTotal.mKnown and mKnown, plTotal.mCrafts + mCrafts
        r.text:SetText(("|cffe6b93f%s|r |cff8a8a8a(to %d)|r  |cffb9ac91materials|r %s  |cffb9ac91sold|r %s")
            :format(t.name, t.cap, Coins(cost), Coins(value)))
        r.right:SetText("")
        SetPL(r, PL(value - cost, known), mCrafts > 0 and PL(mValue - mCost, mKnown) or NOT_YET)
        r.tipItem, r.tipSpell = nil, nil
        r.tipExtra = function(tt)
            tt:AddLine(("%s, to %d: profit / loss"):format(t.name, t.cap), 1, 0.82, 0.3)
            tt:AddLine("Planned - the crafts still to make", 1, 0.82, 0.3)
            tt:AddDoubleLine("Materials (and recipes bought)", Coins(cost), 0.85, 0.85, 0.85, 1, 1, 1)
            tt:AddDoubleLine("What the crafts sell for", Coins(value), 0.85, 0.85, 0.85, 1, 1, 1)
            tt:AddDoubleLine("Planned P/L", PL(value - cost, known), 1, 0.82, 0.3, 1, 1, 1)
            tt:AddLine(" ")
            tt:AddLine(("Actual - the %d crafts you have made in this tier"):format(mCrafts), 1, 0.82, 0.3)
            if mCrafts > 0 then
                tt:AddDoubleLine("Materials", Coins(mCost), 0.85, 0.85, 0.85, 1, 1, 1)
                tt:AddDoubleLine("What they sell for", Coins(mValue), 0.85, 0.85, 0.85, 1, 1, 1)
                tt:AddDoubleLine("Actual P/L", PL(mValue - mCost, mKnown), 1, 0.82, 0.3, 1, 1, 1)
                tt:AddDoubleLine("Planned + actual", PL(value - cost + mValue - mCost, known and mKnown),
                    1, 0.82, 0.3, 1, 1, 1)
            else
                tt:AddLine("Nothing yet: crafts are counted as you make them.", 0.6, 0.6, 0.6, true)
            end
            tt:AddLine(returnsNote, 0.6, 0.6, 0.6, true)
        end
        r:SetScript("OnMouseUp", nil)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
        r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
        r:Show()
        y = y - FitRow(r, rowW, ROW) - 1
        acc = { cost = 0, value = 0, steps = 0, known = true }
    end
    for _, row in ipairs(Plan.Rows(prof) or {}) do
        -- A trainer visit is a step of the route: it is the thing to do next when you reach that rank.
        -- At the cap (rank == at) it is THE thing to do, so it stays - it used to vanish right then.
        if row.train and row.train.at >= rank and routeOpen then
            flushTier()   -- the tier before this visit ends here
            local b = row.train
            local ready = hasProf and rank >= (b.need or 0) and rank >= b.at - 10
            n = n + 1
            local r = RouteRow(f, n)
            r.bg:SetShown(ready)
            if ready then r.bg:SetColorTexture(1, 0.5, 0.25, 0.18) end
            r.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
            r.range:SetText(("|cffffd100%d|r"):format(b.at))
            r:SetCrafts("")
            local hint = b.name and SW.TrainerHint and SW.TrainerHint(prof, b.name)
            -- the trainer for this rank gets a map pin
            local rt = b.name and SW.Special and SW.Special.RankTrainer(prof, b.name)
            local alt = b.name and SW.Special and SW.Special.ExtraRankTrainer(prof, b.name)
            r.text:SetText(("%s %s %s|r%s"):format(ready and "|cffff8040Train now:" or "|cffffd100Train",
                b.name or "the next rank", SW.ProfName(prof),
                rt and ("  |cff66bbff(%s - map pin)|r"):format(rt.who) or (hint and "  |cff8a8a8a(where?)|r" or "")))
            -- a known rank trainer gets a map pin; otherwise the Trainers tab, which lists them all
            r:SetScript("OnMouseUp", function()
                if rt then SW.Pins.Drop(rt.who, rt.where) else SelectViewRef("trainers") end
            end)
            r.right:SetText(b.need and ("|cff8a8a8aneeds skill %d|r"):format(b.need) or "")
            r.tipItem, r.tipSpell, r.tipExtra = nil, nil, function(tt)
                tt:AddLine(("Train %s %s"):format(b.name or "the next rank", SW.ProfName(prof)), 1, 0.82, 0.3)
                tt:AddLine(("Your skill stops at %d until you do."):format(b.at), 0.85, 0.85, 0.85, true)
                if hint then tt:AddLine(hint, 0.6, 0.8, 1, true) end
                if alt then tt:AddLine(("Forever also has %s in %s."):format(alt.who, alt.where), 0.85, 0.85, 0.85, true) end
                if rt then
                    PinTip(tt, rt.who)
                else
                    tt:AddLine("Click: the Trainers tab, with a map pin for each trainer.", 0.4, 0.73, 1, true)
                end
                if not b.name then
                    tt:AddLine("WoW: Forever adds a rank above Artisan. The client data does not say what "
                        .. "it is called or how far it goes, so Project Income will not guess - it plans as "
                        .. "far as the recipes reach.", 0.6, 0.6, 0.6, true)
                end
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
            r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
            r:Show()
            y = y - FitRow(r, rowW, ROW) - 1
        end
        local s = row.step
        -- (StepOpen, not "its skill is ahead": a make-first step stays until its count is made)
        if s and Plan.StepOpen(s, rank) and drawnSteps >= SHOW_STEPS then
            skippedSteps = skippedSteps + 1
            s = nil
        end
        if s and Plan.StepOpen(s, rank) then
            drawnSteps = drawnSteps + 1
            -- a new tier closes the last one's total first, so a recipe bought for this step counts here
            local tier = TierOf(s.from)
            if acc.tier and acc.tier ~= tier then flushTier() end
            acc.tier = tier
            -- a quest-gated trainer's quests come first, as steps
            local spq = routeOpen and not SW.Prof.Knows(prof, s.spell) and SW.Special and SW.Special.For(s.spell)
            if spq and spq.quests and not spq.unlocked and not questsShown[spq.key] then
                questsShown[spq.key] = true
                n, y = QuestRows(f, n, y, spq)
            end
            -- what this step needs before it can be crafted at all: a tool you don't have, or
            -- the workstation it is made at - which you build, and which the route never said
            for _, t in ipairs(s.prereqs or {}) do
                if not SW.Solver.PrereqDone(t, owned) then
                    n = n + 1
                    local r = RouteRow(f, n)
                    r.bg:Hide()
                    r.icon:SetTexture(U.ItemIcon(t.item))
                    r.range:SetText(t.recipe and "|cff66bbffrecipe|r"
                        or (t.station and "|cffffd100build|r" or "|cffffd100tool|r"))   -- 
                    r.text:SetText(t.recipe
                        and ("Buy %s |cff8a8a8a(%s)|r"):format(ItemText(t.item), t.priceSource == "vendor"
                            and (SW.RecipeVendorWhere(t.item) or "vendor") or "AH")
                        or ("%s %s"):format(t.buy and "Buy" or "Make", ItemText(t.item)))
                    r:SetCrafts("1")
                    r.right:SetText(Cost(t.cost or 0, false))
                    acc.cost = acc.cost + (t.cost or 0)   -- a recipe or tool bought is part of the tier's bill
                    r.tipItem, r.tipSpell, r.tipExtra = t.item, t.spell, nil
                    r:SetScript("OnMouseUp", nil)   -- pooled rows
                    r:ClearAllPoints()
                    r:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
                    r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
                    r:Show()
                    y = y - FitRow(r, rowW, ROW) - 1
                end
            end
            n = n + 1
            local r = RouteRow(f, n)
            local current = rank >= s.from       -- (it is drawn, so it is open: Plan.StepOpen above)
            -- the step you are on stands out: it is where a click in the route usually goes
            r.bg:SetShown(current)
            if current then r.bg:SetColorTexture(1, 0.82, 0.3, 0.14) end
            r.icon:SetTexture(U.RecipeIcon(s.item, s.spell))
            r.range:SetText(("%d-%d"):format(s.from, s.to))
            local partial = false
            for _, m in ipairs(s.mats) do if NoPrice(m.priceSource) then partial = true end end
            local known = SW.Prof.Knows(prof, s.spell)
            -- How you get it is the status column's job now. The name keeps only what the icon can't
            -- say: which NPC, and what a recipe costs.
            SetStepStatus(r, s, known)
            local sp = not known and SW.Special and SW.Special.For(s.spell)
            local trainerOnly = (s.source == "t" or s.source == "a") and not s.buyRecipe
            r.text:SetText((sp and ("|cffff9933%s:|r "):format(sp.who) or "")
                .. U.RecipeName(s.spell)
                .. ((known or trainerOnly or sp) and "" or (" " .. StepSource(s, known))))
            -- the step's notes ("all 454 the route uses ...", "you have the mats") live in its tooltip:
            -- on the row they wrapped every line of the route
            -- worked out once: the row, its notes and the open-click below all show this number
            local crafts = current and Plan.CraftsLeft(s, rank) or s.crafts
            local notes = (MakeTag(s, crafts)
                .. MatsTag(s)):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", ""):gsub("%)%s+%(", "), (")
            r:SetCrafts(tostring(crafts))
            acc.crafts = (acc.crafts or 0) + crafts
            r.right:SetText(Cost(crafts * Plan.StepCost(s), partial))
            -- profit / loss of the crafts still to make here, and the running total for the tier
            local plCost, plValue, plNet, plHow, plKnown = Plan.StepProfit(s, crafts)
            -- and what the crafts already made in this step's range came to, at the same prices
            local made = Plan.Made(prof, s.spell, s.from, s.to)
            local acCost, acValue, acNet, _, acKnown = Plan.StepProfit(s, made)
            SetPL(r, PL(plNet, plKnown), made > 0 and PL(acNet, acKnown) or NOT_YET)
            acc.steps = acc.steps + 1
            acc.cost, acc.value = acc.cost + plCost, acc.value + plValue
            acc.known = acc.known and plKnown
            r.tipItem, r.tipSpell = s.item, s.spell
            local stepN = crafts
            local baseTip = StepTooltip(s)
            local stepTip = function(tt)
                baseTip(tt)
                if notes ~= "" then tt:AddLine(notes, 0.56, 0.83, 0.35, true) end
                tt:AddLine(" ")
                tt:AddDoubleLine(("Materials for %d crafts still to make"):format(crafts), Coins(plCost),
                    0.85, 0.85, 0.85, 1, 1, 1)
                tt:AddDoubleLine((plHow == "vendor" and "Sold to a vendor")
                    or (plHow == "used" and "Used by later steps, not sold") or "Nothing to sell", Coins(plValue),
                    0.85, 0.85, 0.85, 1, 1, 1)
                tt:AddDoubleLine("Planned P/L", PL(plNet, plKnown), 1, 0.82, 0.3, 1, 1, 1)
                if made > 0 then
                    tt:AddDoubleLine(("Made so far: %d crafts, materials"):format(made), Coins(acCost),
                        0.85, 0.85, 0.85, 1, 1, 1)
                    tt:AddDoubleLine("Actual P/L", PL(acNet, acKnown), 1, 0.82, 0.3, 1, 1, 1)
                end
            end
            SpecialRow(r, s.spell, known, stepTip, prof, stepN)   -- pin, or select in the window
            -- A recipe you know opens the profession window on itself, like the Guide's Open button:
            -- the secure click is laid over the row while the mouse is on it (Core/CraftFlow.lua).
            if known and hasProf then r.flowProf, r.flowSpell, r.flowN = prof, s.spell, stepN end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
            r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
            r:Show()
            y = y - FitRow(r, rowW, ROW) - 1
        end
    end
    -- WHAT STAYS ON THE PAGE, AND WHAT YOU GO AND ASK FOR. This was eight notes stacked under
    -- the route: a legend, the estimate marker explained, where the plan ends and why, the cost
    -- against your purse, how far prices reach, why the route stops, the remaining total, and
    -- which mode you are on. The fourth time a page here has been called too much to read.
    --
    -- The total is what someone is looking for; the legend only earns its line when a marker is
    -- actually on screen above it. Every reason moved to the hover on the total.
    --
    -- Now the totals are the summary tiles above the list and the legend is the header's tooltip, so
    -- the one line left under the list is where the route ends, when it ends early.
    flushTier()   -- the last tier's total, under its last step
    local notes, why = {}, {}
    local restCrafts, restCost = Plan.Remaining(prof)

    if skippedSteps > 0 and routeOpen then
        n = n + 1
        local more = RouteRow(f, n)
        more.bg:Hide()
        more.icon:SetTexture(nil)
        if more.rarity then more.rarity:Hide() end
        more.range:SetText("")
        more.text:SetText(("|cff8a8a8a... and %d more steps, to skill %d|r")
            :format(skippedSteps, route.to))
        more.right:SetText("")
        more.tipItem, more.tipSpell, more.tipExtra = nil, nil, nil
        more:SetScript("OnMouseUp", nil)
        more:ClearAllPoints()
        more:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y)
        more:SetPoint("RIGHT", c, "RIGHT", -4, 0)
        more:Show()
        y = y - ROW
    end

    -- the reasons, for whoever hovers the crafts tile
    local anyEstimated = false
    for _, st in ipairs(route.steps) do
        if st.to > rank and st.learnEstimated and not SW.Prof.Knows(prof, st.spell) then anyEstimated = true end
    end
    if anyEstimated then
        why[#why + 1] = "The skill a trainer recipe needs is not in the game data, so some of these "
            .. "numbers are ours. Open the trainer once and Project Income uses the real one."
    end
    local ceiling = SW.Ceiling(prof)
    local target = SW.Target(prof)
    if target < ceiling then
        why[#why + 1] = ("Planned to your target, %d (box at the top right, or /pi target). Clear it "
            .. "to plan the whole way to %d."):format(target, ceiling)
    else
    why[#why + 1] = ceiling > SW.MAX_RANK
        and ("Planned to %d: a character here has reached that, past the 300 the game data stops at.")
            :format(ceiling)
        or "Planned to 300, the highest skill any recipe in this build needs."
    end
    local reach, total, purse = Plan.GoldReach(prof)
    if reach and total and purse and reach < route.to then
        why[#why + 1] = ("The rest costs about %s and you have %s: enough to reach about %d.")
            :format(SW.MoneyShort(total), SW.MoneyShort(purse), reach)
    end
    if route.pricedTo and route.pricedTo > route.from and route.pricedTo < route.to then
        why[#why + 1] = ("Planned on price up to %d. From there a step needs materials nobody had for "
            .. "sale at the last scan - nothing priced gives skill there - so its gold is not in the total.")
            :format(route.pricedTo)
    end
    if route.gapAt then
        -- NAME WHAT ENDS IT. This used to say the route stopped because no trainer recipe went
        -- past that rank, and blame recipes from unknown drops. For every profession where a
        -- route really does stop, that is not what stops it - a workstation does, and we have
        -- carried which one on every recipe since the beginning without ever saying it.
        local stations = Plan.GapStations(prof, route.gapAt)
        if stations then
            -- one sentence, not two: the page is three lines and this is one fact
            local bits = {}
            for _, st in ipairs(stations) do
                bits[#bits + 1] = ("|cffffd100%s|r|cff8a8a8a (%d, to %d)|r")
                    :format(st.name, st.count, st.to)
            end
            notes[#notes + 1] = ("|cff8a8a8aEnds at|r |cffffd100%d|r|cff8a8a8a - past that you "
                .. "need|r %s"):format(route.gapAt, table.concat(bits, ", "))
            local gate = stations[1] and stations[1].build
            why[#why + 1] = gate
                and (("The recipes that would carry it further are made at a %s, and building one "
                      .. "needs %d in this profession - the rank the route is trying to reach. They "
                      .. "are in the list below."):format(stations[1].name, gate))
                or ("The recipes that would carry it further are made at a workstation this "
                    .. "profession has no recipe for. They are in the list below.")
        else
            notes[#notes + 1] = ("|cff8a8a8aThe route ends at|r |cffffd100%d|r|cff8a8a8a.|r")
                :format(route.gapAt)
            why[#why + 1] = ("No trainer recipe gives skill past %d. Most of Forever's new recipes "
                .. "come from recipe items whose drops and vendors aren't known yet, so the plan "
                .. "can only use one once you have learned it."):format(route.gapAt)
        end
    end
    DrawSummary(f, prof, route, rank, restCrafts, restCost, why, plTotal)

    f.note:SetText(table.concat(notes, "\n"))
    f.note:ClearAllPoints()
    f.note:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y - 8)
    f.note:SetWidth(c:GetWidth() - 10)
    y = y - 8 - f.note:GetStringHeight()

    c:SetHeight(-y + 16)
    -- the redraw took the open-click off; if the mouse is still on a recipe, put it back
    for i = 1, n do
        local r = f.rows[i]
        if r and r.flowSpell and r:IsShown() and r:IsMouseOver() then
            SW.CraftFlow.Cover(r)
            break
        end
    end
end

-- ---------------------------------------------------------------------------
-- Learn: the trainer lists that used to sit under the route
-- ---------------------------------------------------------------------------
local function BuildList(f)
    local sf = U.Scroll(f)
    sf:SetPoint("TOPLEFT", 0, 0)
    sf:SetPoint("BOTTOMRIGHT", -22, 0)
    f.sf, f.c = sf, sf.child
    f.rows = {}
    f.note = U.Text(sf.child, "GameFontHighlightSmall", "LEFT", true)
end

-- A list tab can be several sections drawn one after another into the same scroll child (Trainers =
-- what to learn + every trainer; Income = cooldowns + the Arcanite goal). While f.chain is set, a
-- section starts where the last one stopped and hands its end back instead of closing the list.
local function ChainStart(f)
    if f.chain then return f.chain.y, f.chain.n end
    return -2, 0
end

local function FinishList(f, y, n, text)
    if f.chain then
        f.chain.y, f.chain.n = y, n or f.chain.n
        if text and text ~= "" then f.chain.notes[#f.chain.notes + 1] = text end
        return
    end
    local c = f.c
    f.note:SetText(text or "")
    f.note:ClearAllPoints()
    f.note:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y - 8)
    f.note:SetWidth(c:GetWidth() - 10)
    y = y - 8 - f.note:GetStringHeight()
    c:SetHeight(-y + 16)
end

-- A dark bar across the list, like the route's own header.
-- `wide`: the first column as wide as the rows under it use (a skill range, a time, gold per day)
-- rather than the narrow skill-number one, so its header is not cut to "pe...".
local function BarRow(f, n, y, left, label, right, tip, wide)
    local h = RouteRow(f, n, not wide)
    h:SetHeight(HEADER)
    h.bg:Show()
    h.bg:SetColorTexture(0, 0, 0, 0.45)
    h.icon:SetTexture(nil)
    if h.rarity then h.rarity:Hide() end
    h.range:SetText(left or "")
    h.text:SetText(label or "")
    h.right:SetText(right or "")
    h.tipItem, h.tipSpell, h.tipExtra = nil, nil, tip
    h:SetScript("OnMouseUp", nil)
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", f.c, "TOPLEFT", 0, y)
    h:SetPoint("RIGHT", f.c, "RIGHT", 0, 0)
    h:Show()
    return y - HEADER
end

local function RefreshLearn(f)
    local prof = win.prof
    f.c:SetWidth(f.sf:GetWidth())
    if not f.chain then HidePool(f.rows, 1) end
    local y0, n0 = ChainStart(f)
    local y, n = DrawTrainable(f, prof, f.c, y0, n0)
    FinishList(f, y, n, n == n0 and "|cff8a8a8aNothing to learn or look out for right now.|r"
        or "|cff8a8a8aClick a group to open or close it. The number on the left is the skill it needs to learn.|r")
end

-- ---------------------------------------------------------------------------
-- Arcanite: everything between you and Transmute: Arcanite, and the route there
-- ---------------------------------------------------------------------------
local ALCHEMY = 171
local READY = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
local NOT_READY = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14|t"

local function CheckRow(f, n, y, done, key, text, right, tip, icon, pin)
    local r = RouteRow(f, n)
    r.bg:Hide()
    r.icon:SetTexture(icon or (done and "Interface\\RaidFrame\\ReadyCheck-Ready"
        or "Interface\\RaidFrame\\ReadyCheck-NotReady"))
    r.range:SetText(key or "")
    r.text:SetText(done and ("|cff8a8a8a" .. text .. "|r") or text)
    r.right:SetText(right or "")
    local tipFn = tip
    if pin then
        tipFn = function(tt)
            if tip then tip(tt) else tt:AddLine(text, 1, 0.82, 0.3) end
            if pin.where then tt:AddLine(pin.where, 0.85, 0.85, 0.85, true) end
            PinTip(tt, pin.who)
        end
    end
    r.tipItem, r.tipSpell, r.tipExtra = nil, nil, tipFn
    r:SetScript("OnMouseUp", pin and function() SW.Pins.Drop(pin.who, pin.where) end or nil)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", f.c, "TOPLEFT", 0, y)
    r:SetPoint("RIGHT", f.c, "RIGHT", -2, 0)
    r:Show()
    return y - ROW - 1
end

local function BuildArcanite(f)
    BuildList(f)
    f.plan = U.Button(f.c, "Plan the route to 275", 170, 22)
    f.plan:SetScript("OnClick", function()
        SW.SetTarget(ALCHEMY, SW.Transmutes.ARCANITE_SKILL)
        SW.RefreshWindow()
    end)
end

local function RefreshArcanite(f)
    local T = SW.Transmutes
    local c = f.c
    c:SetWidth(f.sf:GetWidth())
    if not f.chain then HidePool(f.rows, 1) end
    f.plan:Hide()
    local cp = SW.CharProf(ALCHEMY)
    local rank = cp.has and (SW.Prof.Rank(ALCHEMY) or 0) or 0
    local max = cp.max or 0
    local level = UnitLevel and UnitLevel("player") or 0
    local GOAL = T.ARCANITE_SKILL
    local arc = T.Get(T.ARCANITE)
    local leg = T.Get(T.LEGIONITE)
    -- the two share one 47-hour cooldown, so the one that pays more today is the one to cast
    local best = arc
    if leg and leg.perDay and (not (best and best.perDay) or leg.perDay > best.perDay) then best = leg end
    local y, n = ChainStart(f)

    n = n + 1
    y = BarRow(f, n, y, "|cff8a8a8agoal|r", "|cffffd100Transmute: Arcanite / Legionite|r",
        best and best.perDay and (T.Gold(best.perDay) .. "|cff8a8a8a/day|r") or "",
        function(tt)
            tt:AddLine("Transmute: Arcanite or Legionite", 1, 0.82, 0.3)
            tt:AddLine("Arcanite: 1 Thorium Bar + 1 Arcane Crystal. Legionite: 1 Heavy Thorium Bar + 1 Fel "
                .. "Crystal. Both need Alchemy 275 and share ONE 47-hour cooldown in WoW: Forever, so each "
                .. "time it is ready you make one bar or the other.", 0.85, 0.85, 0.85, true)
            tt:AddLine("The number on the right is what the better of the two makes per day at today's prices.",
                0.6, 0.6, 0.6, true)
        end)

    -- 1. character level for Artisan
    n = n + 1
    y = CheckRow(f, n, y, level >= 35, "lvl 35", "Character level 35 (for Artisan)",
        ("|cff8a8a8ayou|r %d"):format(level))
    -- 2. Expert rank
    local expertHint = SW.TrainerHint and SW.TrainerHint(ALCHEMY, "Expert")
    n = n + 1
    local expertNpc = SW.Special.RankTrainer(ALCHEMY, "Expert")
    y = CheckRow(f, n, y, max >= 225, "125", "Train Expert Alchemy (level 20)",
        (max >= 225 or not expertNpc) and "" or ("|cff66bbff%s - map pin|r"):format(expertNpc.who),
        expertHint and function(tt)
            tt:AddLine("Expert Alchemy", 1, 0.82, 0.3)
            tt:AddLine(expertHint, 0.6, 0.8, 1, true)
        end, nil, max < 225 and expertNpc or nil)
    -- 3. Artisan rank
    local artisanHint = SW.TrainerHint and SW.TrainerHint(ALCHEMY, "Artisan")
    n = n + 1
    local artisanNpc = SW.Special.RankTrainer(ALCHEMY, "Artisan")
    local artisanAlt = SW.Special.ExtraRankTrainer(ALCHEMY, "Artisan")
    y = CheckRow(f, n, y, max >= 300, "200", "Train Artisan Alchemy (level 35)",
        (max >= 300 or not artisanNpc) and "" or ("|cff66bbff%s - map pin|r"):format(artisanNpc.who),
        function(tt)
            tt:AddLine("Artisan Alchemy", 1, 0.82, 0.3)
            if artisanHint then tt:AddLine(artisanHint, 0.6, 0.8, 1, true) end
            if artisanAlt then
                tt:AddLine(("Forever also has %s in %s, for both factions."):format(artisanAlt.who, artisanAlt.where),
                    0.85, 0.85, 0.85, true)
            end
        end, nil, max < 300 and artisanNpc or nil)
    -- 4. Philosopher's Stone: the tool every transmute needs
    local haveStone = (C_Item.GetItemCount(9149, true) or 0) > 0 or (C_Item.GetItemCount(13503, true) or 0) > 0
    local stoneRow = T.Row(ALCHEMY, T.PHILOSOPHERS_STONE)
    local stoneCost, stoneMissing = 0, false
    if stoneRow then
        local mats = stoneRow[10]
        for i = 1, #mats, 2 do
            local u = T.Price(mats[i])
            if u then stoneCost = stoneCost + u * mats[i + 1] else stoneMissing = true end
        end
    end
    n = n + 1
    y = CheckRow(f, n, y, haveStone, "225", "Make a Philosopher's Stone",
        haveStone and "" or Cost(stoneCost, stoneMissing), function(tt)
            tt:AddLine("Philosopher's Stone", 1, 0.82, 0.3)
            tt:AddLine("Every transmute needs one in your bags. It is not used up.", 0.85, 0.85, 0.85, true)
            if stoneRow then
                local mats = stoneRow[10]
                for i = 1, #mats, 2 do
                    local u = T.Price(mats[i])
                    tt:AddDoubleLine(("%dx %s"):format(mats[i + 1], ItemText(mats[i])),
                        u and SW.MoneyShort(u * mats[i + 1]) or "|cff8a8a8ano price|r", 1, 1, 1, 1, 1, 1)
                end
                if stoneRow[11] and stoneRow[11] > 0 then
                    tt:AddLine("Learned from " .. ItemText(stoneRow[11]), 0.6, 0.6, 0.6, true)
                end
            end
        end)
    -- 5. Alchemy 275, with what the route there costs
    local remainingText = ""
    local onTarget = SW.Target(ALCHEMY) == GOAL
    if rank < GOAL and onTarget then
        local crafts, cost = Plan.Remaining(ALCHEMY)
        if crafts and crafts > 0 then
            remainingText = ("|cff8a8a8a~%d crafts|r %s"):format(crafts, SW.MoneyShort(cost))
        elseif Plan.Solving(ALCHEMY) then
            remainingText = "|cff8a8a8aworking...|r"
        end
    end
    n = n + 1
    y = CheckRow(f, n, y, rank >= GOAL, "275", ("Alchemy %d  |cff8a8a8a(you: %d)|r"):format(GOAL, rank),
        remainingText)
    -- 6. the recipe itself
    local knowsArc = SW.Prof.Knows(ALCHEMY, T.ARCANITE)
    n = n + 1
    y = CheckRow(f, n, y, knowsArc, "275", "Buy the recipe: Pestlezugg, Gadgetzan",
        knowsArc and "" or "|cff66bbffmap pin|r", function(tt)
            tt:AddLine("Recipe: Transmute Arcanite", 1, 0.82, 0.3)
            tt:AddLine("Sold by Alchemist Pestlezugg in Gadgetzan, Tanaris. Needs Alchemy 275.",
                0.85, 0.85, 0.85, true)
        end, nil, not knowsArc and { who = "Alchemist Pestlezugg", where = "Gadgetzan, Tanaris" } or nil)
    -- 6b. Legionite: optional, same cooldown
    local knowsLeg = SW.Prof.Knows(ALCHEMY, T.LEGIONITE)
    local legRecipePrice = T.Price(T.LEGIONITE_RECIPE)
    n = n + 1
    y = CheckRow(f, n, y, knowsLeg, "275", "Get Recipe: Transmute Legionite (optional)",
        (not knowsLeg and legRecipePrice) and ("|cff8a8a8aAH|r " .. SW.MoneyShort(legRecipePrice)) or "",
        function(tt)
            tt:AddLine("Recipe: Transmute Legionite", 1, 0.82, 0.3)
            tt:AddLine("A rare drop from the Felguard Sentinel and Mazzogore in Hyjal, or buy it on the "
                .. "auction house. Needs Alchemy 275.", 0.85, 0.85, 0.85, true)
            tt:AddLine("It shares Arcanite's 47-hour cooldown, so it doesn't add a second bar - it gives "
                .. "you the choice of whichever pays more.", 0.6, 0.6, 0.6, true)
        end, nil, not knowsLeg and { who = "Felguard Sentinel", where = "Hyjal (it drops the recipe, rarely)" } or nil)
    -- 7. what each cast makes today, the better one marked
    local function CastRow(v, label, barItem, barName)
        if not v then return end
        n = n + 1
        local mark = (v == best and leg and arc) and "  |cff40d040best today|r" or ""
        y = CheckRow(f, n, y, false, "47h", label .. mark, T.Gold(v.profit) .. "|cff8a8a8a/cast|r", function(tt)
            tt:AddLine(("One %s at today's prices"):format(v.name), 1, 0.82, 0.3)
            for _, m in ipairs(v.mats) do
                tt:AddDoubleLine(("%dx %s"):format(m.count, ItemText(m.id)),
                    m.unit and SW.MoneyShort(m.unit * m.count) or "|cff8a8a8ano price|r", 1, 1, 1, 1, 1, 1)
            end
            tt:AddDoubleLine(barName .. ", after the 5% AH cut",
                v.value and SW.MoneyShort(v.value) or "|cff8a8a8ano price|r", 1, 1, 1, 1, 1, 1)
            tt:AddDoubleLine("Profit per cast", T.Gold(v.profit), 1, 0.82, 0.3, 1, 1, 1)
            if v.perDay then tt:AddDoubleLine("Per day (47h cooldown)", T.Gold(v.perDay), 1, 0.82, 0.3, 1, 1, 1) end
        end, C_Item.GetItemIconByID and C_Item.GetItemIconByID(barItem) or nil)
    end
    CastRow(arc, "Arcanite: Thorium Bar + Arcane Crystal", 12360, "Arcanite Bar")
    CastRow(leg, "Legionite: Heavy Thorium + Fel Crystal", 251290, "Legionite Bar")

    -- THE ROUTE TO 275: only the crafting steps, from where you are.
    y = y - 6
    n = n + 1
    y = BarRow(f, n, y, "|cff8a8a8askill|r", ("|cffffd100Route to %d|r"):format(GOAL),
        rank < GOAL and ("|cff8a8a8a%d to %d|r"):format(rank, GOAL) or "")
    local note
    if rank >= GOAL then
        note = "|cff40d040You are at 275.|r Buy the recipe and transmute."
    elseif not onTarget then
        f.plan:ClearAllPoints()
        f.plan:SetPoint("TOPLEFT", c, "TOPLEFT", 4, y - 6)
        f.plan:Show()
        y = y - 34
        note = ("|cff8a8a8aYour Alchemy route is planned to %d. Press the button to plan it to 275 - the "
            .. "Route and Shopping list follow.|r"):format(SW.Target(ALCHEMY))
    else
        local route = Plan.Route(ALCHEMY)
        if not route then
            note = "|cff8a8a8aWorking out your route...|r"
        else
            local questsShown = {}
            for _, s in ipairs(route.steps) do
                local spq = s.to > rank and not SW.Prof.Knows(ALCHEMY, s.spell) and SW.Special.For(s.spell)
                if spq and spq.quests and not spq.unlocked and not questsShown[spq.key] then
                    questsShown[spq.key] = true
                    n, y = QuestRows(f, n, y, spq)
                end
                if Plan.StepOpen(s, rank) then
                    local current = rank >= s.from
                    local crafts = current and Plan.CraftsLeft(s, rank) or s.crafts
                    local each, known = Plan.StepCost(s)
                    n = n + 1
                    local r = RouteRow(f, n)
                    r.bg:SetShown(current)
                    r.icon:SetTexture(U.RecipeIcon(s.item, s.spell))
                    r.range:SetText(("%d-%d"):format(rank < s.to and math.max(s.from, rank) or s.from, s.to))
                    local learned = SW.Prof.Knows(ALCHEMY, s.spell)
                    r.text:SetText((learned and "" or UniquePrefix(s.spell, learned) or "|cffff8040*|r ")
                        .. U.RecipeName(s.spell) .. " "
                        .. StepSource(s, learned))
                    r.right:SetText(("x%d  %s"):format(crafts, Cost(crafts * each, not known)))
                    r.tipItem, r.tipSpell = s.item, s.spell
                    SpecialRow(r, s.spell, learned, nil)   -- special trainer: callout + map pin
                    r:ClearAllPoints()
                    r:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
                    r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
                    r:Show()
                    y = y - ROW - 1
                end
            end
            note = "|cffff8040*|r |cff8a8a8a= not learned yet: from the trainer, or a recipe to buy (its price "
                .. "is in the total).|r " .. BOOK_ICON .. " |cff8a8a8aonly that NPC teaches it,|r " .. QUEST_ICON
                .. " |cff8a8a8ado their quests first - click for a map pin. Materials and recipes are in the "
                .. "Shopping list.|r"
        end
    end
    FinishList(f, y, n, note)
end

-- ---------------------------------------------------------------------------
-- Transmutes: what every transmute and profession cooldown makes at today's prices
-- ---------------------------------------------------------------------------
local function CooldownText(cd)
    if not cd or cd == 0 then return "no cd" end
    return ("%dh"):format(cd)
end

local function RefreshXmute(f)
    local T = SW.Transmutes
    local c = f.c
    c:SetWidth(f.sf:GetWidth())
    if not f.chain then HidePool(f.rows, 1) end
    local y, n = ChainStart(f)
    n = n + 1
    y = BarRow(f, n, y, "|cff8a8a8aper day|r", "|cffffd100Cooldown crafts|r", "|cff8a8a8aper cast|r",
        function(tt)
            tt:AddLine("Cooldown crafts", 1, 0.82, 0.3)
            tt:AddLine("Every transmute, plus the other professions' cooldowns, at today's prices: what the "
                .. "materials cost against what the result sells for after the 5% auction house cut.",
                0.85, 0.85, 0.85, true)
        end, true)
    for _, v in ipairs(T.All()) do
        n = n + 1
        local r = RouteRow(f, n)
        r.bg:Hide()
        r.icon:SetTexture(U.ItemIcon(v.item))
        r.range:SetText(v.perDay and T.Gold(v.perDay) or "|cff8a8a8a-|r")
        r.text:SetText(("%s%s |cff8a8a8a%s, %s|r"):format(v.known and (READY .. " ") or "", v.name,
            CooldownText(v.cd), T.ProfName(v.prof)))
        r.right:SetText(T.Gold(v.profit))
        r.tipItem, r.tipSpell = v.item, nil
        r.tipExtra = function(tt)
            tt:AddLine(" ")
            tt:AddLine(v.name, 1, 0.82, 0.3)
            tt:AddDoubleLine("Cooldown", CooldownText(v.cd), 0.7, 0.7, 0.7, 1, 1, 1)
            tt:AddDoubleLine("Needs", ("%s %d"):format(T.ProfName(v.prof), v.learn or 0), 0.7, 0.7, 0.7, 1, 1, 1)
            if v.src then
                tt:AddDoubleLine("Recipe from", v.src, 0.7, 0.7, 0.7, 1, 1, 1)
            elseif v.recipeItem and v.recipeItem > 0 then
                tt:AddDoubleLine("Recipe", ItemText(v.recipeItem), 0.7, 0.7, 0.7, 1, 1, 1)
            end
            if v.note then tt:AddLine(v.note, 0.6, 0.6, 0.6, true) end
            for _, m in ipairs(v.mats) do
                tt:AddDoubleLine(("%dx %s"):format(m.count, ItemText(m.id)),
                    m.unit and SW.MoneyShort(m.unit * m.count) or "|cff8a8a8ano price|r", 1, 1, 1, 1, 1, 1)
            end
            tt:AddDoubleLine(("Sells (%dx, after AH cut)"):format(v.qty),
                v.value and SW.MoneyShort(v.value) or "|cff8a8a8ano price|r", 1, 1, 1, 1, 1, 1)
            tt:AddDoubleLine("Profit per cast", T.Gold(v.profit), 1, 0.82, 0.3, 1, 1, 1)
            if v.perDay then tt:AddDoubleLine("Profit per day", T.Gold(v.perDay), 1, 0.82, 0.3, 1, 1, 1) end
            tt:AddLine(v.known and "You know this one." or "This character doesn't have it.", 0.6, 0.6, 0.6)
            if v.npc then PinTip(tt, v.npc) end
        end
        r:SetScript("OnMouseUp", v.npc and function() SW.Pins.Drop(v.npc, v.src) end or nil)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
        r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
        r:Show()
        y = y - ROW - 1
    end
    local src = SW.Prices.SourceText()
    FinishList(f, y, n, ("|cff8a8a8aBest first, by gold per day; 1-hour and no-cooldown crafts by one cast. "
        .. "%s = you know it. Prices: %s, lowest listing, after the 5%% AH cut. Cooldowns are WoW: "
        .. "Forever's. Arcanite, Legionite and the essence transmutes share ONE timer (one at a "
        .. "time); Iron to Gold and Mithril to Truesilver look separate.|r")
        :format(READY, src or "vendors only - scan or use Auctionator"))
end

-- ---------------------------------------------------------------------------
-- Trainers: special trainers, books and quests first, then every profession trainer by
-- profession, both factions. Click any row for a map pin; hover for the details.
-- ---------------------------------------------------------------------------
local TRAINER_PROFS = { 171, 164, 333, 202, 165, 197, 182, 186, 393, 185, 129, 356 }
local TRAINER_PROF_NAME = { [171] = "Alchemy", [164] = "Blacksmithing", [333] = "Enchanting", [202] = "Engineering",
    [165] = "Leatherworking", [197] = "Tailoring", [182] = "Herbalism", [186] = "Mining", [393] = "Skinning",
    [185] = "Cooking", [129] = "First Aid", [356] = "Fishing" }
local FACTION_TAG = { A = "|cff4a8cffA|r", H = "|cffff4a4aH|r", AH = "|cffccccccA/H|r" }

local function TrainerRow(f, n, y, icon, tag, text, right, tip, pin, indent)
    local r = RouteRow(f, n, true)
    r.bg:Hide()
    r.icon:SetTexture(icon)
    r.range:SetText(tag or "")
    r.text:SetText(text or "")
    r.right:SetText(right or "")
    r.tipItem, r.tipSpell = nil, nil
    r.tipExtra = function(tt)
        if tip then tip(tt) end
        if pin then tt:AddLine(("Click for a map pin (%.1f, %.1f)."):format(pin.x, pin.y), PIN_RGB[1], PIN_RGB[2], PIN_RGB[3]) end
    end
    r:SetScript("OnMouseUp", pin and function() SW.Pins.DropAt(pin.m, pin.x, pin.y, pin.who) end or nil)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", f.c, "TOPLEFT", indent or 6, y)
    r:SetPoint("RIGHT", f.c, "RIGHT", -2, 0)
    r:Show()
    return y - TIGHT
end

local function GroupBar(f, n, y, key, label, count, open)
    local h = RouteRow(f, n, true)
    h:SetHeight(HEADER)
    h.bg:Show()
    h.bg:SetColorTexture(0, 0, 0, 0.45)
    h.icon:SetTexture(nil)
    if h.rarity then h.rarity:Hide() end
    h.range:SetText("")
    h.text:SetText(("%s |cffffd100%s|r"):format(open and "-" or "+", label))
    h.right:SetText(("|cff8a8a8a%d|r"):format(count))
    h.tipItem, h.tipSpell, h.tipExtra = nil, nil, nil
    h:SetScript("OnMouseUp", function()
        local st = SW.Settings()
        st.trainerOpen = st.trainerOpen or {}
        st.trainerOpen[key] = not open
        SW.RefreshWindow()
    end)
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", f.c, "TOPLEFT", 0, y)
    h:SetPoint("RIGHT", f.c, "RIGHT", 0, 0)
    h:Show()
    return y - HEADER
end

local function RefreshTrainers(f)
    local c = f.c
    c:SetWidth(f.sf:GetWidth())
    if not f.chain then HidePool(f.rows, 1) end
    local mine = UnitFactionGroup and UnitFactionGroup("player") == "Horde" and "H" or "A"
    local function mineFirst(fac) return (fac == mine and 0) or (fac == "AH" and 1) or 2 end
    local openState = SW.Settings().trainerOpen or {}
    local current = win.prof
    local function isOpen(key, default)
        local v = openState[key]
        if v == nil then return default end
        return v
    end
    local y, n = ChainStart(f)

    -- special trainers, books and quests
    local specials = {}
    for _, e in ipairs(SW.Special.TRAINERS or {}) do specials[#specials + 1] = e end
    table.sort(specials, function(a, b)
        if (a.prof == current) ~= (b.prof == current) then return a.prof == current end
        if mineFirst(a.f) ~= mineFirst(b.f) then return mineFirst(a.f) < mineFirst(b.f) end
        if a.prof ~= b.prof then return a.prof < b.prof end
        return a.who < b.who
    end)
    local openSpecial = isOpen("special", true)
    n = n + 1
    y = GroupBar(f, n, y, "special", "Special trainers, books and quests", #specials, openSpecial)
    if openSpecial then
        for _, e in ipairs(specials) do
            local qs = e.quests and SW.Special.QuestsFor(e.quests, e.f == "H" and "Horde" or "Alliance")
            local icon = (e.kind == "quest" and not (qs and qs.unlocked)) and "Interface\\GossipFrame\\AvailableQuestIcon"
                or "Interface\\Icons\\INV_Misc_Book_09"
            n = n + 1
            y = TrainerRow(f, n, y, icon, FACTION_TAG[e.f],
                ("%s |cff8a8a8a- %s:|r %s"):format(e.who, TRAINER_PROF_NAME[e.prof] or "?", e.what),
                "|cff8a8a8a" .. (e.where:match(", (.+)$") or e.where) .. "|r",
                function(tt)
                    tt:AddLine(e.who, 1, 0.82, 0.3)
                    tt:AddLine(("%s - %s"):format(TRAINER_PROF_NAME[e.prof] or "?", e.what), 1, 1, 1, true)
                    tt:AddLine(e.where, 0.85, 0.85, 0.85, true)
                    tt:AddDoubleLine("Faction", (e.f == "AH" and "both") or (e.f == "A" and "Alliance") or "Horde",
                        0.7, 0.7, 0.7, 1, 1, 1)
                    if qs then QuestLines(tt, qs) end
                end, { m = e.m, x = e.x, y = e.y, who = e.who })
        end
    end

    -- every profession trainer, the shown profession first
    local byProf = {}
    for _, t in ipairs(SW.Data.trainerList or {}) do
        byProf[t.p] = byProf[t.p] or {}
        table.insert(byProf[t.p], t)
    end
    local order = {}
    if current and byProf[current] then order[1] = current end
    for _, p in ipairs(TRAINER_PROFS) do if p ~= current then order[#order + 1] = p end end
    for _, p in ipairs(order) do
        local list = byProf[p]
        if list then
            table.sort(list, function(a, b)
                if mineFirst(a.f) ~= mineFirst(b.f) then return mineFirst(a.f) < mineFirst(b.f) end
                if a.r ~= b.r then return a.r > b.r end
                return a.n < b.n
            end)
            local open = isOpen(p, p == current)
            y = y - 4
            n = n + 1
            y = GroupBar(f, n, y, p, TRAINER_PROF_NAME[p] or tostring(p), #list, open)
            if open then
                for _, t in ipairs(list) do
                    n = n + 1
                    y = TrainerRow(f, n, y, nil, FACTION_TAG[t.f],
                        ("%s |cff8a8a8a<%s>|r"):format(t.n, t.t), "|cff8a8a8a" .. t.z .. "|r",
                        function(tt)
                            tt:AddLine(t.n, 1, 0.82, 0.3)
                            tt:AddLine("<" .. t.t .. ">", 1, 1, 1)
                            tt:AddLine(("%s (%.1f, %.1f)"):format(t.z, t.x, t.y), 0.85, 0.85, 0.85)
                            tt:AddDoubleLine("Faction", (t.f == "AH" and "both") or (t.f == "A" and "Alliance") or "Horde",
                                0.7, 0.7, 0.7, 1, 1, 1)
                            tt:AddLine("The title is the NPC's own; open the trainer to see what it teaches in Forever.",
                                0.6, 0.6, 0.6, true)
                        end, { m = t.m, x = t.x, y = t.y, who = t.n })
                end
            end
        end
    end
    FinishList(f, y, n, ("|cff8a8a8a%s Alliance  %s Horde  %s both. Click a heading to open or close it, a row for a "
        .. "map pin. Locations from Questie's Forever database.|r"):format(FACTION_TAG.A, FACTION_TAG.H, FACTION_TAG.AH))
end

-- ---------------------------------------------------------------------------
-- Merged tabs. Each section is drawn into the same list, one after another; a failing section
-- shows its error in the list rather than taking the rest of the tab with it.
-- ---------------------------------------------------------------------------
-- `startY`: where the first section begins, under anything the page draws above the list.
local function Chain(f, sections, startY)
    f.c:SetWidth(f.sf:GetWidth())
    HidePool(f.rows, 1)
    f.chain = { y = startY or -2, n = 0, notes = {} }
    for _, fn in ipairs(sections) do
        local ok, err = pcall(fn, f)
        if not ok then
            f.chain.notes[#f.chain.notes + 1] = "|cffff6060" .. tostring(err) .. "|r"
            SW.dbg("list section: %s", tostring(err))
        end
        f.chain.y = f.chain.y - 10
    end
    local ch = f.chain
    f.chain = nil
    FinishList(f, ch.y + 10, ch.n, table.concat(ch.notes, "\n\n"))
end

local function RefreshTrainersTab(f)
    Chain(f, { RefreshLearn, RefreshTrainers })
end

-- Income: what every cooldown earns today, then - for an alchemist, or whoever is looking at
-- Alchemy - the road to the Arcanite / Legionite transmute.
-- Your own cooldowns: one row per timer, ready ones first, with what the best of them pays today.
-- Click one with its profession window open and it is selected there.
-- The cooldown rows' unlock column: its width, and how far it sits in from the row's right end (past
-- the per-cast gold).
local UNLOCK_W, UNLOCK_RIGHT = 84, 62

local function RefreshMine(f)
    local T = SW.Transmutes
    local c = f.c
    local y, n = ChainStart(f)
    local mine = T.Mine()
    local alts = T.Alts()
    if #mine == 0 and #alts == 0 then return FinishList(f, y, n, nil) end
    local readyGold = 0
    local function addReady(list)
        for _, slot in ipairs(list) do
            if (slot.remaining or 1) <= 0 and slot.best.profit and slot.best.profit > 0 then readyGold = readyGold + slot.best.profit end
        end
    end
    addReady(mine)
    for _, alt in ipairs(alts) do addReady(alt.slots) end
    n = n + 1
    y = BarRow(f, n, y, "|cff8a8a8aready in|r", "|cffffd100Your cooldowns|r"
        .. (readyGold > 0 and ("  " .. T.Gold(readyGold) .. " |cff8a8a8aready|r") or ""),
        "|cff8a8a8aper cast|r",
        function(tt)
            tt:AddLine("Your cooldowns", 1, 0.82, 0.3)
            tt:AddLine("The cooldown crafts this character knows, one line per timer. For transmutes that "
                .. "share one timer, the line names the one that pays most today.", 0.85, 0.85, 0.85, true)
            tt:AddLine("Every character's timers show here, from any character: they count down from the last "
                .. "cast, so an alt's are right even while you're not on it. Log an alt in once to add it.", 0.6, 0.6, 0.6, true)
        end, true)
    -- the unlock column's header, where the rows below put their unlock times
    local head = f.rows[n]
    if not head.unlock then head.unlock = U.Text(head, "GameFontHighlightSmall", "RIGHT") end
    head.unlock:ClearAllPoints()
    head.unlock:SetPoint("RIGHT", head, "RIGHT", -UNLOCK_RIGHT, 0)
    head.unlock:SetWidth(UNLOCK_W)
    head.unlock:SetText("|cff8a8a8aunlocks|r")
    head.unlock:Show()
    local function drawSlot(slot, who)
        local v = slot.best
        n = n + 1
        local r = RouteRow(f, n)
        r.bg:SetShown((slot.remaining or 1) <= 0)
        if (slot.remaining or 1) <= 0 then r.bg:SetColorTexture(0.25, 0.8, 0.25, 0.08) end
        r.icon:SetTexture(U.ItemIcon(v.item))
        r.range:SetText(T.When(slot.remaining))
        local what = slot.group and ("%s |cff8a8a8a- best today:|r %s"):format(slot.name, v.name) or v.name
        r.text:SetText(who and ("|cffffffff%s|r |cff8a8a8a·|r %s"):format(who, what) or what)
        r.right:SetText(T.Gold(v.profit))
        -- the unlock column: when the timer is ready, in local time, lined up across the rows
        if not r.unlock then r.unlock = U.Text(r, "GameFontHighlightSmall", "RIGHT") end
        r.unlock:ClearAllPoints()
        r.unlock:SetPoint("RIGHT", r, "RIGHT", -UNLOCK_RIGHT, 0)
        r.unlock:SetWidth(UNLOCK_W)
        r.unlock:SetText(T.UnlockAt(slot.remaining))
        r.unlock:Show()
        r.text:SetPoint("RIGHT", r.unlock, "LEFT", -6, 0)
        r.tipItem, r.tipSpell = v.item, nil
        r.tipExtra = function(tt)
            tt:AddLine(" ")
            tt:AddLine(slot.group and (slot.name .. " (one shared timer)") or v.name, 1, 0.82, 0.3)
            tt:AddDoubleLine("Ready", T.When(slot.remaining), 0.7, 0.7, 0.7, 1, 1, 1)
            if (slot.remaining or 0) > 0 then
                tt:AddDoubleLine("Unlocks", T.UnlockAt(slot.remaining, true), 0.7, 0.7, 0.7, 1, 1, 1)
            end
            tt:AddDoubleLine("Best today", v.name, 0.7, 0.7, 0.7, 1, 1, 1)
            tt:AddDoubleLine("Profit per cast", T.Gold(v.profit), 0.7, 0.7, 0.7, 1, 1, 1)
            if who then
                tt:AddLine(("On %s - log in there to cast it."):format(who), 0.4, 0.73, 1, true)
            elseif v.spell and SW.CraftFlow then
                tt:AddLine(SW.CraftFlow.OpenFor(v.prof) and "Click: select it in your profession window."
                    or ("Open %s, then click here to jump to it."):format(T.ProfName(v.prof)), 0.4, 0.73, 1, true)
            end
        end
        r:SetScript("OnMouseUp", (v.spell and not who) and function()
            if SW.CraftFlow and SW.CraftFlow.OpenFor(v.prof) and not InCombatLockdown() then SW.CraftFlow.Select(v.spell, 1) end
        end or nil)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", c, "TOPLEFT", 0, y)
        r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
        r:Show()
        y = y - ROW - 1
    end
    for _, slot in ipairs(mine) do drawSlot(slot, nil) end
    for _, alt in ipairs(alts) do
        for _, slot in ipairs(alt.slots) do drawSlot(slot, alt.name) end
    end
    FinishList(f, y, n, nil)
end

-- The Income page's headline card: the cooldown that earns most per day (yours or an alt's), whose it
-- is, and when it is ready - with the Project Income coin. Returns where the list starts under it.
local HERO_H = 74
local function DrawIncomeHero(f)
    local T = SW.Transmutes
    local best, bestSlot, bestWho
    local function consider(slots, who)
        for _, slot in ipairs(slots or {}) do
            local v = slot.best
            if v and (v.perDay or 0) > ((best and best.perDay) or 0) then best, bestSlot, bestWho = v, slot, who end
        end
    end
    consider(T.Mine(), nil)
    for _, alt in ipairs(T.Alts()) do consider(alt.slots, alt.name) end
    local h = f.hero
    if not best then
        if h then h:Hide() end
        return -2
    end
    if not h then
        h = CreateFrame("Frame", nil, f.c)
        h:SetHeight(HERO_H)
        U.Box(h, U.T.panel, U.T.trimSoft, 1)
        local edge = h:CreateTexture(nil, "BORDER")
        edge:SetPoint("TOPLEFT")
        edge:SetPoint("TOPRIGHT")
        edge:SetHeight(2)
        U.Color(edge, U.T.goldTop)
        h.coin = h:CreateTexture(nil, "ARTWORK")
        h.coin:SetSize(56, 56)
        h.coin:SetPoint("LEFT", 10, 0)
        h.coin:SetTexture(U.MEDIA .. "coin")
        h.label = U.Text(h, "GameFontDisableSmall")
        h.label:SetPoint("TOPLEFT", h.coin, "TOPRIGHT", 12, 2)
        h.label:SetText("BEST COOLDOWN TODAY")
        h.value = U.Text(h, "GameFontHighlightLarge")
        h.value:SetPoint("TOPLEFT", h.label, "BOTTOMLEFT", 0, -3)
        h.sub = U.Text(h, "GameFontHighlightSmall")
        h.sub:SetPoint("TOPLEFT", h.value, "BOTTOMLEFT", 0, -3)
        h.sub:SetPoint("RIGHT", -10, 0)
        h.when = U.Text(h, "GameFontNormalSmall", "RIGHT", true)
        h.when:SetPoint("TOPRIGHT", -10, -9)
        f.hero = h
    end
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", f.c, "TOPLEFT", 0, -2)
    h:SetPoint("RIGHT", f.c, "RIGHT", -2, 0)
    h.value:SetText(("%s |cffb9ac91per day|r"):format(T.Gold(best.perDay)))
    h.sub:SetText(bestWho and ("%s, on %s"):format(best.name, bestWho) or best.name)
    local rem = bestSlot.remaining
    h.when:SetText((rem or 1) <= 0 and "|cff8fd35aReady now|r"
        or ("Ready in %s\n|cffb9ac91%s|r"):format(T.When(rem), T.UnlockAt(rem)))
    h:Show()
    return -2 - HERO_H - 10
end

local function RefreshIncome(f)
    local alch = win.prof == ALCHEMY or SW.CharProf(ALCHEMY).has
    if f.plan then f.plan:Hide() end
    Chain(f, alch and { RefreshMine, RefreshXmute, RefreshArcanite } or { RefreshMine, RefreshXmute },
        DrawIncomeHero(f))
end

-- ---------------------------------------------------------------------------
-- Shopping
-- ---------------------------------------------------------------------------
local SHOP_FOOT_H = 54

-- The shopping list's footer: still to buy (large), the route's whole bill and what the bags already
-- cover, and spent against plan. How much of the bill has no price goes in its tooltip, counted -
-- on a long route "at least 40g" can be a tenth of the truth, and the count is the honest way to say so.
local function DrawShopFoot(f, prof, groupCount)
    local foot = f.foot
    if groupCount == 0 then
        foot:Hide()
        return
    end
    foot:Show()
    -- the totals of what the list shows: this tier, or the whole route
    local tierOnly = SW.Settings().buyTier
    local short, total, unpriced = SW.Spent.ToBuy(prof, Plan.BuyGroups(prof))
    foot.label:SetText(tierOnly and "Still to buy, this tier" or "Still to buy")
    foot.value:SetText(SW.MoneyShort(short) .. (unpriced > 0 and " |cff8a8a8a+?|r" or ""))
    foot.sub:SetText(("|cff8a8a8a%s|r %s  |cff8a8a8a· in your bags|r %s"):format(
        tierOnly and "This tier" or "Whole route", SW.MoneyShort(total), SW.MoneyShort(total - short)))
    local sp = SpentNumbers(prof)
    if sp then
        foot.spent:SetText(("|cff8a8a8aSpent|r %s |cff8a8a8aof|r %s |cff8a8a8aplanned ·|r %s"):format(
            SW.MoneyShort(sp.spent), SW.MoneyShort(sp.plan),
            sp.over > 0 and ("|cffff6060%s over|r"):format(SW.MoneyShort(sp.over))
                or ("|cff40bf40%s under|r"):format(SW.MoneyShort(-sp.over))))
    else
        foot.spent:SetText("")
    end
    foot.tip = function(tt)
        tt:AddLine("Totals", 1, 0.82, 0.3)
        tt:AddDoubleLine("Everything the route uses", SW.MoneyShort(total), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Already in your bags or bank", SW.MoneyShort(total - short), 0.85, 0.85, 0.85, 1, 1, 1)
        tt:AddDoubleLine("Still to buy", SW.MoneyShort(short), 1, 0.82, 0.3, 1, 1, 1)
        if sp then
            tt:AddLine(" ")
            tt:AddDoubleLine("Plan when you started", SW.MoneyShort(sp.plan), 0.85, 0.85, 0.85, 1, 1, 1)
            tt:AddDoubleLine("Already in your bags then", SW.MoneyShort(sp.had), 0.85, 0.85, 0.85, 1, 1, 1)
            tt:AddDoubleLine("Spent on the route since", SW.MoneyShort(sp.spent), 0.85, 0.85, 0.85, 1, 1, 1)
            tt:AddDoubleLine("Heading for", SW.MoneyShort(sp.projected), 0.85, 0.85, 0.85, 1, 1, 1)
        end
        if unpriced > 0 then
            tt:AddLine(" ")
            tt:AddLine(("%d material%s with no price %s left out. %s"):format(unpriced,
                unpriced == 1 and "" or "s", unpriced == 1 and "is" or "are", NoPriceNote()), 0.6, 0.6, 0.6, true)
        end
    end
end

local function BuildShop(f)
    local sf = U.Scroll(f)
    sf:SetPoint("TOPLEFT", 0, -30)
    sf:SetPoint("BOTTOMRIGHT", -22, SHOP_FOOT_H + 4)
    -- The totals, fixed under the list rather than at the end of it: what is still to buy in large
    -- type, what the whole route takes and what is already in the bags under it, then spent vs plan.
    local foot = CreateFrame("Frame", nil, f)
    foot:SetPoint("BOTTOMLEFT", 0, 0)
    foot:SetPoint("BOTTOMRIGHT", 0, 0)
    foot:SetHeight(SHOP_FOOT_H)
    foot:EnableMouse(true)
    -- the totals: a banner card with a gold edge all round, the bill at the bottom of the list
    U.Box(foot, U.T.banner, U.T.goldTop, 1)
    foot.line = foot:CreateTexture(nil, "BORDER")
    foot.line:SetPoint("TOPLEFT", 1, -1)
    foot.line:SetPoint("TOPRIGHT", -1, -1)
    foot.line:SetHeight(1)
    U.Color(foot.line, U.T.line)
    foot.label = U.Text(foot, "GameFontNormal", "LEFT")
    foot.label:SetPoint("TOPLEFT", 8, -8)
    foot.label:SetText("Still to buy")
    foot.value = U.Text(foot, "GameFontHighlightLarge", "RIGHT")
    foot.value:SetPoint("TOPRIGHT", -8, -6)
    foot.sub = U.Text(foot, "GameFontHighlightSmall", "LEFT")
    foot.sub:SetPoint("TOPLEFT", foot.label, "BOTTOMLEFT", 0, -5)
    foot.sub:SetPoint("RIGHT", -8, 0)
    foot.spent = U.Text(foot, "GameFontHighlightSmall", "LEFT")
    foot.spent:SetPoint("TOPLEFT", foot.sub, "BOTTOMLEFT", 0, -3)
    foot.spent:SetPoint("RIGHT", -8, 0)
    foot:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        self.tip(GameTooltip)
        GameTooltip:Show()
    end)
    foot:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.foot = foot
    f.sf, f.c = sf, sf.child
    f.rows, f.heads = {}, {}
    f.buy = U.Button(f, "Buy from this merchant", 170, 22)
    f.buy:SetPoint("TOPLEFT", 0, -2)
    f.buy:SetScript("OnClick", function(self) SW.Prices.ConfirmBuy(self.list) end)
    f.buy:SetScript("OnEnter", function(self) SW.Prices.BuyTooltip(self, self.list) end)
    f.buy:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.hint = U.Text(f, "GameFontHighlightSmall", "LEFT", true)
    f.hint:SetPoint("TOPLEFT", 2, -6)
    f.hint:SetPoint("RIGHT", -112, 0)
    -- Buy for the next tier, or the whole route. A tier at a time keeps a lucky or unlucky run from
    -- turning into materials bought for the tier after; the counts are shared out once either way.
    f.scope = U.Segmented(f, {
        { value = "tier", label = "This tier", tooltip = "Only the next skill tier's materials: buy, craft "
            .. "through it, then come back for the next. Luck in one tier never turns into materials "
            .. "bought for the next. To Auctionator sends this tier only." },
        { value = "route", label = "Whole route", tooltip = "Everything the rest of the route needs, in one "
            .. "trip to the auction house." },
    }, 150, function(v)
        SW.Settings().buyTier = (v == "tier")
        SW.RefreshWindow()
    end)
    f.scope:SetPoint("TOPLEFT", 0, -3)
    -- the whole list as an Auctionator shopping list, with the amounts still to buy
    f.ah = U.Button(f, "To Auctionator", 104, 22)
    f.ah:SetPoint("TOPRIGHT", -2, -2)
    f.ah:SetScript("OnClick", function() SW.Prices.ExportToAuctionator(win.prof) end)
    f.ah:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Make an Auctionator shopping list", 1, 0.82, 0.3)
        GameTooltip:AddLine(("Everything on this list that you still have to buy, with the amounts, as "
            .. "\"Project Income: %s\" in Auctionator. At the auction house, open Auctionator's Shopping "
            .. "tab and search it in one go. Vendor materials are left out - buy those at a merchant "
            .. "with the button on the left."):format(SW.ProfName(win.prof)), 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    f.ah:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function RefreshShop(f)
    local prof = win.prof
    local c = f.c
    c:SetWidth(f.sf:GetWidth())
    HidePool(f.rows, 1)
    for _, h in ipairs(f.heads) do h:Hide(); h.line:Hide() end
    local groups = Plan.BuyGroups(prof)
    local y, n, nh = -2, 0, 0
    local buyList = {}
    -- the columns' header, over each row's have / need and what is still to buy
    if not f.colHead then f.colHead = U.Text(c, "GameFontDisableSmall", "RIGHT") end
    f.colHead:ClearAllPoints()
    f.colHead:SetPoint("TOPRIGHT", c, "TOPRIGHT", -4, y)
    f.colHead:SetShown(#groups > 0)
    f.colHead:SetText("have / need    to buy")
    if #groups > 0 then y = y - 14 end
    for _, g in ipairs(groups) do
        nh = nh + 1
        local h = f.heads[nh]
        if not h then h = U.Heading(c, ""); f.heads[nh] = h end
        -- what this tier still costs you, not what its materials are worth: the bill, not the plan
        h:SetText(("%s |cff8a8a8a(to %d)|r  %s"):format(g.tier.name, g.tier.cap,
            Cost(g.toBuy or g.cost, (g.unpriced or 0) > 0)))
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", c, "TOPLEFT", 2, y - 6)
        h:Show(); h.line:Show()
        y = y - 26
        -- dearest first, and the ones we cannot price last: they still have to be bought.
        table.sort(g.order, function(a, b)
            local av, bv = a.unit and a.need * a.unit or -1, b.unit and b.need * b.unit or -1
            if av ~= bv then return av > bv end
            return a.need > b.need
        end)
        for _, e in ipairs(g.order) do
            n = n + 1
            local r = LineRow(c, f.rows, n)
            r.icon:SetTexture(U.ItemIcon(e.id))
            -- Everything you own, not capped at the need: 8 in the bags used to read "4/4". And a material
            -- that has to come out of the bank says so, so nobody buys what is already theirs.
            -- where you already have some is listed under the line (WHERE IT IS, below)
            -- the list Plan.Shopping's count already asked for (it was asked again here, per row)
            local elsewhere = e.elsewhere or NO_ONE
            r.text:SetText(ItemText(e.id))
            local col = e.have >= e.need and "|cff40bf40" or "|cffffffff"
            -- the price of what is still to buy, not of the whole need
            local price = e.short <= 0 and "|cff40bf40owned|r"
                or (e.unit and Cost(e.short * e.unit, false) or "|cff8a8a8ano price|r")
            r.right:SetText(("%s%d|r/%d  %s"):format(col, e.have, e.need, price))
            r.tipItem, r.tipSpell = e.id, nil
            r.tipExtra = function(tt)
                tt:AddLine(" ")
                tt:AddDoubleLine("Have / need", ("%d / %d"):format(e.have, e.need), 1, 0.82, 0.3, 1, 1, 1)
                if (e.bank or 0) > 0 then
                    tt:AddLine(("%d of these are in your bank: take them out before you buy any."):format(e.bank),
                        0.44, 0.66, 1, true)
                end
                if #elsewhere > 0 then
                    tt:AddLine(" ")
                    tt:AddLine("On your other characters", 0.78, 0.64, 1)
                    for _, a in ipairs(elsewhere) do
                        tt:AddDoubleLine("  " .. a.name, a.bank > 0
                            and ("%d in bags, %d in bank"):format(a.bags, a.bank) or ("%d in bags"):format(a.bags),
                            0.85, 0.85, 0.85, 1, 1, 1)
                    end
                    if (e.alts or 0) > 0 then
                        tt:AddLine(("%d of the need are counted from them: mail them over before you buy any.")
                            :format(e.alts), 0.78, 0.64, 1, true)
                    end
                    tt:AddLine("As of each character's last login.", 0.6, 0.6, 0.6, true)
                end
                if e.short > 0 then
                    tt:AddDoubleLine("Still to buy", tostring(e.short), 1, 0.82, 0.3, 1, 1, 1)
                end
                local src = ({ ah = "auction house", vendor = "vendor", craft = "made from its own materials",
                    unknown = "no price yet - scan the auction house" })[e.priceSource] or e.priceSource
                tt:AddDoubleLine("Price each", e.unit and SW.MoneyShort(e.unit) or "|cff8a8a8ano price|r",
                    0.7, 0.7, 0.7, 1, 1, 1)
                tt:AddLine("Source: " .. src, 0.6, 0.6, 0.6)
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y)
            r:SetPoint("RIGHT", c, "RIGHT", -2, 0)
            r:Show()
            y = y - 21
            -- WHERE IT IS: a bullet under the material for each place you already have some - your bank,
            -- then each other character's bags and bank (SW.Stock) - so it is fetched or mailed, not bought
            local bullets = {}
            if (e.bank or 0) > 0 then bullets[#bullets + 1] = { "Take from your bank", e.bank, "|cff6fa8ff" } end
            for _, a in ipairs(elsewhere) do
                if a.bags > 0 then bullets[#bullets + 1] = { ("Send from %s"):format(a.name), a.bags, "|cffc8a2ff" } end
                if a.bank > 0 then
                    bullets[#bullets + 1] = { ("Send from %s's bank"):format(a.name), a.bank, "|cffc8a2ff" }
                end
            end
            for _, b in ipairs(bullets) do
                n = n + 1
                local br = LineRow(c, f.rows, n)
                br.icon:SetTexture(nil)
                br.text:SetText(("%s\226\128\162 %s|r"):format(b[3], b[1]))
                br.right:SetText(("%s\195\151 %d|r"):format(b[3], b[2]))
                br.tipItem, br.tipSpell, br.tipExtra = e.id, nil, r.tipExtra
                br:ClearAllPoints()
                br:SetPoint("TOPLEFT", c, "TOPLEFT", 6, y + 3)
                br:SetPoint("RIGHT", c, "RIGHT", -2, 0)
                br:Show()
                y = y - 17
            end
            if e.short > 0 then SW.Prices.AddToBuy(buyList, e.id, e.short, e.unit) end
        end
    end
    f.ah:SetShown(SW.Prices.CanExportToAuctionator() and #groups > 0)
    if #buyList > 0 then
        f.buy.list = buyList
        -- short, and never wider than the room left of To Auctionator: the long label ("Buy 1 item type
        -- from this merchant") ran under that button in the shopping panel. The tooltip lists the items.
        f.buy:SetText(("Buy %d from vendor"):format(#buyList))
        local fw = f:GetWidth() or 0
        local room = fw > 50 and (fw - (f.ah:IsShown() and (f.ah:GetWidth() + 8) or 0) - 2) or math.huge
        f.buy:SetWidth(math.max(80, math.min(f.buy:GetFontString():GetStringWidth() + 30, room)))
        f.buy:Show()
        f.hint:Hide()
        f.scope:Hide()
    else
        f.buy:Hide()
        f.hint:Hide()
        -- where the "everything still needed" line was: what this list is for, the next tier or all
        f.scope:Select(SW.Settings().buyTier and "tier" or "route")
        f.scope:Show()
    end
    c:SetHeight(-y + 12)
    DrawShopFoot(f, prof, #groups)
end

-- ---------------------------------------------------------------------------
-- Window
-- ---------------------------------------------------------------------------
function SW.DefaultProf()
    local open = SW.Prof.OpenLine()
    if open and SW.PROFESSIONS[open] then return open end
    local last = SW.CharDB().lastProf
    if last and SW.PROFESSIONS[last] then return last end
    return SW.Prof.Mine()[1] or SW.Prof.All()[1]
end

-- ---------------------------------------------------------------------------
-- Minimal: just the step, its materials and the Craft button
-- ---------------------------------------------------------------------------
local MINI_W = 260
local MINI_PAD = 4    -- inside the mini frame, which is already inset from the window edge

local function BuildMini()
    local m = CreateFrame("Frame", nil, win)
    m:SetPoint("TOPLEFT", 14, -28 - TOP - 4)   -- under the badge on the corner
    m:SetPoint("BOTTOMRIGHT", -14, 12)
    m.icon = U.IconButton(m, 32)
    m.icon:SetPoint("TOPLEFT", MINI_PAD, -2)
    m.title = U.Text(m, "GameFontNormal", "LEFT", true)
    m.title:SetPoint("TOPLEFT", m.icon, "TOPRIGHT", 8, 0)
    m.title:SetPoint("RIGHT", m, "RIGHT", -MINI_PAD, 0)
    m.sub = U.Text(m, "GameFontHighlightSmall", "LEFT", true)
    m.sub:SetPoint("TOPLEFT", m.title, "BOTTOMLEFT", 0, -3)
    m.sub:SetPoint("RIGHT", m, "RIGHT", -MINI_PAD, 0)
    m.mats = {}
    m.slot = U.IconButton(m, 30)
    m.slot.bg = m.slot:CreateTexture(nil, "BACKGROUND")
    m.slot.bg:SetAllPoints()
    m.slot.bg:SetTexture("Interface\\PaperDoll\\UI-Backpack-EmptySlot")
    m.slot.plus = m.slot:CreateFontString(nil, "OVERLAY", "GameFontGreenLarge")
    m.slot.plus:SetPoint("BOTTOMRIGHT", -1, 0)
    m.slot.plus:SetText("+")
    m.slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    m.slot:SetScript("OnClick", TargetSlotClick)
    m.slot:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.link then GameTooltip:SetHyperlink(self.link) else GameTooltip:AddLine("Select Item to Enchant", 1, 0.82, 0.3) end
        GameTooltip:AddLine("Click: choose.  Right-click: no target.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    m.craft = U.Button(m, "Craft", MINI_W - 28 - 2 * MINI_PAD, 24)
    m.craft:SetScript("OnClick", CraftClick)
    m.open = OpenButton(m, MINI_W - 28 - 2 * MINI_PAD)
    m.note = U.Text(m, "GameFontHighlightSmall", "LEFT", true)
    win.mini = m
    m:Hide()
end

local function RefreshMini()
    local m = win.mini
    local prof = win.prof
    for _, c in ipairs(m.mats) do c:Hide() end
    m.slot:Hide(); m.craft:Hide(); m.note:Hide(); m.open:Hide()
    local cur = Plan.Current(prof)
    local h
    if not cur or cur.done then
        m.icon:Set(nil, nil)
        m.icon.tex:SetTexture(SW.ProfIcon(prof))
        m.title:SetText(SW.ProfName(prof))
        m.sub:SetText(cur and cur.route and cur.route.gapAt and ("No trainer recipe past %d"):format(cur.route.gapAt)
            or (Plan.Solving(prof) and "Working out your route..." or "Nothing to do"))
        h = 70
    else
        local s, tool = cur.step, cur.tool
        if tool then
            m.icon:Set(tool.item, tool.spell)
            m.title:SetText("|cffffd100First:|r " .. ItemText(tool.item))
            m.sub:SetText((tool.buy and "Buy" or "Make") .. " one")
        else
            m.icon:Set(s.item, s.spell, StepTooltip(s))
            m.title:SetText(U.Colored(cur.color, U.RecipeName(s.spell)))
            m.sub:SetText(cur.forRoute and ("%d to go  |cff8a8a8afor the next steps|r"):format(cur.left)
                or ("%d to go  |cff8a8a8a%d > %d|r%s%s"):format(cur.left, cur.rank, s.to,
                ChanceNote(s, cur.rank, "  |cffffffff%s|r"), cur.known and "" or "  |cffff8040not learned|r"))
        end
        -- materials under the (wrapping) title, the enchant target at the right; rows of icons as needed
        local top = -math.max(38, m.title:GetStringHeight() + m.sub:GetStringHeight() + 12)
        local isEnchantHere = not tool and SW.Enchant.IsEnchant(s) and cur.known and SW.Prof.IsOpen(prof)
        local room = MINI_W - 28 - 2 * MINI_PAD - (isEnchantHere and 40 or 0)
        local perRow = math.max(1, math.floor(room / 44))
        for i, mat in ipairs(cur.mats) do
            local cell = m.mats[i]
            if not cell then
                cell = U.IconButton(m, 28)
                cell.count = U.Text(cell, "GameFontHighlightSmall", "CENTER")
                cell.count:SetPoint("TOP", cell, "BOTTOM", 0, -1)
                m.mats[i] = cell
            end
            cell:Set(mat.id, nil)
            cell.count:SetText(("%s%d|r/%d"):format(mat.have >= mat.need and "|cff40bf40" or "|cffff6060", mat.have, mat.need))
            cell:ClearAllPoints()
            local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
            cell:SetPoint("TOPLEFT", m, "TOPLEFT", MINI_PAD + col * 44, top - row * 46)
            cell:Show()
        end
        local matRows = math.max(1, math.ceil(#cur.mats / perRow))
        local isEnchant = not tool and SW.Enchant.IsEnchant(s)
        if isEnchant and cur.known and SW.Prof.IsOpen(prof) then
            local target, targets = SW.Enchant.Target(s.spell)
            if targets and #targets > 0 then
                m.slot.spell = s.spell
                m.slot.link = target and target.link
                m.slot.tex:SetTexture(target and U.ItemIcon(target.id) or nil)
                m.slot.tex:SetShown(target ~= nil)
                m.slot.plus:SetShown(target == nil)
                m.slot:ClearAllPoints()
                m.slot:SetPoint("TOPRIGHT", m, "TOPRIGHT", -MINI_PAD, top)
                m.slot:Show()
            end
        end
        h = -top + matRows * 46
        if cur.known and SW.Prof.IsOpen(prof) and not (tool and tool.buy)
            and SetupCraftButton(m.craft, cur, prof) then
            m.craft:ClearAllPoints()
            m.craft:SetPoint("TOPLEFT", m, "TOPLEFT", MINI_PAD, -h - 4)
            m.craft:Show()
            h = h + 32
        elseif not SW.Prof.IsOpen(prof) and cur.known and not (tool and tool.buy) then
            SetupOpenButton(m.open, prof, cur, true)
            m.open:ClearAllPoints()
            m.open:SetPoint("TOPLEFT", m, "TOPLEFT", MINI_PAD, -h - 4)
            m.open:Show()
            h = h + 32
        end
    end
    win:SetSize(MINI_W, h + 44 + TOP + 4)
end

local function ApplyMode()
    local minimal = SW.Settings().minimal
    if minimal and not win.mini then BuildMini() end
    win.band:SetHeight((minimal and BAND_MINI_H or BAND_H) - 3)
    for _, w in ipairs(win.fullOnly) do w:SetShown(not minimal) end
    if minimal then win.priceNote:Hide() end        -- shown again by UpdatePriceNote, if it has something to say
    if win.mini then win.mini:SetShown(minimal and true or false) end
    win.sizeBtn:SetText(minimal and "+" or "-")
    -- shopping panel beside the route
    local split = SplitShop() and not minimal
    if win.shopSide then win.shopSide:SetShown(split) end
    if win.shopTitle then win.shopTitle:SetShown(split) end
    if win.shopTab then win.shopTab:SetShown(not minimal and not SplitShop()) end
    if win.splitBtn then win.splitBtn:SetText(SplitShop() and "<" or ">") end
    -- tab row: hidden tabs leave no gap, and the tabs tighten up in the narrow window
    local prevTab
    local SHORT = { shop = "Shop", trainers = "Train" }
    for _, b in ipairs(win.tabs.buttons) do
        if not b.longLabel then b.longLabel = b.Text:GetText() end
        b.Text:SetText((not SplitShop() and SHORT[b.value]) or b.longLabel)
        if b:IsShown() then
            b:SetWidth(b.Text:GetStringWidth() + (SplitShop() and 28 or 14))
            b:ClearAllPoints()
            if prevTab then b:SetPoint("TOPLEFT", prevTab, "TOPRIGHT", 3, 0)
            else b:SetPoint("TOPLEFT", win, "TOPLEFT", 26, -58 - DOWN) end
            prevTab = b
        end
    end
    -- target box: right end of the tab row when wide, beside the luck buttons when narrow - where the
    -- row has no room for the word "Luck" as well (the buttons' tooltips say what they are)
    if win.targetBox then
        win.targetBox:ClearAllPoints()
        if SplitShop() then
            win.targetBox:SetPoint("TOPRIGHT", win, "TOPRIGHT", -22, -64 - DOWN)
            win.targetLabel:SetText("Target skill")
            win.luckLabel:SetText("Luck")
            win.profText:SetWidth(168)
        else
            win.targetBox:SetPoint("RIGHT", win.luck, "LEFT", -6, 0)
            win.targetLabel:SetText("To")
            win.luckLabel:SetText("")
            win.profText:SetWidth(118)
        end
    end
    -- Limits for the size grip. The minimal window sizes itself to its content and is narrower than
    -- the full one may go, so it gets limits loose enough never to stand in its way. The shopping
    -- panel's width is fixed, so the full window's limits move with it.
    local extra = SplitShop() and SHOP_W or 0
    local minW, minH, maxW, maxH = MIN_W + extra, MIN_H, MAX_W + extra, MAX_H
    if minimal then minW, minH, maxW, maxH = 100, 100, 2000, 2000 end
    if win.SetResizeBounds then
        win:SetResizeBounds(minW, minH, maxW, maxH)
    elseif win.SetMinResize then
        win:SetMinResize(minW, minH)
        win:SetMaxResize(maxW, maxH)
    end
    if not minimal then win:SetSize(FullW(), H) end
end

function SW.SetMinimal(on)
    SW.Settings().minimal = on and true or false
    if win then
        ApplyMode()
        SW.RefreshWindow()
    end
end

-- ---------------------------------------------------------------------------
-- No crafting profession yet (gathering-only counts as none): "choose a profession" instead of an empty
-- planner (UI/Dashboard.lua).
-- Not when the guide opened with a profession window, for a particular profession or tab, or after a
-- card was clicked to preview a route; closing the guide brings it back.
-- ---------------------------------------------------------------------------
local function FirstPrimary()
    for _, id in ipairs(SW.Prof.Mine()) do
        if id ~= 185 and id ~= 129 then return id end
    end
    return SW.DefaultProf()
end

-- Shows or hides the dashboard; true while it is showing.
local function UpdateDashboard()
    if not (SW.Dashboard and SW.Prof.NoCrafting() and not win.attached and not win.dashSkip) then
        if win.dash and win.dash:IsShown() then
            win.dash:Hide()
            win.sizeBtn:Show()
            -- just learned one: plan that, not the last preview
            if not SW.Prof.NoCrafting() then
                win.prof = FirstPrimary()
                SW.CharDB().lastProf = win.prof
            end
        end
        return false
    end
    if not win.dash then
        win.dash = CreateFrame("Frame", nil, win)
        win.dash:SetPoint("TOPLEFT", 16, -30 - TOP)
        win.dash:SetPoint("BOTTOMRIGHT", -12, 12)
        SW.Dashboard.Build(win.dash, function(id)
            win.dashSkip = true
            win.prof = id
            SW.CharDB().lastProf = id
            SW.RefreshWindow()
        end)
    end
    for _, w in ipairs(win.fullOnly) do w:Hide() end
    if win.mini then win.mini:Hide() end
    win.sizeBtn:Hide()
    win:SetSize(W, H)
    win.dash:Show()
    SW.Dashboard.Refresh(win.dash)
    return true
end

-- The strip that says there are no auction prices yet; the body moves down under it.
local function UpdatePriceNote()
    local note, status = win.priceNote, SW.Prices.Status()
    local text
    if SW.dataLost then
        -- worth saying before anything about prices: it explains every empty number on the page
        text = "|cffffd100Your saved Project Income data didn't load|r - prices, trainer skills and the recipe "
            .. "you were following all start empty this session. That is a WoW: Forever bug, not something "
            .. "you did. Project Income learns it again as you play."
    end
    -- Priced as far as the route goes: past pricedTo a step needs a material with no price, used only
    -- because nothing priced gives skill there (Solver, A RECIPE WE CANNOT PRICE).
    local route = win.prof and Plan.RouteIfReady(win.prof)
    local pricedTo = route and route.pricedTo
    if not text and route and pricedTo and pricedTo > route.from and pricedTo < route.to then
        text = ("|cffffd100Priced to %d.|r From there a step needs materials nobody had for sale at the "
            .. "last scan, so its gold is not counted."):format(pricedTo)
    end
    if not text then
    if win.view ~= "settings" and (status == "none" or status == "stale") then
        local atAH = SW.Prices.CanScan()
        if status == "stale" then
            text = ("|cffffd100Auction prices are out of date|r (scanned %s), so the gold numbers may be wrong. %s")
                :format(SW.Prices.Ago(SW.DB().ahScanned), atAH and "Press |cffffd100Scan prices|r below."
                    or "Scan again at the auction house.")
        else
            text = "|cffffd100No auction prices yet|r - so this is the |cffffd100shortest route|r: the fewest "
                .. "crafts, whatever the materials cost. Vendor prices are used where we know them, and "
                .. "nothing else is guessed. "
                .. (atAH and "Press |cffffd100Scan prices|r below to plan for gold instead."
                    or "Scan at the auction house (or install Auctionator or TSM) to plan for gold.")
        end
    end
    end
    -- Where the body starts is part of this decision, so it is made on every refresh, whoever else
    -- may have touched the strip. Re-measuring the wrapped text is the expensive half, and only that
    -- is skipped when the words have not changed.
    local changed = text ~= note.shownText
    note.shownText = text
    win.body:ClearAllPoints()
    win.body:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", W - 10, 34)   -- was -10 from the right
    if text then
        if changed then
            note.text:SetText(text)
            -- WIDTH FIRST, THEN MEASURE. A FontString reports its UNWRAPPED height until something
            -- has told it how wide it is, so this used to draw the strip one line tall, then
            -- measure again a frame later and grow it - and the whole panel below jumped down.
            -- That is what read as "it loads and then shows properly". The card's own place()
            -- helper has done it in this order for months; this never learned.
            note.text:SetWidth(win:GetWidth() - 40)
            note:SetHeight(math.ceil(note.text:GetStringHeight()) + 10)
        end
        note:Show()
        win.body:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -6)
    else
        note:Hide()
        win.body:SetPoint("TOPLEFT", 12, -90 - DOWN)
    end
end

-- WHY A REDRAW WAS ASKED FOR, AND HOW OFTEN ONE RUNS.
-- Every request used to restart a 0.1 s timer and then redraw everything. One craft drew the whole
-- window four or five times (the cast, two bag updates, the skill-up, the scan after it); requests
-- closer together than 0.1 s drew nothing until they stopped, so nothing reflowed while the corner
-- was dragged; and a looted item rebuilt the Trainers tab exactly as a learned recipe does.
-- Now the first request draws on the next frame, more are folded into one draw at most every
-- MIN_GAP, and nothing is scheduled while the guide is hidden (showing it asks again).
-- A request can name its cause, and a page that shows nothing of that cause is left as it stands;
-- the header, the price strip and the footer are drawn every time, the shopping panel for
-- everything but "scan". No cause - and every direct Refresh(): a click, a tab - means everything.
--   plan, rank, recipes, prices, names, trainer, merchant: as they read
--   bags        something entered or left the bags (the counts follow them)
--   settled     the bags have been quiet for 3 s (Plan: tools owned, the order of the alternatives)
--   made        a craft was counted
--   tradeskill  the profession window's list changed
--   ah          the auction house opened or closed
--   scan        a price scan began or ended: the footer and the strip only (new prices are "prices")
--   quest       a quest was handed in (a special trainer's quests are read live)
local MIN_GAP = 0.25
local CHROME = { scan = true }
local SKIPS = {
    -- what to learn and where: skill, known recipes, trainer facts - nothing that is in the bags
    trainers = { bags = true, settled = true, made = true, tradeskill = true, merchant = true, ah = true },
    -- cooldowns and prices; the Philosopher's Stone row is the one thing here that is in the bags,
    -- and "settled" covers it
    income = { bags = true, made = true, tradeskill = true, merchant = true, trainer = true, ah = true },
    settings = { bags = true, settled = true, made = true, tradeskill = true, merchant = true,
                 trainer = true, names = true, ah = true, quest = true },
}
local pending, pendingAll = {}, false    -- causes asked for since the last draw; pendingAll: anything
local lastDraw = 0                       -- GetTime() at the last draw
local drawTimer, drawDue                 -- the one queued draw, and when it is due
local drawnName                          -- the profession's name as the last draw wrote it

-- Does this page (a view id, or "shop" for the panel beside the route) show any of what was asked for?
local function Follows(id, asked)
    if not asked or pendingAll then return true end
    local skip = SKIPS[id]
    for cause in pairs(pending) do
        if not CHROME[cause] and not (skip and skip[cause]) then return true end
    end
    return false
end

local function Draw(drawPage, drawShop)
    -- the drawing follows whatever the guide is about, including a profession it cannot plan
    SW.SetCardArt(win.noGuideFor or win.prof)
    if UpdateDashboard() then return end
    ApplyMode()
    if SW.Settings().minimal then
        RefreshMini()
        return
    end
    local prof = win.prof
    local cp = SW.CharProf(prof)
    win.profIcon:SetTexture(SW.ProfIcon(prof))
    if SW.From(prof) then
        -- planning for an alt: say so where the skill would be, so the route is never read as yours
        win.profText:SetText(("%s |cff6fa8fffrom %d|r"):format(SW.ProfName(prof), SW.From(prof)))
    elseif cp.has then
        win.profText:SetText(("%s |cffffffff%d|r|cff8a8a8a/%d|r"):format(SW.ProfName(prof), cp.rank or 0, cp.max or 0))
    else
        win.profText:SetText(("%s  |cff8a8a8a(preview)|r"):format(SW.ProfName(prof)))
    end
    -- target box shows this profession's target (or the max)
    if win.targetBox and not win.targetBox:HasFocus() then
        win.targetBox:SetText(prof and tostring(SW.Target(prof)) or "")
    end
    win.luck:Select(SW.Solver.Luck())
    UpdatePriceNote()
    local v = views[win.view]
    if drawPage and v and v.frame then v.refresh(v.frame) end
    -- the shopping panel beside the route
    if drawShop and win.shopSide and win.shopSide:IsShown() then RefreshShop(win.shopSide.view) end
    -- Footer: where prices come from, and the scan button at the auction house.
    local src = SW.Prices.SourceText()
    win.status:SetText(src and ("|cff8a8a8aPrices:|r " .. src)
        or "|cff8a8a8aPrices: vendors only - nothing else is priced until you scan|r")
    win.scan:SetShown(SW.Prices.CanScan() and true or false)
    win.status:SetPoint("RIGHT", win.scan:IsShown() and win.scan or win, win.scan:IsShown() and "LEFT" or "RIGHT", win.scan:IsShown() and -8 or -18, 0)
    win.scan:SetEnabled(not SW.Prices.Scanning())
    win.scan:SetText(SW.Prices.Scanning() and "Scanning..." or "Scan prices")
end

-- `asked`: the queued draw, which answers only the causes named since the last one (above). Anything
-- else - a click, a tab, a request with no cause - draws everything.
local function Refresh(asked)
    if not win or not win:IsShown() then return end
    local drawPage, drawShop = Follows(win.view, asked), Follows("shop", asked)
    wipe(pending)
    pendingAll, lastDraw = false, GetTime()
    drawnName = SW.ProfName(win.prof)
    Plan.Drawing(true)        -- the bags are counted once for this draw (Plan.lua, ONE COUNT PER REDRAW)
    Draw(drawPage, drawShop)
    Plan.Drawing(false)
end

-- the profession the guide is showing, for /pi target
function SW.WindowProf()
    return win and win.prof
end

local function Flush()
    drawTimer, drawDue = nil, nil
    if pendingAll or next(pending) then Refresh(true) end      -- nothing left: a click drew it meanwhile
end

--- Ask for a redraw. `cause`: one of the names above; nil means anything may have changed.
--- `wait`: seconds this request can wait for another to come along and be drawn with it.
function SW.RefreshWindow(cause, wait)
    if type(cause) == "string" then pending[cause] = true else pendingAll = true end
    if not (win and win:IsShown()) then return end             -- nothing to draw on; OnShow asks again
    local now = GetTime()
    -- a corner being dragged reflows more often than a stream of events needs to be drawn
    local due = math.max(now + (type(wait) == "number" and wait or 0),
        lastDraw + (win.sizing and 0.1 or MIN_GAP))
    if drawTimer then
        if drawDue <= due then return end                      -- the queued draw comes soon enough
        drawTimer:Cancel()
    end
    drawDue = due
    drawTimer = C_Timer.NewTimer(math.max(0, due - now), Flush)
end

local function SelectView(id)
    id = VIEW_ALIAS[id] or id
    -- the lib hosts the settings: the tab is gone, so asking for it opens the YippYapp window
    if id == "settings" and HOSTED_SETTINGS then
        SW.LIB.OpenAddonSettings("ProjectIncome")
        id = win.view or DEFAULT_VIEW
    end
    -- the shopping list is already on screen beside the route
    if id == "shop" and SplitShop() and not SW.Settings().minimal then id = "route" end
    win.view = id
    for vid, v in pairs(views) do
        if vid == id then
            if not v.frame then
                v.frame = CreateFrame("Frame", nil, win.body)
                -- inside the frame, not on it. The panel's lines and corners are drawn on the
                -- body's own bounds, so the content has to stand off them - including the
                -- scrollbar, whose arrows were sitting on the top and bottom edges.
                v.frame:SetPoint("TOPLEFT", 10, -10)
                v.frame:SetPoint("BOTTOMRIGHT", -10, 10)
                v.build(v.frame)
            end
            v.frame:Show()
        elseif v.frame then
            v.frame:Hide()
        end
    end
    win.tabs:Select(id)
    Refresh()
end
SelectViewRef = SelectView

-- turn the shopping panel beside the route on or off (also /pi split)
function SW.SetSplitShop(on)
    SW.Settings().splitShop = on and true or false
    if not win then return end
    ApplyMode()
    if win.attached then SW.Anchor() end
    SelectView((on and win.view == "shop") and "route" or (win.view or "route"))
end

-- How far past its right edge the profession window reaches: Forever hangs its tabs off the right side.
local function HostOverhang(host)
    local edge = host:GetRight()
    if not edge then return 0 end
    local far = edge
    local function scan(frame, depth)
        for _, child in ipairs({ frame:GetChildren() }) do
            if child:IsShown() then
                local r = child:GetRight()
                -- only small things hanging off the edge count, not a detached panel
                if r and r > far and r - edge < 80 and (child:GetWidth() or 0) < 200 then far = r end
                if depth < 2 then scan(child, depth + 1) end
            end
        end
    end
    scan(host, 0)
    return math.max(0, far - edge)
end

-- WE ARE NOT THE ONLY ADDON ATTACHED TO THIS WINDOW. Profession Master, TradeSkillMaster, a skin
-- that moves ProfessionsFrame - any of them can already be sitting where we want to be, and a guide
-- printed over someone else's panel is worse than a guide the player has to move once.
--
-- The first attempt at this asked "is any shown frame in this rectangle", walking UIParent's
-- children. It does not work, and the way it failed is the lesson: Blizzard's own containers -
-- BottomManagedFrameContainer, the tooltip frames, the Edit Mode dialogs - are shown frames with
-- real coordinates, so nearly every spot reads as occupied. The guide then found both sides taken,
-- stopped attaching and appeared halfway across the screen. A test cannot catch that, because the
-- harness has no Blizzard UI in it.
--
-- So the question is narrower and answerable: is something ANCHORED TO THIS WINDOW already there.
-- An addon that puts a panel beside the profession window anchors it to the profession window;
-- that is what "another addon changed this window" looks like from the outside. A frame that
-- merely happens to be on screen is not our business and never was.
--
-- Everything here is wrapped, because reading a frame can raise. In Forever some frames are
-- forbidden to addon code and even IsShown() on one throws - which it did, from this function.
local hostBtn          -- our own button on the profession window: never something to dodge
local function Try(fn, a, b)
    local ok, v1, v2, v3, v4 = pcall(fn, a, b)
    if ok then return v1, v2, v3, v4 end
end

local function Rect(f)
    if not f then return end
    if Try(f.IsForbidden, f) then return end
    if not f.GetRight then return end
    local l, r = Try(f.GetLeft, f), Try(f.GetRight, f)
    local b, t = Try(f.GetBottom, f), Try(f.GetTop, f)
    if not (l and r and b and t) then return end
    return l, r, b, t
end

-- Frames that have made themselves part of this window: its own children, and anything at the top
-- level that anchors to it.
local function AttachedFrames(host)
    local out = {}
    local ok, kids = pcall(function() return { host:GetChildren() } end)
    if ok then
        for _, f in ipairs(kids) do out[#out + 1] = f end
    end
    for _, f in ipairs({ UIParent:GetChildren() }) do
        -- A hidden frame is in nobody's way (Occupied drops it too), and most of what hangs under
        -- UIParent is hidden: those are not asked for their anchors at all.
        if Try(f.IsShown, f) then
            for i = 1, (Try(f.GetNumPoints, f) or 0) do
                local _, rel = Try(f.GetPoint, f, i)
                if rel == host then
                    out[#out + 1] = f
                    break
                end
            end
        end
    end
    return out
end

-- `attached`: AttachedFrames(host), when the caller already has it.
local function Occupied(x1, x2, y1, y2, host, attached)
    local hl, hr, hb, ht = Rect(host)
    local hw = (hl and hr) and (hr - hl) or 0
    local hh = (hb and ht) and (ht - hb) or 0
    for _, f in ipairs(attached or AttachedFrames(host)) do
        if f ~= win and f ~= host and f ~= hostBtn and Try(f.IsShown, f) and (Try(f.GetAlpha, f) or 1) > 0.1 then
            local l, r, b, t = Rect(f)
            -- The window's own backdrop and nine-slice fill it edge to edge and mean nothing here.
            -- Size alone does not identify them - an addon's panel beside the window can be just as
            -- big - so what marks them out is that they sit INSIDE the window and cover most of it.
            local inside = l and l >= hl - 2 and r <= hr + 2 and b >= hb - 2 and t <= ht + 2
            local big = inside and hw > 0 and (r - l) > hw * 0.6 and (t - b) > hh * 0.6
            if l and not big and (r - l) > 8 and (t - b) > 8 then
                if l < x2 and r > x1 and b < y2 and t > y1 then return true, f end
            end
        end
    end
    return false
end

-- Put the guide against one side of the host, right first because that is where it has always been
-- and where the player expects it. Returns false when neither side is free.
local function AttachBeside(host)
    local l, r, b, t = Rect(host)
    if not l then
        win:SetPoint("TOPLEFT", host, "TOPRIGHT", HostOverhang(host) + 4, 0)
        return true
    end
    local w, h = win:GetWidth(), win:GetHeight()
    local pad = HostOverhang(host) + 4
    -- Who is attached is looked up once for both sides: it asks every shown frame under UIParent for
    -- its anchors, and used to be asked again for the left side.
    local attached
    -- right, then left. A side that runs off the screen is not a side.
    if r + pad + w <= UIParent:GetWidth() then
        attached = AttachedFrames(host)
        if not Occupied(r + pad, r + pad + w, t - h, t, host, attached) then
            win:SetPoint("TOPLEFT", host, "TOPRIGHT", pad, 0)
            return true
        end
    end
    if l - 4 - w >= 0 and not Occupied(l - 4 - w, l - 4, t - h, t, host, attached or AttachedFrames(host)) then
        win:SetPoint("TOPRIGHT", host, "TOPLEFT", -4, 0)
        return true
    end
    return false
end

-- Anchor: beside the open profession window when attached, else where the player left it.
function SW.Anchor()
    if not win then return end
    win:ClearAllPoints()
    local host = ProfessionsFrame
    if win.attached and SW.Settings().attach and host and host:IsShown() then
        if AttachBeside(host) then
            -- the tabs are laid out a moment after the window shows; measure again then
            if not win.reanchoring then
                win.reanchoring = true
                C_Timer.After(0.1, function()
                    win.reanchoring = false
                    if win.attached and host:IsShown() then
                        win:ClearAllPoints()
                        if not AttachBeside(host) then win.attached = false; SW.Anchor() end
                    end
                end)
            end
            return
        end
        -- both sides are taken. Stop pretending to be attached rather than land on someone's panel.
        win.attached = false
    end
    local pos = SW.DB().pos
    if pos and pos.x then
        win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.x, pos.y)
    else
        win:SetPoint("CENTER", UIParent, "CENTER", 260, 40)
    end
end

local function OpenProfMenu(owner)
    local function pick(id)
        win.prof = id
        SW.CharDB().lastProf = id
        Refresh()
    end
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root)
            root:CreateTitle("Profession")
            if SW.Prof.NoCrafting() then
                root:CreateButton("|cffffd100Choosing a profession|r", function()
                    win.dashSkip = false
                    Refresh()
                end)
            end
            local mine = {}
            for _, id in ipairs(SW.Prof.Mine()) do mine[id] = true end
            for _, id in ipairs(SW.Prof.All()) do
                local cp = SW.CharProf(id)
                local label = mine[id] and ("%s |cff8a8a8a%d|r"):format(SW.ProfName(id), cp.rank or 0)
                    or ("|cff8a8a8a%s (preview)|r"):format(SW.ProfName(id))
                root:CreateRadio(label, function() return win.prof == id end, function() pick(id) end)
            end
        end)
    else
        local all = SW.Prof.All()
        local nextIdx = 1
        for i, id in ipairs(all) do if id == win.prof then nextIdx = i % #all + 1 end end
        pick(all[nextIdx])
    end
end

-- The two things placed by the main panel's width: where it ends and the shopping panel begins.
local function LayoutPanels()
    win.body:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", W - 10, 34)
    win.shopTitle:SetPoint("TOPLEFT", win, "TOPLEFT", W + 6, -70)
end

-- The size grip in the bottom-right corner. Only a drag the player makes changes W and H: the
-- window is also resized by code (minimal mode, the dashboard), and none of that is a choice to keep.
local function BuildSizeGrip()
    local grip = CreateFrame("Button", nil, win)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    win:SetResizable(true)
    local function take()
        W = math.floor(win:GetWidth() - (SplitShop() and SHOP_W or 0) + 0.5)
        H = math.floor(win:GetHeight() + 0.5)
        LayoutPanels()
    end
    win:HookScript("OnSizeChanged", function()
        if not win.sizing then return end
        take()
        SW.RefreshWindow()
    end)
    grip:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" then return end
        win.sizing = true
        win.attached = false          -- a window the player sized is one they placed
        win:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function()
        if not win.sizing then return end
        win:StopMovingOrSizing()
        win.sizing = false
        take()
        SW.DB().size = { w = W, h = H }
        SW.DB().pos = { x = win:GetLeft(), y = win:GetTop() }
        SW.Anchor()
        SW.RefreshWindow()
    end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Drag to resize", 1, 0.82, 0.3)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return grip
end

local function Build()
    if win then return end
    local saved = SW.DB().size
    if type(saved) == "table" and saved.w and saved.h then
        W = math.max(MIN_W, math.min(MAX_W, saved.w))
        H = math.max(MIN_H, math.min(MAX_H, saved.h))
    end
    win = U.Window("ProjectIncomeFrame", UIParent, FullW(), H, "Project Income")   -- was W
    win:SetPoint("CENTER", UIParent, "CENTER", 260, 40)
    -- the badge hangs over the top-left corner: keep it on screen along with the frame
    win:SetClampRectInsets(-18, 0, 38, 0)

    -- The header band behind the title and profession rows, with a soft gold line under it
    win.band = win:CreateTexture(nil, "BACKGROUND", nil, -7)
    win.band:SetPoint("TOPLEFT", 3, -3)
    win.band:SetPoint("TOPRIGHT", -3, -3)
    U.Color(win.band, U.T.panel)
    win.bandLine = win:CreateTexture(nil, "BORDER")
    win.bandLine:SetPoint("TOPLEFT", win.band, "BOTTOMLEFT")
    win.bandLine:SetPoint("TOPRIGHT", win.band, "BOTTOMRIGHT")
    win.bandLine:SetHeight(1)
    U.Color(win.bandLine, U.T.trimSoft)
    win.band:SetHeight(BAND_H - 3)
    -- The treasure-chest badge, over the corner. On its own frame so it draws above the window's
    -- children (a texture on the window itself would sit under them).
    local badge = CreateFrame("Frame", nil, win)
    badge:SetSize(LOGO, LOGO)
    badge:SetPoint("TOPLEFT", -18, 38)
    badge:SetFrameLevel(win:GetFrameLevel() + 20)
    win.logo = badge:CreateTexture(nil, "ARTWORK")
    win.logo:SetAllPoints()
    win.logo:SetTexture(U.MEDIA .. "logo")
    local title = win.NineSlice.Text
    title:ClearAllPoints()
    title:SetPoint("TOPLEFT", win, "TOPLEFT", LOGO - 18 + 8, -11)
    title:SetJustifyH("LEFT")
    -- LibForever's shared window handling: strata, front-to-back order with our other windows, dragging,
    -- the saved position (ProjectIncomeDB.pos) and Escape. Dragging also unhooks the guide from the
    -- profession window.
    SW.LIB.RegisterWindow(win, SW.DB(), "pos")
    win:HookScript("OnDragStop", function(self) self.attached = false end)

    local close = win.ClosePanelButton or win.CloseButton
    if not close then
        close = CreateFrame("Button", nil, win, "UIPanelCloseButtonNoScripts")
        close:SetPoint("TOPRIGHT", 0, 1)
    end
    close:SetScript("OnClick", function() SW.CloseWindow() end)

    -- Profession picker
    local pb = CreateFrame("Button", nil, win)
    pb:SetPoint("TOPLEFT", 18, -30 - TOP)
    pb:SetSize(210, 24)
    win.profIcon = pb:CreateTexture(nil, "ARTWORK")
    win.profIcon:SetSize(22, 22)
    win.profIcon:SetPoint("LEFT", 0, 0)
    win.profIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    win.profText = U.Text(pb, "GameFontNormal")
    win.profText:SetWidth(168)
    win.profText:SetPoint("LEFT", win.profIcon, "RIGHT", 6, 0)
    local arrow = pb:CreateTexture(nil, "ARTWORK")
    arrow:SetAtlas("common-dropdown-a-button")
    arrow:SetSize(18, 18)
    arrow:SetPoint("LEFT", win.profText, "RIGHT", 4, -1)
    local hl = pb:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetAtlas("Options_List_Hover")
    pb:SetScript("OnClick", OpenProfMenu)

    -- Luck, where Cheapest / Fastest was (1.5 left one route): how many crafts the plan counts on yellow
    -- and green recipes (also in Settings and on the route header's right-click). The recipes stay the
    -- same; the counts follow it. 136 wide like the switch it replaced, so the narrow window still fits
    -- the profession, the target box and these on one row (its label gives way there - Layout).
    win.luck = U.Segmented(win, {
        { value = "good", label = "Good", tooltip = "Plan for good luck: less to buy. The whole list lasts in about "
            .. "1 run in 10, so expect to top up." },
        { value = "average", label = "Average", tooltip = "Plan for average luck: the whole list lasts to the end "
            .. "in about half of runs." },
        { value = "bad", label = "Bad", tooltip = "Plan for bad luck: the whole list lasts in about 9 runs in 10, so "
            .. "you buy once and rarely go back for more." },
    }, 136, function(v) SW.SetLuck(v) end)
    win.luck:SetPoint("TOPRIGHT", -18, -31 - TOP)
    win.luckLabel = U.Text(win, "GameFontNormalSmall", "RIGHT")
    win.luckLabel:SetText("Luck")
    win.luckLabel:SetPoint("RIGHT", win.luck, "LEFT", -8, 0)

    HOSTED_SETTINGS = SW.LIB.OpenAddonSettings ~= nil
    local tabItems = VIEW_ORDER
    if HOSTED_SETTINGS then
        tabItems = {}
        for _, item in ipairs(VIEW_ORDER) do
            if item.value ~= "settings" then tabItems[#tabItems + 1] = item end
        end
    end
    win.tabs = U.Tabs(win, tabItems, SelectView)
    -- well in from the panel's left corner, so they belong to the frame rather than starting at
    -- the very edge of it
    win.tabs:SetPoint("TOPLEFT", 26, -58 - DOWN)

    -- [local mod: target skill] Plan and cost the route only up to this skill, like CraftPath.
    -- Enter a skill and press Enter; clear it (or enter the max) for the whole profession.
    win.targetBox = CreateFrame("EditBox", nil, win, "InputBoxTemplate")
    win.targetBox:SetSize(34, 20)
    win.targetBox:SetAutoFocus(false)
    win.targetBox:SetNumeric(true)
    win.targetBox:SetMaxLetters(3)
    win.targetBox:SetJustifyH("CENTER")
    win.targetBox:SetPoint("TOPRIGHT", -22, -64 - DOWN)
    win.targetLabel = U.Text(win, "GameFontNormalSmall", "RIGHT")
    win.targetLabel:SetText(HOSTED_SETTINGS and "Target skill" or "To")
    win.targetLabel:SetPoint("RIGHT", win.targetBox, "LEFT", -8, 0)
    local function showTarget(self)
        local prof = win.prof
        self:SetText(prof and tostring(SW.Target(prof)) or "")
    end
    win.targetBox:SetScript("OnEnterPressed", function(self)
        local prof, n = win.prof, tonumber(self:GetText())
        self:ClearFocus()
        if prof then SW.SetTarget(prof, n) end
        showTarget(self)
        SW.RefreshWindow()
    end)
    win.targetBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() showTarget(self) end)
    win.targetBox:SetScript("OnEditFocusLost", function(self) showTarget(self) end)
    win.targetBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Target skill", 1, 0.82, 0.3)
        GameTooltip:AddLine("The route, the crafts and gold total and the shopping list stop at this skill. "
            .. "Type a skill and press Enter; clear it for the whole profession. Also /pi target 250.",
            0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    win.targetBox:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- the gold line the tabs stand on
    local divider = win:CreateTexture(nil, "ARTWORK")
    U.Color(divider, U.T.trim)
    divider:SetHeight(2)
    divider:SetPoint("TOPLEFT", 4, -91 - DOWN)
    divider:SetPoint("TOPRIGHT", -4, -91 - DOWN)

    win.body = CreateFrame("Frame", nil, win)
    -- The tabs are 33 tall from y = -58, so their baseline is -91 and the panel starts one pixel
    -- under it. Overlapping them into the panel was tried and looks worse: common-insideframe is a
    -- single drawn texture with its own top edge, so a tab on top of it covers part of that line
    -- and leaves a break rather than joining. A nine-slice could open a seam where the tab sits;
    -- one stretched texture cannot.
    win.body:SetPoint("TOPLEFT", 12, -90 - DOWN)
    win.body:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", W - 10, 34)   -- was -10 from the right

    -- The profession window's own panel art, so the guide reads as part of it rather than as
    -- a box parked next to it. Both names come from Blizzard's XML for this build, not from
    -- memory: Profession-Background-Template2 is the illustration behind the crafting page
    -- (Blizzard_ProfessionsFrame.xml) and common-insideframe is the inner panel with the thin
    -- lines and the corner pieces (Blizzard_ProfessionsRecipeSchematicForm.xml).
    --
    -- Checked before use. An atlas that is not in this client fails silently and leaves an
    -- untextured rectangle, which is how the selected mode button ended up invisible.
    local function atlas(tex, name)
        if C_Texture and C_Texture.GetAtlasInfo and not C_Texture.GetAtlasInfo(name) then
            SW.dbg("no atlas %s in this client", name)
            tex:Hide()
            return false
        end
        tex:SetAtlas(name)
        return true
    end

    -- The drawing sits behind everything and is drawn faint: it is a watermark, not a picture,
    -- and the words on top of it have to stay the easiest thing to read. It lives on the WINDOW
    -- rather than on the body, so nothing inside the body can cover it, and changes with the
    -- profession in SetCardArt below.
    win.art = win:CreateTexture(nil, "BORDER", nil, -8)
    win.art:SetPoint("TOPLEFT", win.body, "TOPLEFT", 0, 0)
    win.art:SetPoint("BOTTOMRIGHT", win.body, "BOTTOMRIGHT", 0, 0)
    win.art:SetAlpha(0.22)   -- under the dark theme it is a texture in the leather, not a picture
    win.atlasOK = atlas

    -- THE PANEL. This was InsetFrameTemplate for a while - the client's own nine-slice, whose
    -- corners hold their true size at any window size, where common-insideframe is one texture
    -- stretched to fit. The reason for the trade was that a nine-slice draws its top edge in
    -- pieces, so the selected tab could be made to break the edge and merge into the panel.
    -- That was never built. What the trade actually cost was visible immediately: the template
    -- is Blizzard's plain inset, and the user said so - "den er veldig stygg na. og har ikke de
    -- finere broderingene". Stretched corner art that looks right beats correct corner art that
    -- looks like nothing, so the texture is back until there is a reason to give it up again.
    --
    -- Goblin-gold: both gave way to a dark well with a thin bronze edge. The cards on the page carry
    -- the gold now, and the bronze inset art fought them.
    win.inset = U.Box(win.body, U.T.deep, U.T.line, 1, 0.35)

    -- [local mod: shopping beside the route] the same shopping list as the Shopping tab, in its own
    -- panel to the right of the page. It follows the page down when the price strip pushes it.
    win.shopSide = CreateFrame("Frame", nil, win)
    win.shopSide:SetPoint("TOPLEFT", win.body, "TOPRIGHT", 6, 0)
    win.shopSide:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -10, 34)
    U.Box(win.shopSide, U.T.deep, U.T.line, 1, 0.35)
    win.shopSide.view = CreateFrame("Frame", nil, win.shopSide)
    win.shopSide.view:SetPoint("TOPLEFT", 10, -10)
    win.shopSide.view:SetPoint("BOTTOMRIGHT", -10, 10)
    BuildShop(win.shopSide.view)
    win.shopTitle = U.Text(win, "GameFontNormal")
    win.shopTitle:SetText("Shopping list")
    LayoutPanels()

    -- "No auction prices yet": a strip above the tabs' content while there is nothing to cost a route with
    local note = CreateFrame("Frame", nil, win)
    note:SetPoint("TOPLEFT", 16, -96 - DOWN)
    note:SetPoint("RIGHT", win, "RIGHT", -14, 0)
    U.Box(note, U.T.banner, U.T.trimSoft, 1)
    note.edge = note:CreateTexture(nil, "BORDER")
    note.edge:SetPoint("TOPLEFT")
    note.edge:SetPoint("BOTTOMLEFT")
    note.edge:SetWidth(3)
    U.Color(note.edge, U.T.gold)
    note.text = U.Text(note, "GameFontHighlightSmall", "LEFT", true)
    note.text:SetPoint("TOPLEFT", 8, -5)
    note.text:SetPoint("RIGHT", note, "RIGHT", -6, 0)
    note:Hide()
    win.priceNote = note

    win.scan = U.Button(win, "Scan prices", 100, 22)
    win.scan:SetPoint("BOTTOMRIGHT", -24, 12)     -- clear of the size grip in the corner
    win.scan:SetScript("OnClick", function() SW.Prices.StartScan() end)
    win.status = U.Text(win, "GameFontHighlightSmall")
    win.status:SetPoint("BOTTOMLEFT", 18, 17)
    win.status:SetPoint("RIGHT", win, "RIGHT", -18, 0)
    local statusHit = CreateFrame("Frame", nil, win)
    statusHit:SetPoint("TOPLEFT", win.status, "TOPLEFT", 0, 4)
    statusHit:SetPoint("BOTTOMRIGHT", win.status, "BOTTOMRIGHT", 0, -4)
    statusHit:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Prices", 1, 0.82, 0.3)
        local src = SW.Prices.SourceText()
        GameTooltip:AddLine(src and ("From: " .. src)
            or "No auction prices yet. Vendor prices are used where we know them; nothing else is priced.",
            0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("Open the auction house and press Scan prices, or install Auctionator or TSM.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    statusHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    win.statusHit = statusHit

    -- Settings: the YippYapp window when the lib hosts them, else our own tab
    win.gear = CreateFrame("Button", nil, win)
    win.gear:SetSize(18, 18)
    local gearTex = win.gear:CreateTexture(nil, "ARTWORK")
    gearTex:SetAllPoints()
    gearTex:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    local gearHL = win.gear:CreateTexture(nil, "HIGHLIGHT")
    gearHL:SetAllPoints()
    gearHL:SetColorTexture(1, 1, 1, 0.2)
    win.gear:SetScript("OnClick", function() SW.OpenSettings() end)
    win.gear:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Settings", 1, 0.82, 0.3)
        GameTooltip:AddLine("Route, guide window and enchanting options.", 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    win.gear:SetScript("OnLeave", function() GameTooltip:Hide() end)
    win.gear:SetShown(HOSTED_SETTINGS)

    -- Full / minimal switch, left of the close button
    win.sizeBtn = U.Button(win, "-", 22, 18)
    win.sizeBtn:SetPoint("RIGHT", close, "LEFT", -2, 0)
    win.gear:SetPoint("RIGHT", win.sizeBtn, "LEFT", -4, 0)
    -- show / hide the shopping panel beside the route
    win.splitBtn = U.Button(win, SplitShop() and "<" or ">", 22, 18)
    win.splitBtn:SetPoint("RIGHT", HOSTED_SETTINGS and win.gear or win.sizeBtn, "LEFT", -4, 0)
    win.splitBtn:SetScript("OnClick", function() SW.SetSplitShop(not SplitShop()) end)
    win.splitBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(SplitShop() and "Hide shopping panel" or "Shopping beside the route", 1, 0.82, 0.3)
        GameTooltip:AddLine(SplitShop() and "Back to the narrow window, with Shopping as a tab."
            or "Widen the window and keep the shopping list open next to the route.", 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    win.splitBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    win.sizeBtn:SetScript("OnClick", function() SW.SetMinimal(not SW.Settings().minimal) end)
    win.sizeBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(SW.Settings().minimal and "Full window" or "Minimal window", 1, 0.82, 0.3)
        GameTooltip:AddLine(SW.Settings().minimal and "Back to the full guide with the route, shopping list and settings."
            or "Just the recipe to make, its materials and the Craft button.", 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    win.sizeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Everything the minimal window hides
    -- Not win.priceNote: UpdatePriceNote decides when that is on screen, and two owners meant a
    -- hidden strip coming back with stale text under the page's own content.
    win.sizeGrip = BuildSizeGrip()
    win.fullOnly = { pb, win.luck, win.luckLabel, divider, win.body, win.scan, win.status, win.statusHit,
                     win.targetBox, win.targetLabel, win.sizeGrip }   -- target box
    if HOSTED_SETTINGS then win.fullOnly[#win.fullOnly + 1] = win.gear end
    for _, b in ipairs(win.tabs.buttons) do win.fullOnly[#win.fullOnly + 1] = b end
    -- shopping panel
    for _, w in ipairs({ win.shopSide, win.shopTitle, win.splitBtn }) do win.fullOnly[#win.fullOnly + 1] = w end
    for _, b in ipairs(win.tabs.buttons) do if b.value == "shop" then win.shopTab = b end end

    views.now = { build = BuildNow, refresh = RefreshNow }
    views.route = { build = BuildRoute, refresh = RefreshRoute }
    views.shop = { build = BuildShop, refresh = RefreshShop }
    -- new tabs
    views.trainers = { build = BuildList, refresh = RefreshTrainersTab }
    views.income = { build = BuildArcanite, refresh = RefreshIncome }
    views.settings = { build = SW.SettingsPage.Build, refresh = function(f) SW.SettingsPage.Refresh(f, win.prof) end }

    win:HookScript("OnShow", function()
        SW.Prof.ScanRanks()
        SW.RefreshWindow()
    end)
    -- This used to decide, from inside Hide(), whether the PLAYER had closed the guide - by
    -- assuming any hide the addon had not wrapped was theirs. It is not knowable here, and the
    -- case it got wrong is the common one: Escape over the profession window runs LibForever's
    -- escape stand-in first, and that hides the frontmost of our windows before TRADE_SKILL_CLOSE
    -- arrives. So Escape always counted as closing the guide for good. The decision is a saved
    -- setting now, written by the two controls that mean it.
    win:HookScript("OnHide", function()
        win.dashSkip = false
        win.autoShown = false
        SW.UpdateHostButton()
    end)
    win:Hide()
end

-- The drawing the profession window puts behind its page, one per profession. The names are
-- from the client's own atlas table, not from a spelling in Blizzard's XML: the XML says
-- "Profession-Background-Template2" and what exists is "profession-background-template2-c60".
local CARD_ART = {
    [164] = "blacksmithing", [165] = "leatherworking", [171] = "alchemy",   [197] = "tailoring",
    [202] = "engineering",   [333] = "enchanting",     [185] = "cooking",   [129] = "firstaid",
    [186] = "mining",        [182] = "herbalism",      [393] = "skinning",  [356] = "fishing",
}

-- What the profession window is drawing behind its own page, right now. This beats any name
-- we can write down: it is right for this profession, this build and this client because it
-- IS what the client chose. Wrapped, because reading another addon's frame can raise.
local function LiveCardArt()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local bg = page and page.SchematicForm and page.SchematicForm.Background
    if not (bg and bg.GetAtlas) then return end
    local ok, atlasName = pcall(bg.GetAtlas, bg)
    -- a string or nothing: GetAtlas returns nil for a plain texture, and anything else is not a
    -- name we can hand to SetAtlas
    if ok and type(atlasName) == "string" and atlasName ~= "" then return atlasName end
end

function SW.SetCardArt(prof)
    if not (win and win.art) then return end
    -- the live one when the window is open; the table when the guide was opened on its own
    local name = LiveCardArt()
    if not name then
        local suffix = CARD_ART[prof]
        name = suffix and ("profession-background-card-%s-c60"):format(suffix)
    end
    if not name then
        win.art:Hide()
        return
    end
    if win.atlasOK and win.atlasOK(win.art, name) then win.art:Show() end
end

-- Show the guide for a profession (nil = the best guess) on a tab (nil = keep the current one).
function SW.ShowWindow(prof, view, attached)
    Build()
    SW.Settings().guideClosed = false      -- they asked for it back
    -- A profession we carry no recipes for has no plan to show, and asking for one anyway walks
    -- into Plan with nil data and throws. Callers should not have to know that.
    if prof and not SW.PROFESSIONS[prof] then prof = nil end
    -- "Project Income has no guide for Mining" is about the profession window that was open, not about
    -- the guide. Asking for a profession by name answers it, and leaving it set meant the card kept
    -- apologising for a window that had long since closed.
    if prof then win.noGuideFor = nil end
    win.prof = prof or win.prof or SW.DefaultProf()
    if not win.prof then return end
    SW.CharDB().lastProf = win.prof
    -- asking for a particular tab (settings from /pi config) needs the full window
    if view and view ~= "now" and SW.Settings().minimal then SW.Settings().minimal = false end
    win.attached = attached and true or false
    -- asked for a profession or a tab: show it, not "choose a profession"
    if prof or attached or (view and view ~= "now") then win.dashSkip = true end
    -- Attached, it is anchored right after Show (below): doing it here as well was a second walk over
    -- every frame on screen, in the frame the profession window itself is being built.
    if not win.attached then SW.Anchor() end
    win:Show()
    -- the shared window handling places a window on its first show; attached, we sit by the profession window
    if win.attached then SW.Anchor() end
    SelectView(view or win.view or DEFAULT_VIEW)
end

-- The player closing the guide, as opposed to it going away with the window it sits beside.
-- /pi help and the (i) on the Guide: the walkthrough, over the Guide.
function SW.ShowHelp()
    SW.ShowWindow(nil, "now")
    local v = views.now
    if v and v.frame then ShowIntro(v.frame, true) end
end

function SW.CloseWindow()
    SW.Settings().guideClosed = true
    if win then win:Hide() end
    SW.UpdateHostButton()
end

function SW.ToggleWindow()
    if win and win:IsShown() then SW.CloseWindow() else SW.ShowWindow() end
end

function SW.WindowShown() return win and win:IsShown() end

-- THE WAY BACK. Closing the guide sticks, so there has to be somewhere obvious to get it again,
-- and the profession window is where the player already is.
--
-- It is one of that window's own side tabs, built from the same template Blizzard builds the
-- profession tabs from (Blizzard_ProfessionsFrame.xml: ProfessionsFrameRightTabTemplateWrapper,
-- each tab anchored TOPLEFT to the one above it, 2 pixels down). So it is not a lookalike - it is
-- the same widget with our icon in it, and it stays right whatever the client does to that art.
--
-- The first attempt was a button on the title bar. It was the wrong idea twice over: it sat where
-- other addons like to put theirs, and it looked bolted on. This column already means "another
-- page of this window", which is what the guide is.
local hostTab
local function BuildHostTab()
    local host = ProfessionsFrame
    if hostTab or not host then return end
    -- The template comes with Blizzard_Professions, which is loaded on demand. If it is not there,
    -- we simply have no tab: the minimap button and /pi are the way in, and a hand-drawn
    -- imitation would be worse than nothing.
    -- Blizzard declares these tabs as <Frame> in XML and then calls SetChecked on them, so the
    -- type CreateFrame wants is not something the XML can be read for. Try each, and take the
    -- first that comes back with the icon the template is supposed to provide.
    for _, kind in ipairs({ "CheckButton", "Button", "Frame" }) do
        local ok, f = pcall(CreateFrame, kind, "ProjectIncomeHostTab", host,
            "ProfessionsFrameRightTabTemplateWrapper")
        if ok and f and f.Icon then
            hostTab = f
            SW.dbg("host tab built from the profession template as a %s", kind)
            break
        end
        if ok and f then f:Hide() end
    end
    if not hostTab then
        -- No template, so no lookalike: a hand-drawn copy of Blizzard's art would be wrong the
        -- first time they change it. A plain square in the same column is honest and still gets
        -- the player back to the guide.
        SW.dbg("no profession tab template - falling back to a plain button")
        hostTab = CreateFrame("Button", "ProjectIncomeHostTab", host)
        hostTab:SetSize(32, 32)
        hostTab.Icon = hostTab:CreateTexture(nil, "ARTWORK")
        hostTab.Icon:SetPoint("TOPLEFT", 3, -3)
        hostTab.Icon:SetPoint("BOTTOMRIGHT", -3, 3)
        local edge = hostTab:CreateTexture(nil, "BACKGROUND")
        edge:SetAllPoints()
        edge:SetColorTexture(0, 0, 0, 0.6)
        local hl = hostTab:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.2)
        hostTab:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(self.tooltipText or "Project Income", 1, 0.82, 0)
            GameTooltip:Show()
        end)
        hostTab:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    _G.ProjectIncomeHostButton = hostTab      -- the name the tests and /pi know it by
    hostTab.Icon:SetTexture("Interface\\AddOns\\ProjectIncome\\Media\\minimap")
    hostTab.tooltipText = "Project Income"
    -- TAINT. A player sent ADDON_ACTION_BLOCKED: Blizzard's own OnClick called Frame:Hide()
    -- and the game refused, because the frame it ran on is one an addon created. The template
    -- does not reach its handler through SetScript - customMouseUpHandler calls self:OnClick(),
    -- a method - so replacing the SCRIPT left their METHOD in place and it ran on our tab.
    -- Replacing the method is what keeps their code off our frame. Both entry points are wired
    -- to the same function, and it runs once per click whichever of them arrives.
    -- Not a clock: comparing GetTime() to a start value of 0 suppressed the very first click,
    -- because that is what GetTime returns before the game has run a frame. A flag cleared on
    -- the next frame collapses one click into one call however many handlers it arrives by.
    local firing = false
    local function Activate()
        if firing then return end
        firing = true
        C_Timer.After(0, function() firing = false end)
        if SW.WindowShown() then
            SW.CloseWindow()    -- pressing the tab to close is the player deciding, and it sticks
            return
        end
        local open = SW.Prof.OpenLine()
        if open and SW.PROFESSIONS[open] then
            SW.ShowWindow(open, nil, true)
        else
            -- Mining, Herbalism, Fishing. Open on a profession we can actually guide - the one they
            -- were last on, or their first - rather than on a page that only says no. If they have
            -- none at all there is nothing to fall back to, and then the card says so plainly.
            local fallback = SW.DefaultProf()
            SW.ShowWindow(fallback, nil, true)
            if not (fallback and SW.PROFESSIONS[fallback]) then
                win.noGuideFor = open
                SW.RefreshWindow()
            end
        end
        win.autoShown = false   -- they asked for it by hand; it does not vanish with the host
        SW.UpdateHostButton()
    end
    hostTab:SetScript("OnClick", Activate)
    hostTab.OnClick = function() Activate() end
end

-- Place it under the last profession tab, and keep it there when that number changes.
function SW.UpdateHostButton()
    local host = ProfessionsFrame
    if not host or not host:IsShown() then
        if hostTab then hostTab:Hide() end
        return
    end
    -- The tab is part of the column, so it stays in it. Hiding it for Mining or Fishing made the
    -- column change length as the player clicked between professions, and a tab that comes and goes
    -- does not look like it belongs there. What it does when pressed is where honesty lives, not
    -- whether it is there at all.
    BuildHostTab()
    if not hostTab then return end

    -- the last tab the client is actually showing; it hides the unused ones at the end
    local above = host.ProfessionsOverviewTab
    for _, tab in ipairs(host.rightProfessionTabs or {}) do
        if tab ~= hostTab and tab:IsShown() then above = tab end
    end
    hostTab:ClearAllPoints()
    if above then
        hostTab:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -2)
    else
        hostTab:SetPoint("TOPLEFT", host, "TOPRIGHT", 0, -60)
    end
    -- lit while the guide is up, exactly as the tab of the page you are on
    if hostTab.SetChecked then hostTab:SetChecked(SW.WindowShown() and true or false) end
    -- the template draws its own tooltip from this, so it has to say what pressing it will do
    local open = SW.Prof.OpenLine()
    if open and not SW.PROFESSIONS[open] then
        hostTab.tooltipText = "Project Income - no route for " .. (SW.ProfName(open) or "this one")
    else
        hostTab.tooltipText = "Project Income"
    end
    hostTab:Show()
end

-- A hide the ADDON decided on: the profession window closed, or opened onto something we have no
-- guide for. It must not read as the player dismissing the guide, or the guide never comes back.
local function AutoHide()
    win.autoHiding = true
    win:Hide()
    win.autoHiding = false
    win.autoShown = false
end

-- Opening a profession window opens (and attaches) its guide; closing it closes a guide it opened.
local function OnProfessionOpen(id)
    -- A profession we have no guide for (Mining's smelting, Herbalism, Fishing): the guide has nothing
    -- to say about it, so it must not sit beside that window showing a different profession's route.
    if not SW.PROFESSIONS[id] then
        if win and win:IsShown() then
            if win.autoShown then
                AutoHide()                 -- it came with a profession window; it goes with this one
            else
                -- The player opened it, so it stays - beside the window, where it was. It used to
                -- detach here, which sent it to its free-floating position the moment you clicked
                -- Fishing: from the player's side the guide simply jumped across the screen. The
                -- window is still open and the guide still belongs next to it; all that changed is
                -- that it has nothing to plan, and the card says so.
                win.noGuideFor = id
                SW.Anchor()
                SW.RefreshWindow()
            end
        end
        return
    end
    -- the window may not exist yet: this event is what opens it the first time
    if win then win.noGuideFor = nil end
    if win and win:IsShown() then
        if win.prof ~= id or not win.attached then
            local wasAuto = win.autoShown
            SW.ShowWindow(id, nil, true)
            win.autoShown = wasAuto
        else
            SW.RefreshWindow()
        end
        return
    end
    if SW.Settings().autoOpen and not SW.Settings().guideClosed then
        SW.ShowWindow(id, nil, true)
        win.autoShown = true
    end
end

-- Blizzard rebuilds its side tabs when the professions change, and ours sits under the last one.
local hookedTabs
local function HookTabRefresh()
    if hookedTabs or not (ProfessionsFrame and ProfessionsFrame.RefreshRightTabs) then return end
    hookedTabs = true
    hooksecurefunc(ProfessionsFrame, "RefreshRightTabs", function() SW.UpdateHostButton() end)
end

SW.Listen("PROFESSION_OPEN", function(id)
    OnProfessionOpen(id)
    HookTabRefresh()
    -- Whatever that decided, the profession window is open and needs its button. This used to sit
    -- at the end of the handler, below two returns - including the one for "the guide is already
    -- showing", which is the path nearly every profession window takes. The button was therefore
    -- missing exactly when the player was looking at it.
    SW.UpdateHostButton()
    -- the tabs and the title bar are laid out a moment later, and the button dodges them
    C_Timer.After(0.1, SW.UpdateHostButton)
end)
SW.Listen("PROFESSION_CLOSED", function()
    if not win or not win:IsShown() then return end
    win.noGuideFor = nil
    -- It goes with the window, whoever opened it. It used to stay and detach when the PLAYER had
    -- opened it, which put a lone guide in the middle of the screen the moment they pressed Escape
    -- - it had not reopened, it had jumped, but there is no way to tell those apart by looking.
    -- That rule dates from before there was a tab to get the guide back with.
    --
    -- This is the addon's doing, not the player's, so it does NOT count as dismissing the guide:
    -- the next profession window brings it back. Only the X, Escape or the tab keep it away.
    AutoHide()
end)
-- The profession window can be moved by the UI panel manager; re-anchor when it is (re)shown.
SW.Listen("LOGIN", function()
    hooksecurefunc("ShowUIPanel", function(frame)
        if frame ~= ProfessionsFrame then return end
        if win and win.attached then SW.Anchor() end
        SW.UpdateHostButton()
    end)
end)

-- What each of these changes on screen, so a page that shows none of it is not drawn again (the causes
-- are listed above Refresh).
-- PROFESSION_UPDATED is not in this list any more. It comes a second after every craft whether anything
-- changed or not, and what can change with it has its own event: the rank (RANKS_CHANGED), the recipes
-- (RECIPES_CHANGED) and the window's list (TRADE_SKILL_LIST_UPDATE, below). It was a full redraw per
-- craft that showed nothing new. The one thing that scan can change without saying so is how the
-- client spells the profession's name, so that alone is looked at (further down).
for ev, cause in pairs({ PLAN_CHANGED = "plan", RANKS_CHANGED = "rank", MERCHANT_CHANGED = "merchant",
                         TRAINER_CHANGED = "trainer", SCAN_STATE = "scan", RECIPES_CHANGED = "recipes",
                         PRICES_CHANGED = "prices" }) do
    SW.Listen(ev, function() SW.RefreshWindow(cause) end)
end
-- DATA_LOST arrives a second or two after login: a guide opened before then has to be told, or it keeps
-- looking like a fresh install until something else redraws it.
SW.Listen("DATA_LOST", function() SW.RefreshWindow() end)
SW.On("BAG_UPDATE_DELAYED", function() SW.RefreshWindow("bags") end)
-- Names arrive one item at a time: coalesce them. But the event comes for EVERY item the client loads,
-- whoever asked - an auction scan, another addon, a chat full of links - and each used to redraw the
-- guide every 0.3 s for as long as the stream lasted. Only an item the guide is waiting for counts: a
-- name it asked for (SW.ItemName) or a row's quality and use level (itemWaits). An event that does
-- not say which item is treated as before.
local function NamesArrived() SW.RefreshWindow("names") end
SW.On("GET_ITEM_INFO_RECEIVED", function(id)
    if not (win and win:IsShown()) then return end
    if id ~= nil then
        if not (itemWaits[id] or SW.WaitingForItem(id)) then return end
        itemWaits[id] = nil
    end
    SW.Coalesce("itemInfo", 0.3, NamesArrived)
end)
SW.On("AUCTION_HOUSE_SHOW", function() SW.RefreshWindow("ah") end)
SW.On("AUCTION_HOUSE_CLOSED", function() SW.RefreshWindow("ah") end)
SW.On("TRADE_SKILL_LIST_UPDATE", function() SW.RefreshWindow("tradeskill") end)
SW.Listen("PROFESSION_UPDATED", function()
    if win and win:IsShown() and SW.ProfName(win.prof) ~= drawnName then SW.RefreshWindow() end
end)
-- A special trainer's quests are read live (Special.lua) and no event of ours says one was handed in. The
-- pages that follow the bags got the news with the quest's reward; the Trainers and Income tabs no longer
-- redraw for the bags, so they are told here. Wrapped: an event this client does not have must not stop
-- the file loading.
pcall(SW.On, "QUEST_TURNED_IN", function() SW.RefreshWindow("quest") end)
-- NOT on NEW_RECIPE_LEARNED, tempting as it is for the Trainers tab: a redraw asks Prof.Knows, which
-- writes the recipe down as known, and the scan a second later then finds nothing new and never fires
-- RECIPES_CHANGED - so the route is not planned again. The Trainers and Income tabs wait for that scan.
