-- Project Income - spent against plan: what the route said it would cost, and what it really did.
--
-- A journey starts the first time a profession has a route to its target, and again whenever the
-- target changes: it keeps what the whole route cost at that moment (the plan) and how much of it was
-- already in the bags, and from then on adds up the gold spent on the route's materials and tools.
-- Still to buy is read live from the shopping list, so had + spent + still to buy is where the
-- journey is heading - level with the plan if you pay market prices.
--
-- What counts as spent: money that leaves at a merchant or the auction house, matched to a route
-- material within a few seconds - one that arrives in the bags, or an auction purchase we watched
-- being made (those can go to the mailbox). Repairs, auction deposits and anything else bought there
-- match nothing, so they are not counted.
--
-- Saved per character, per profession: ProjectIncomeCharDB.profs[prof].journey =
--   { from = rank, to = target, plan = copper, had = copper, spent = copper, at = time() }
local ADDON, SW = ...
local S = {}
SW.Spent = S

local WINDOW = 5          -- seconds between paying and the purchase being seen
local lastMoney           -- GetMoney() at the last PLAYER_MONEY
local paid = { amount = 0, at = 0 }   -- money gone at a shop, not yet matched to what it bought
local recent = {}         -- [item] = GetTime() it was seen being bought or arriving
local base = {}           -- [item] = bag count at the last look

local function ShopOpen()
    return (MerchantFrame and MerchantFrame:IsShown())
        or (AuctionHouseFrame and AuctionHouseFrame:IsShown())
        or (AuctionFrame and AuctionFrame:IsShown()) or false
end

-- [item] = prof for every material and tool on the routes of professions with a journey. An item two
-- routes share goes to the profession the window is showing.
local function Tracked()
    local out, shown = {}, SW.WindowProf and SW.WindowProf()
    for prof, p in pairs(SW.CharDB().profs) do
        local route = p.journey and SW.Plan.RouteIfReady(prof)
        for _, s in ipairs(route and route.steps or {}) do
            local function add(id)
                if id and (not out[id] or prof == shown) then out[id] = prof end
            end
            for _, m in ipairs(s.mats or {}) do
                add(m.id)
                -- one that is cheapest made is on the list as what it is made of (Plan.Shopping)
                local maker = m.priceSource == "craft" and route.makers and route.makers[m.id]
                local mm = maker and maker.row and maker.row[10]
                for i = 1, mm and #mm or 0, 2 do add(mm[i]) end
            end
            for _, t in ipairs(s.prereqs or {}) do
                add(t.item)
                for _, m in ipairs(t.mats or {}) do add(m.id) end
            end
        end
    end
    return out
end

local function Add(prof, copper)
    local j = SW.CharProf(prof).journey
    if not j or copper <= 0 then return end
    j.spent = (j.spent or 0) + copper
    SW.dbg("spent: %s on %s (now %s)", SW.MoneyPlain(copper), SW.ProfName(prof), SW.MoneyPlain(j.spent))
    if SW.RefreshWindow then SW.RefreshWindow() end
end

-- Money waiting to be matched, and a route item seen within the window: they are the same purchase.
local function Match()
    local now = GetTime()
    if paid.amount <= 0 then return end
    if now - paid.at > WINDOW then
        paid.amount = 0                  -- nothing for the route turned up: a repair, a deposit ...
        return
    end
    local tracked = Tracked()
    for id, t in pairs(recent) do
        if now - t <= WINDOW and tracked[id] then
            Add(tracked[id], paid.amount)
            paid.amount = 0
            wipe(recent)
            return
        end
    end
end

-- Route items that arrived in the bags since the last look.
local function LookInBags()
    local now = GetTime()
    for id in pairs(Tracked()) do
        local n = SW.Plan.Count(id, false)
        if base[id] and n > base[id] then recent[id] = now end
        base[id] = n
    end
end

--- What the shopping list still has to buy, what all of it costs at today's prices, and how many of its
--- materials have no price at all (left out of both).
--- `groups`: a part of the shopping list (Plan.BuyGroups); the whole of it when nil.
function S.ToBuy(prof, groups)
    local short, total, unpriced = 0, 0, 0
    for _, g in ipairs(groups or SW.Plan.Shopping(prof) or {}) do
        for _, e in ipairs(g.order) do
            if e.unit then
                total = total + e.need * e.unit
                short = short + e.short * e.unit
            else
                unpriced = unpriced + 1
            end
        end
    end
    return short, total, unpriced
end

--- The plan for a profession: started (or started again) when there is a route and the target has
--- changed since. Returns the journey, or nil while there is no route yet.
--- plan = what the whole route cost at today's prices when it started; had = how much of that was
--- already in the bags then. had + spent + still to buy is what the route is really costing, so the
--- comparison starts level whatever you had bought before.
function S.Ensure(prof)
    local cp = SW.CharProf(prof)
    if not (cp.has and SW.Plan.RouteIfReady(prof)) then return cp.journey end
    local target = SW.Target(prof)
    local j = cp.journey
    -- a plan saved before `had` existed held only what was still to buy: take the route's cost now,
    -- and keep what has been spent
    if j and j.to == target and j.had then return j end
    local short, total = S.ToBuy(prof)
    cp.journey = { from = SW.Prof.Rank(prof), to = target, plan = total, had = total - short,
                   spent = (j and j.to == target and j.spent) or 0, at = time() }
    return cp.journey
end

--- Forget the journey and start one from here.
function S.Reset(prof)
    SW.CharProf(prof).journey = nil
    S.Ensure(prof)
    if SW.RefreshWindow then SW.RefreshWindow() end
end

SW.On("PLAYER_MONEY", function()
    local now = GetMoney()
    local before = lastMoney
    lastMoney = now
    if not before or now >= before or not ShopOpen() then return end
    -- What was paid earlier and matched nothing has had its WINDOW: it is not part of this payment. It
    -- used to wait here - a repair stayed "unmatched" for as long as the merchant was open, and the first
    -- route material bought afterwards was booked with the repair on top (5g for one Coarse Thread).
    if GetTime() - paid.at > WINDOW then paid.amount = 0 end
    paid.amount = paid.amount + (before - now)
    paid.at = GetTime()
    LookInBags()
    Match()
end)

SW.On("BAG_UPDATE_DELAYED", function()
    if not ShopOpen() then return end
    LookInBags()
    Match()
end)

-- A shop opening is where counting starts: what is in the bags now is not a purchase.
local function Opened()
    lastMoney = GetMoney()
    wipe(recent)
    wipe(base)
    LookInBags()
end
SW.On("MERCHANT_SHOW", Opened)
SW.On("AUCTION_HOUSE_SHOW", Opened)

-- Auction purchases name their item when they are made; the goods may go to the mailbox.
local function Bought(id)
    if id then
        recent[id] = GetTime()
        Match()
    end
end
SW.Listen("LOGIN", function()
    lastMoney = GetMoney()
    local AH = C_AuctionHouse
    if AH and AH.ConfirmCommoditiesPurchase then
        pcall(hooksecurefunc, AH, "ConfirmCommoditiesPurchase", function(itemID) Bought(itemID) end)
    end
    if AH and AH.PlaceBid then
        pcall(hooksecurefunc, AH, "PlaceBid", function(auctionID)
            local info = AH.GetAuctionInfoByID and AH.GetAuctionInfoByID(auctionID)
            Bought(info and info.itemKey and info.itemKey.itemID)
        end)
    end
    if PlaceAuctionBid and GetAuctionItemInfo then
        pcall(hooksecurefunc, "PlaceAuctionBid", function(kind, index)
            Bought((select(17, GetAuctionItemInfo(kind, index))))
        end)
    end
end)
