-- Project Income - ways in: the addon compartment, the minimap button (LibDBIcon through
-- LibForever) and a Scan prices button on the auction house. The shared launcher bar this file
-- was named after is gone; the name is now wrong and the three ways in that stay are not.
local ADDON, SW = ...
local U = SW.UI
local LIB = SW.LIB

local function OnClick(button)
    if button == "RightButton" then SW.OpenSettings() else SW.ToggleWindow() end
end

local function Tooltip(tt)
    tt:AddLine("Project Income", 1, 0.82, 0.3)
    local prof = SW.CharDB().lastProf or SW.Prof.Mine()[1]
    if prof and SW.CharProf(prof).has then
        -- Only what is already worked out. Plan.Remaining answers 0 crafts and 0c while there is no
        -- route - which this line then printed as a fact, "about 0 crafts and 0c to go", on the first
        -- hover after login - and it solved the route inside the tooltip when 20 ranks or fewer
        -- were left. Now a hover only starts the route in the background (never in combat) and says so;
        -- the next hover has the numbers.
        local name, rank = SW.ProfName(prof), SW.Prof.Rank(prof)
        if rank >= SW.Target(prof) then
            tt:AddLine(("%s %d: done - nothing left to plan"):format(name, rank), 1, 1, 1)
        elseif SW.Plan.RouteIfReady(prof) then
            local crafts, cost = SW.Plan.Remaining(prof)
            tt:AddLine(("%s %d: about %d crafts and %s to go"):format(name, rank, crafts, SW.MoneyShort(cost)), 1, 1, 1)
        else
            if not InCombatLockdown() then SW.Plan.Warm(prof) end
            tt:AddLine(("%s %d: %s"):format(name, rank, SW.Plan.Solving(prof) and "working out the route..."
                or "open the guide for the route"), 1, 1, 1)
        end
    end
    -- every character's cooldowns at a glance
    local T = SW.Transmutes
    local ok, mine, alts = pcall(function() return T.Mine(), T.Alts() end)
    if ok and (#mine > 0 or #alts > 0) then
        tt:AddLine(" ")
        local me = UnitName("player")
        for _, slot in ipairs(mine) do
            tt:AddDoubleLine(("%s: %s"):format(me, slot.group and (slot.name .. " (" .. slot.best.name .. ")") or slot.name),
                T.When(slot.remaining), 1, 1, 1, 1, 1, 1)
        end
        for _, alt in ipairs(alts) do
            for _, slot in ipairs(alt.slots) do
                tt:AddDoubleLine(("%s: %s"):format(alt.name, slot.group and (slot.name .. " (" .. slot.best.name .. ")") or slot.name),
                    T.When(slot.remaining), 0.85, 0.85, 0.85, 1, 1, 1)
            end
        end
    end
    tt:AddLine("Left-click: open the guide", 0.8, 0.8, 0.8)
    tt:AddLine("Right-click: settings", 0.8, 0.8, 0.8)
end

-- ---------------------------------------------------------------------------
-- Minimap button: the standard LibDBIcon button, through LibForever (stored in ProjectIncomeDB.minimap)
-- ---------------------------------------------------------------------------
local function BuildMinimap()
    if not LIB.RegisterMinimapButton then return end
    local settings = SW.Settings()
    local firstTime = SW.DB().minimap == nil
    local ok = LIB.RegisterMinimapButton("ProjectIncome", {
        icon = "Interface\\AddOns\\ProjectIncome\\Media\\minimap",
        label = "Project Income",
        OnClick = function(_, button) OnClick(button) end,
        OnTooltipShow = function(tt) Tooltip(tt) end,
        migrateAngle = settings.minimapAngle,    -- where the old hand-made button was, in degrees
    }, SW.DB())
    -- one-time move of the old button's settings: it stays hidden if it was, then the old keys go
    if ok and firstTime and settings.hideMinimap then LIB.SetMinimapButtonShown("ProjectIncome", false) end
    settings.minimapAngle, settings.hideMinimap = nil, nil
end

-- ---------------------------------------------------------------------------
-- Addon compartment (wired from the .toc)
-- ---------------------------------------------------------------------------
function ProjectIncome_OnAddonCompartmentClick(_, button) OnClick(button) end
function ProjectIncome_OnAddonCompartmentEnter(_, menuButton)
    GameTooltip:SetOwner(menuButton, "ANCHOR_LEFT")
    Tooltip(GameTooltip)
    GameTooltip:Show()
end
function ProjectIncome_OnAddonCompartmentLeave() GameTooltip:Hide() end

-- ---------------------------------------------------------------------------
-- Auction house: a Scan prices button on its frame
-- ---------------------------------------------------------------------------
local ahBtn
SW.On("AUCTION_HOUSE_SHOW", function()
    if not AuctionHouseFrame then return end
    if not ahBtn then
        ahBtn = U.Button(AuctionHouseFrame, "Project Income: scan prices", 170, 22)
        ahBtn:SetPoint("TOPRIGHT", AuctionHouseFrame, "TOPRIGHT", -60, -1)
        ahBtn:SetFrameStrata("HIGH")
        ahBtn:SetScript("OnClick", function() SW.Prices.StartScan() end)
        ahBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine("Scan prices", 1, 0.82, 0.3)
            GameTooltip:AddLine("Reads the whole auction house once (allowed every 15 minutes) and keeps the prices of "
                .. "profession materials, so the route uses real prices.", 0.85, 0.85, 0.85, true)
            local src = SW.Prices.SourceText()
            if src then GameTooltip:AddLine("Now: " .. src, 0.6, 0.6, 0.6) end
            GameTooltip:Show()
        end)
        ahBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    ahBtn:SetEnabled(not SW.Prices.Scanning())
end)
SW.Listen("SCAN_STATE", function()
    if ahBtn then
        ahBtn:SetEnabled(not SW.Prices.Scanning())
        ahBtn:SetText(SW.Prices.Scanning() and "Scanning..." or "Project Income: scan prices")
    end
end)

SW.Listen("LOGIN", BuildMinimap)
