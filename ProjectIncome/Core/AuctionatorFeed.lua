-- Project Income - the hourly SoulLink prices in Auctionator.
-- WoW SoulLink writes Blizzard's snapshot of your auction house into ProjectIncomeMarket every hour, but
-- Auctionator only learns a price when you scan at the auction house, so its tooltip line can be days old
-- while the snapshot is an hour old. After login each new snapshot goes into Auctionator's price database the
-- way its own scan would put it there: the lowest unit price and the quantity up, as today's price. Its
-- tooltip, its price history and every addon that asks it for a price then see it.
-- Auctionator has no API for writing prices. Auctionator.Database:SetPrice is what its own scans call; if a
-- later Auctionator drops it, nothing is written.
local ADDON, SW = ...
local Feed = {}
SW.AuctionatorFeed = Feed

local FRESH = 6 * 3600       -- a snapshot older than this stays out (the same line Prices.lua draws)
-- `updated` is when SoulLink wrote the file; Blizzard's snapshot behind it can be up to an hour older.
local SNAPSHOT_LAG = 3600
local BATCH = 400            -- prices written per frame
local START_DELAY = 25       -- seconds after login: after the market probe (Prices.lua, 20s) has read Auctionator

local function API()
    local A = _G.Auctionator
    if not (A and A.State and A.State.Loaded and A.State.CurrentRealm and A.Constants and A.Constants.SCAN_DAY_0) then
        return nil
    end
    if not (A.Database and A.Database.SetPrice and A.API and A.API.v1) then return nil end
    local v1 = A.API.v1
    if not (v1.GetAuctionPriceByItemID and v1.GetAuctionAgeByItemID) then return nil end
    return A
end

local function PriceOf(id)
    local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, ADDON, id)
    return ok and price or nil
end

local function SeenToday(id)
    local ok, age = pcall(Auctionator.API.v1.GetAuctionAgeByItemID, ADDON, id)
    return ok and age == 0
end

-- What we wrote into one Auctionator price database (Auctionator keeps one per realm and faction):
--   snapshot  = the feed's `updated` once all of it is in
--   prices    = { [itemID] = copper } we wrote. A price Auctionator still holds that equals ours is the
--               snapshot, not a scan of its own.
--   displaced = { [itemID] = copper } Auctionator's own price we wrote over, for the planner's materials
--               only: the market probe (Prices.lua) tells SoulLink what Auctionator itself saw, and
--               SoulLink checks every day which auction house is yours against it.
local function Mine(create)
    local A = API()
    if not A then return nil end
    local db = SW.DB()
    db.auctionatorFeed = db.auctionatorFeed or {}
    local realm = A.State.CurrentRealm
    if create and not db.auctionatorFeed[realm] then
        db.auctionatorFeed[realm] = { snapshot = 0, prices = {}, displaced = {} }
    end
    return db.auctionatorFeed[realm]
end

-- Whether Auctionator's price for an item is the one we put there. Prices.lua asks before trusting
-- Auctionator over the feed.
function Feed.IsOurs(id, price)
    local mine = Mine(false)
    return price ~= nil and mine ~= nil and mine.prices[id] == price
end

-- Auctionator's own last price for an item, given the price it holds now: that one, or where that is
-- ours, the one it had before we wrote over it (nil if it had none).
function Feed.OwnPrice(id, price)
    if not Feed.IsOurs(id, price) then return price end
    return Mine(false).displaced[id]
end

-- Auctionator files a price under the day it is set, counted from its own day 0.
local function Day(t)
    return math.floor((t - Auctionator.Constants.SCAN_DAY_0) / 86400)
end

-- Forget prices Auctionator has since replaced with a scan of its own (and what we had displaced there:
-- the scan is newer).
local function Prune(mine)
    for id, price in pairs(mine.prices) do
        if PriceOf(id) ~= price then
            mine.prices[id] = nil
            mine.displaced[id] = nil
        end
    end
end

-- Before writing over a price Auctionator found itself, keep it for the probe.
local function Displace(mine, id)
    if mine.prices[id] ~= nil or not (SW.Data.items and SW.Data.items[id]) then return end
    mine.displaced[id] = PriceOf(id)
end

-- The items to write. A visit to the auction house since the snapshot was taken may have scanned newer
-- prices: then only items Auctionator hasn't seen today, or whose price is still ours, are replaced.
local function Queue(feed, mine)
    local visited = (SW.DB().ahVisitedAt or 0) > feed.updated - SNAPSHOT_LAG
    local queue = {}
    for id, e in pairs(feed.items) do
        local lowest = e[1]
        if type(id) == "number" and lowest and lowest > 0
            and (not visited or mine.prices[id] ~= nil or not SeenToday(id)) then
            queue[#queue + 1] = id
        end
    end
    return queue
end

local function Write(feed, mine, queue)
    local nextIndex = 1
    local ticker
    ticker = C_Timer.NewTicker(0, function()
        local ok, err = pcall(function()
            for i = nextIndex, math.min(nextIndex + BATCH - 1, #queue) do
                local id = queue[i]
                local e = feed.items[id]
                Displace(mine, id)
                Auctionator.Database:SetPrice(tostring(id), e[1], e[3])
                mine.prices[id] = e[1]
            end
        end)
        nextIndex = nextIndex + BATCH
        if not ok then
            ticker:Cancel()
            SW.dbg("Auctionator prices: %s", tostring(err))
        elseif nextIndex > #queue then
            ticker:Cancel()
            mine.snapshot = feed.updated   -- only once all of it is in: a /reload halfway re-runs it
        end
    end)
end

function Feed.Run()
    if not SW.Settings().auctionatorFeed or not API() then return end
    local feed = SW.Prices.MarketFeed()
    if not feed then return end
    local now = time()
    -- Auctionator would file an older snapshot as today's price.
    if now - feed.updated > FRESH or Day(feed.updated) ~= Day(now) then return end
    local mine = Mine(true)
    if mine.snapshot == feed.updated then return end
    Prune(mine)
    local queue = Queue(feed, mine)
    if #queue == 0 then
        mine.snapshot = feed.updated
        return
    end
    Write(feed, mine, queue)
end

SW.Listen("LOGIN", function()
    C_Timer.After(START_DELAY, function()
        local ok, err = pcall(Feed.Run)
        if not ok then SW.dbg("Auctionator prices: %s", tostring(err)) end
    end)
end)

-- When the auction house was last open: Auctionator scans there, and those prices are newer than a
-- snapshot taken before them. A /reload with it open never sees it close.
local ahOpen = false
SW.On("AUCTION_HOUSE_SHOW", function() ahOpen = true end)
SW.On("AUCTION_HOUSE_CLOSED", function()
    ahOpen = false
    SW.DB().ahVisitedAt = time()
end)
SW.On("PLAYER_LOGOUT", function()
    if ahOpen then SW.DB().ahVisitedAt = time() end
end)
