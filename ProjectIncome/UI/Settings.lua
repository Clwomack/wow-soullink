-- Project Income - the settings, built the same way into the guide's Settings tab and into the page under
-- Blizzard's Options > AddOns, so the two can't drift apart. The shared YippYapp page is gone, so the one
-- choice it carried for us - whether Project Income is in the YippYapp minimap button - is here, and so is
-- the help text that used to be a welcome page of its own.
--
-- Every element is anchored below the one before it, so wrapped text of any length leaves neither gaps nor
-- overlaps, at the guide tab's width as well as the wider Options page.
local ADDON, SW = ...
local U = SW.UI
local Plan = SW.Plan
local Page = {}
SW.SettingsPage = Page

local GREY = "|cff9a9a9a"

-- The help that used to be Project Income's page in the shared welcome window. It sits at the bottom of
-- this page: whoever opens settings came for the switches and scrolls for the rest. The last two
-- sections were already on this page under their own "Good to know" heading, which is why they read
-- as one block now instead of appearing twice under two headings of the same name.
local HELP = {
    { "What it does",
      "Plans your profession from your current skill to 300 from the game's own recipe data: which recipe to "
      .. "make, how many, the materials and the cost. The route is the cheapest one, counting what a vendor pays "
      .. "for your crafts, and it takes big savings in crafts that cost next to nothing. Tools like enchanting "
      .. "rods get their own steps." },
    { "Getting started",
      "Open your profession window and the guide opens beside it - or click the Project Income icon on the "
      .. "minimap, or type |cffffd100/pi|r. "
      .. "Set a |cffffd100Target skill|r, then follow the Guide tab: Open takes your profession window to the "
      .. "recipe with the amount filled in. Route and Shopping show the rest. Settings: the guide's Settings tab "
      .. "(|cffffd100/pi config|r or right-click the icon), or Options > AddOns > Project Income." },
    { "Trainers, vendors and the auction house",
      "Visit a trainer and Project Income learns what each recipe needs and offers to train your route. At a vendor "
      .. "it buys what you're short of. At the auction house, |cffffd100Scan prices|r gives the route real prices."
      .. "\n\n|cffffd100Prices|r come from Auctionator or TSM when installed, else from your own scan. Without "
      .. "them only vendor prices are known - nothing else is guessed, and the guide shows the shortest route "
      .. "instead of the cheapest." },
    { "Good to know",
      "|cffffd100Trainer recipes:|r the game doesn't say what skill one needs until you see it at a trainer. "
      .. "Until then the plan estimates it (marked estimated)."
      .. "\n\n|cffffd100Recipe drops and vendors|r aren't in the game data yet, so the plan uses those recipes "
      .. "only once you know them - some routes stop before 300. Quest and specialization recipes are listed by "
      .. "hand. Built from WoW: Forever beta data." },
}

function Page.Build(f)
    local sf = U.Scroll(f)
    sf:SetPoint("TOPLEFT", 0, 0)
    sf:SetPoint("BOTTOMRIGHT", -22, 0)
    local p = sf.child
    f.sf, f.p = sf, p
    f.checks = {}

    local last, lastX = nil, 0
    -- Put `w` under the previous element at indent `x`; `stretch` makes text use the full width.
    local function place(w, x, gap, stretch)
        w:ClearAllPoints()
        if last then
            w:SetPoint("TOPLEFT", last, "BOTTOMLEFT", x - lastX, -(gap or 0))
        else
            w:SetPoint("TOPLEFT", p, "TOPLEFT", x, -(gap or 0))
        end
        if stretch then w:SetPoint("RIGHT", p, "RIGHT", -8, 0) end
        last, lastX = w, x
        return w
    end
    local function text(str, template, x, gap)
        local fs = U.Text(p, template or "GameFontHighlightSmall", "LEFT", true)
        fs:SetText(str)
        return place(fs, x or 4, gap, true)
    end
    local function heading(str)
        return place(U.Heading(p, str), 2, 18)
    end
    -- A checkbox, with whatever needs explaining behind an (i) beside it. key = a Settings()
    -- field. The explanation used to be two or three grey lines under every switch, which turned
    -- a page of nine switches into a page of prose you scroll through to find them.
    local function checkbox(label, key, explain, after)
        local cb = U.Checkbox(p, label)
        cb.key = key
        cb:SetScript("OnClick", function(self)
            SW.Settings()[key] = self:GetChecked() and true or false
            if after then after() end
        end)
        f.checks[#f.checks + 1] = cb
        place(cb, 4, 8)
        if explain then
            cb.info = U.Info(p, label, explain)
            cb.info:SetPoint("LEFT", cb.label, "RIGHT", 4, 0)
        end
        return cb
    end

    -- Title and what it is
    local title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetJustifyH("LEFT")
    title:SetText(("Project Income %sv%s|r"):format(GREY, SW.VERSION))
    place(title, 4, 6)
    local subtitle = text("The cheapest route to max profession skill, planned from the game's own recipe "
        .. "data and your prices.", "GameFontHighlight", 4, 4)
    -- Options > AddOns puts an "Open the guide" button in this corner. Only the first two lines run
    -- that high, so only they give way to it - the rest of the page uses the full width.
    f.subtitle = subtitle
    if f.headerRight then
        subtitle:SetPoint("RIGHT", p, "RIGHT", -8 - f.headerRight, 0)
    end

    -- Route: what the plan looks like. One route (Solver.lua, ONE ROUTE), so the only switch is luck.
    heading("Route")

    -- Luck: how many crafts the plan counts on yellow and green recipes (Solver.LuckCrafts). The route's
    -- recipes stay the same; the counts, and so the shopping list, follow this.
    local luckRow = CreateFrame("Frame", nil, p)
    luckRow:SetHeight(24)
    place(luckRow, 4, 8, true)
    local luckLabel = U.Text(luckRow, "GameFontHighlight")
    luckLabel:SetPoint("LEFT", 0, 0)
    luckLabel:SetText("Luck")
    f.luck = U.Segmented(luckRow, {
        { value = "good", label = "Good", tooltip = "Plan for good luck: less to buy. The whole list lasts in about "
            .. "1 run in 10, so expect to top up." },
        { value = "average", label = "Average", tooltip = "The whole list lasts to the end in about half of runs." },
        { value = "bad", label = "Bad", tooltip = "Plan for bad luck: the whole list lasts in about 9 runs in 10, so "
            .. "you buy once and rarely go back for more." },
    }, 180, function(v) SW.SetLuck(v) end)
    f.luck:SetPoint("LEFT", 70, 0)
    local luckInfo = U.Info(luckRow, "Luck",
        "A yellow or green recipe only sometimes gives a skill point, so how many crafts a route takes is "
        .. "luck - and the shopping list has to cover every material at once, not each on its own. Average buys "
        .. "enough that the whole list lasts to the end in about half of runs. Bad: about 9 in 10, so you buy "
        .. "once and may have some left over. Good: about 1 in 10, so you buy less but may have to buy more "
        .. "halfway. Orange recipes always give a point and are the same in all three.\n\nAlso /pi luck.")
    luckInfo:SetPoint("LEFT", f.luck, "RIGHT", 6, 0)
    checkbox("Use materials I already have", "useOwned",
        "Steps you can already make from what's in your bags or bank come first. Valuable (over 1g each) or "
        .. "rare materials are never counted as free.", function() Plan.Invalidate() end)
    -- Specialization: only Leatherworking and Engineering have one, so the profession it belongs to is
    -- always named (and picked here when the character has both).
    local spec = CreateFrame("Frame", nil, p)
    spec:SetHeight(1)
    place(spec, 4, 8, true)
    f.specBox = spec
    f.specLabel = U.Text(spec, "GameFontHighlight")
    f.specLabel:SetPoint("TOPLEFT", 0, 0)
    f.specProfBtn = CreateFrame("Button", nil, spec)
    f.specProfBtn:SetHeight(20)
    f.specProfBtn:SetPoint("LEFT", f.specLabel, "RIGHT", 6, 0)
    f.specProfText = U.Text(f.specProfBtn, "GameFontNormal")
    f.specProfText:SetPoint("LEFT", 0, 0)
    f.specProfArrow = f.specProfBtn:CreateTexture(nil, "ARTWORK")
    f.specProfArrow:SetAtlas("common-dropdown-a-button")
    f.specProfArrow:SetSize(16, 16)
    f.specProfArrow:SetPoint("LEFT", f.specProfText, "RIGHT", 2, -1)
    local hl = f.specProfBtn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetAtlas("Options_List_Hover")

    -- The guide window
    heading("Guide window")
    checkbox("Open with the profession window", "autoOpen",
        "The guide opens (and closes) with your profession window.")
    checkbox("Attach to the profession window", "attach",
        "It sits beside the profession window and moves with it. Drag it away to place it anywhere.",
        function() SW.Anchor() end)
    checkbox("Minimal window", "minimal",
        "Just the recipe to make, its materials and the Craft button. The - / + button by the close button "
        .. "switches too.", function() SW.SetMinimal(SW.Settings().minimal) end)

    checkbox("Auction price on item tooltips", "tooltipPrice",
        "One line on any item tooltip with what the auction house wants for it, and where that number "
        .. "came from. Nothing is shown for items we have no price for. Off unless you ask: if you run "
        .. "Auctionator or TSM they already put that number there.")
    checkbox("Disenchant results on item tooltips", "tooltipDisenchant",
        "For an enchanter, one line with what disenchanting items like this has actually given you - "
        .. "counted from your own disenchants, not a table. Nothing is shown until there is something "
        .. "to show.")
    checkbox("Hourly prices in Auctionator", "auctionatorFeed",
        "WoW SoulLink brings your auction house's prices from Blizzard every hour. With this on they go "
        .. "into Auctionator too, at login, so its tooltip line and price history show them. A scan of your "
        .. "own at the auction house still wins.",
        function() if SW.Settings().auctionatorFeed then pcall(SW.AuctionatorFeed.Run) end end)

    -- Blizzard's profession window
    heading("Profession window")
    checkbox("Follow the route in the profession window", "followRoute",
        "When the profession window opens, select the recipe the guide wants and fill in how many to "
        .. "make - and move on to the next one as you level. Never while you are looking at another recipe.")
    checkbox("Mark what you can make with a *", "recipeMarks",
        "A gold * beside every recipe you have all the materials for, apart from what a vendor sells. "
        .. "With Blizzard's [3] beside it you can make it now; without, buy the vendor materials first.",
        function() SW.RecipeMarks.Refresh() end)
    checkbox("Show each recipe's skill-up chance", "chanceMarks",
        "The chance your next craft of each recipe you know gives a skill point - 100% while it is orange, "
        .. "then falling to nothing at grey - beside its name. It changes with every skill-up.",
        function() SW.RecipeMarks.Refresh() end)

    heading("Income")
    checkbox("Tell me at login when a cooldown is ready", "cooldownReminder",
        "One line in chat when a transmute or another cooldown craft you know is ready and pays - with "
        .. "the one that pays most today.")

    -- Trainers
    heading("Trainers")
    checkbox("Read everything a trainer teaches", "deepTrainerScan",
        "Once per trainer, Project Income also reads what you can't learn yet, to get the real skill each "
        .. "recipe needs. The trainer's list blinks once while it does. Your own filters are put back.")

    -- Enchanting
    heading("Enchanting")
    checkbox("Say Yes to \"replace enchant\" automatically", "autoReplaceEnchant",
        "Only for enchants you start from Project Income's own Craft button. One you start in the "
        .. "profession window always asks, because there we do not know what you picked - and gear "
        .. "you are wearing always asks either way, since that enchant is probably one you want.")

    -- YippYapp: one grouped minimap button for the suite, and whether we are in it. Not a Settings()
    -- field - the library owns that state - so it is set and read on its own, not through f.checks.
    local LIB = SW.LIB
    if LIB.SetMinimapButtonShown and LIB.IsMinimapButtonShown then
        heading("Minimap")
        local cb = U.Checkbox(p, "Show Project Income on the minimap")
        cb:SetScript("OnClick", function(self)
            LIB.SetMinimapButtonShown("ProjectIncome", self:GetChecked() and true or false)
        end)
        place(cb, 4, 8)
        f.minimapCheck = cb
        cb.info = U.Info(p, "Show Project Income on the minimap",
            "Whether the Project Income button is on the minimap. The guide also opens beside your "
            .. "profession window and from /pi.")
        cb.info:SetPoint("LEFT", cb.label, "RIGHT", 4, 0)
    end
    text(GREY .. "|cffffd100/pi|r opens the guide, |cffffd100/pi config|r these settings.|r", nil, 4, 12)
    f.lastWidget = last
end

-- Fit the scroll child to what was laid out (heights of wrapped text are only known once shown).
local function FitHeight(f)
    local top, bottom = f.p:GetTop(), f.lastWidget and f.lastWidget:GetBottom()
    if not (top and bottom) then f.p:SetHeight(900) return end
    local y = -(top - bottom) - 18
    -- The help is laid out here and not in Build because AddHelp wraps to the page's real width, and
    -- at Build time the page has no width to wrap to. Calling it again replaces the text.
    local LIB = SW.LIB
    if LIB and LIB.AddHelp then y = LIB.AddHelp(f.p, HELP, y) end
    f.p:SetHeight(-y + 16)
end

function Page.Refresh(f, prof)
    for _, cb in ipairs(f.checks) do cb:SetChecked(SW.Settings()[cb.key] and true or false) end
    if f.minimapCheck and SW.LIB.IsMinimapButtonShown then
        f.minimapCheck:SetChecked(SW.LIB.IsMinimapButtonShown("ProjectIncome"))
    end
    f.luck:Select(SW.Solver.Luck())

    -- Which profession the specialization belongs to: the one the guide last showed when it has one,
    -- else the character's first. Never guessed silently - the name is always on screen.
    local owned = {}
    for _, id in ipairs(SW.Prof.Mine()) do
        if SW.PROFESSIONS[id] and SW.PROFESSIONS[id].specs then owned[#owned + 1] = id end
    end
    local wanted = prof or f.specProf or SW.DefaultProf()
    local specProf
    for _, id in ipairs(owned) do
        if id == wanted then specProf = id end
    end
    if not specProf and f.specProf then
        for _, id in ipairs(owned) do
            if id == f.specProf then specProf = id end
        end
    end
    specProf = specProf or owned[1]
    f.specProf = specProf
    prof = specProf
    local specs = prof and SW.PROFESSIONS[prof] and SW.PROFESSIONS[prof].specs
    if f.spec then f.spec:Hide() end
    if specs then
        f.specLabel:SetText("Specialization for")
        f.specLabel:Show()
        f.specProfText:SetText(SW.ProfName(prof))
        f.specProfBtn:SetWidth(f.specProfText:GetStringWidth() + (#owned > 1 and 22 or 4))
        f.specProfArrow:SetShown(#owned > 1)
        f.specProfBtn:SetShown(true)
        f.specProfBtn:SetScript("OnClick", (#owned > 1) and function(self)
            MenuUtil.CreateContextMenu(self, function(_, root)
                root:CreateTitle("Specialization for")
                for _, id in ipairs(owned) do
                    root:CreateRadio(SW.ProfName(id), function() return f.specProf == id end, function()
                        f.specProf = id
                        Page.Refresh(f, id)
                    end)
                end
            end)
        end or nil)
        f.specProfBtn:SetEnabled(#owned > 1)
        f.specCtl = f.specCtl or {}
        local ctl = f.specCtl[prof]
        if not ctl then
            local items = { { value = "none", label = "None" } }
            for _, s in ipairs(specs) do items[#items + 1] = { value = s, label = s } end
            ctl = U.Segmented(f.specBox, items, math.min(80 * #items, 300), function(v)
                SW.CharProf(prof).spec = (v ~= "none") and v or nil
                Plan.Invalidate(prof)
            end)
            ctl:SetPoint("TOPLEFT", f.specLabel, "BOTTOMLEFT", 0, -4)
            f.specCtl[prof] = ctl
        end
        ctl:Select(Plan.Spec(prof) or "none")
        ctl:Show()
        f.spec = ctl
        f.specBox:SetHeight(44)
    else
        f.specLabel:Hide()
        f.specProfBtn:Hide()
        f.specBox:SetHeight(1)
    end
    FitHeight(f)
    C_Timer.After(0, function() FitHeight(f) end)
end
