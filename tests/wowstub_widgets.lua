-- The widget half of the fake WoW client (tests/wowstub.lua loads this; it is not used on its own):
-- CreateFrame, frames, textures, font strings, font objects, tooltips, animation groups, the XML templates
-- the addon names, and enough layout to answer GetWidth / GetLeft / GetStringHeight with real numbers.
--
-- WHAT IS REAL AND WHAT IS NOT
--   * Scripts are real: SetScript / HookScript / GetScript keep what they were given, Show and Hide fire
--     OnShow / OnHide down the tree, Click fires PreClick / OnClick / PostClick, SetText on an edit box
--     fires OnTextChanged, and so on. A script that throws is caught, recorded with its traceback
--     (C.errors) and does not stop its caller - which is what the client does.
--   * Layout is approximate: anchors are resolved into rectangles in UIParent units (scale is ignored),
--     and text is measured as 0.55 x font size per character with naive wrapping. Enough for code that
--     branches on "does it fit", not for pixel questions.
--   * Every method call is counted by name (C.counts). A method the stub does not know is still answered
--     - it returns nothing - and is listed in C.unknown as "Type:Method" (C.unknownWhere has the first
--     line that called it), so a call to something that may not exist in the client shows up instead of
--     passing silently: tests/smoke.lua fails on one it was not told about, because a mistyped method
--     name is a Lua error in the game. The method names the stub knows are from the retail/Classic
--     widget API; none was checked against the Forever client.
local M = {}

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local type, tostring, tonumber, select, unpack, pairs, ipairs = type, tostring, tonumber, select, unpack, pairs, ipairs
local setmetatable, rawget = setmetatable, rawget

-- First words of a method name. A key the stub does not know is answered as a method only when it starts
-- with one of these: "f.Bg" and "row.Count" must stay nil, or `if f.Bg then f.Bg:Hide() end` would blow up.
local VERBS = {}
for w in ([[Set Get Is Has Can Enable Disable Register Unregister Clear Create Hook Unhook Show Hide Start
    Stop Lock Unlock Add Remove Raise Lower Play Pause Finish Click Update Apply Reset Insert Highlight Toggle
    Scroll Num Does Should Init Layout Refresh Release Acquire Close Open Select Deselect Adjust Copy Rotate
    Abort Restart Execute Run Interrupt Cancel Fade Attach Detach Flash Advance Move Step Was Will Try Mark
    Build Load Unload Swap Collapse Expand Focus Call Trigger Generate Destroy Wrap Unwrap For Enumerate
    Force Process Transform Translate Jump Skip Capture Intersects Ignore Stretch Desaturate Calculate Keep
    Rebuild Resize Make Find Fire Use Change Append Navigate Next Previous]]):gmatch("%a+") do
    VERBS[w] = true
end

local HPART = { TOPLEFT = 0, LEFT = 0, BOTTOMLEFT = 0, TOP = 0.5, CENTER = 0.5, BOTTOM = 0.5,
                TOPRIGHT = 1, RIGHT = 1, BOTTOMRIGHT = 1 }
local VPART = { BOTTOMLEFT = 0, BOTTOM = 0, BOTTOMRIGHT = 0, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5,
                TOPLEFT = 1, TOP = 1, TOPRIGHT = 1 }

local FRAME_TYPES = {}
for w in ([[Frame Button CheckButton EditBox ScrollFrame StatusBar Slider GameTooltip Cooldown ColorSelect
    MessageFrame ScrollingMessageFrame SimpleHTML Model PlayerModel DressUpModel ModelScene CinematicModel
    Minimap MovieFrame Browser ArchaeologyDigSiteFrame QuestPOIFrame ScenarioPOIFrame TabardModel
    FogOfWarFrame UnitPositionFrame WorldFrame ItemButton Checkout OffScreenFrame]]):gmatch("%a+") do
    FRAME_TYPES[w] = true
end

-- Blizzard's font objects the addon may name, with their sizes (points).
local STANDARD_FONTS = {
    GameFontNormal = 12, GameFontNormalSmall = 10, GameFontNormalLarge = 16, GameFontNormalHuge = 20,
    GameFontNormalMed3 = 14, GameFontNormalLeft = 12, GameFontNormalTiny = 9,
    GameFontHighlight = 12, GameFontHighlightSmall = 10, GameFontHighlightLarge = 16, GameFontHighlightHuge = 20,
    GameFontHighlightMedium = 14, GameFontHighlightLeft = 12, GameFontHighlightSmallLeft = 10,
    GameFontHighlightSmallOutline = 10, GameFontHighlightExtraSmall = 9,
    GameFontDisable = 12, GameFontDisableSmall = 10, GameFontDisableLarge = 16,
    GameFontGreen = 12, GameFontGreenSmall = 10, GameFontGreenLarge = 16,
    GameFontRed = 12, GameFontRedSmall = 10, GameFontRedLarge = 16,
    GameFontWhite = 12, GameFontWhiteSmall = 10, GameFontBlack = 12, GameFontBlackSmall = 10,
    GameTooltipText = 12, GameTooltipTextSmall = 10, GameTooltipHeaderText = 14,
    NumberFontNormal = 14, NumberFontNormalSmall = 12, NumberFontNormalLarge = 16, NumberFontNormalHuge = 30,
    ChatFontNormal = 14, ChatFontSmall = 12, SystemFont_Small = 10, SystemFont_Med1 = 12, SystemFont_Med3 = 14,
    SystemFont_Large = 16, SystemFont_Shadow_Small = 10, SystemFont_Shadow_Med1 = 12, SystemFont_Shadow_Large = 16,
    QuestFont = 13, QuestFontNormalSmall = 12, QuestTitleFont = 18, SubSpellFont = 10, FriendsFont_Small = 10,
    Game11Font = 11, Game12Font = 12, Game13Font = 13, Game15Font = 15, Game18Font = 18,
    ObjectiveFont = 12, AchievementPointsFont = 13, Fancy22Font = 22, OptionsFontHighlight = 12,
}

function M.install(C)
    local G = C.G
    local counts, unknown = C.counts, C.unknown
    local W = {}                       -- what wowstub.lua gets back
    local classes = {}

    -- -----------------------------------------------------------------------
    -- Classes: a chain of method tables, ending in the catch-all
    -- -----------------------------------------------------------------------
    -- A name the stub DOES define, but on another class, is not answered either: FontString has
    -- GetStringHeight and Button has not, and the addon tells the two apart by asking exactly that
    -- (`widget.GetStringHeight and ...`, UI/Window.lua). A Button that answered would send it down a
    -- branch the game never takes; calling such a method is "attempt to call method (a nil value)" here
    -- as it is there.
    local fallbacks = {}
    local defined = {}                 -- [method name] = true once any class has it
    local function Fallback(_, key)
        if type(key) ~= "string" then return nil end
        local f = fallbacks[key]
        if f ~= nil then return f or nil end
        local verb = key:match("^(%u%l+)")
        if defined[key] or not (verb and VERBS[verb]) then
            fallbacks[key] = false
            return nil
        end
        f = function(self)
            counts[key] = (counts[key] or 0) + 1
            local s = type(self) == "table" and rawget(self, "__s")
            local label = ((s and s.type) or "?") .. ":" .. key
            if not unknown[label] then
                local info = debug.getinfo(2, "Sl")
                C.unknownWhere[label] = info and (info.short_src .. ":" .. (info.currentline or 0)) or "?"
            end
            unknown[label] = (unknown[label] or 0) + 1
        end
        fallbacks[key] = f
        return f
    end
    local ROOT = setmetatable({}, { __index = Fallback })

    local function Class(name, parent)
        local methods = setmetatable({}, { __index = parent and parent.methods or ROOT })
        local cls = { name = name, methods = methods, parent = parent }
        cls.mt = { __index = methods }
        classes[name] = cls
        return cls
    end

    -- A method, counted by name on every call.
    local function def(cls, name, fn)
        defined[name] = true
        cls.methods[name] = function(self, ...)
            counts[name] = (counts[name] or 0) + 1
            return fn(self, ...)
        end
    end
    -- Real methods the stub has nothing to do for (still counted, never listed as unknown).
    local function noop(cls, names)
        for name in names:gmatch("%S+") do def(cls, name, function() end) end
    end
    -- Plain setter / getter pairs that only have to remember what they were given.
    local function prop(cls, name, ...)
        local defaults, n = { ... }, select("#", ...)
        local key = "p_" .. name
        def(cls, "Set" .. name, function(self, ...) self.__s[key] = { n = select("#", ...), ... } end)
        def(cls, "Get" .. name, function(self)
            local v = self.__s[key]
            if v then return unpack(v, 1, v.n) end
            return unpack(defaults, 1, n)
        end)
    end

    local Region = Class("Region")
    local Texture = Class("Texture", Region)
    local FontString = Class("FontString", Region)
    local Frame = Class("Frame", Region)
    local Button = Class("Button", Frame)
    local CheckButton = Class("CheckButton", Button)
    local EditBox = Class("EditBox", Frame)
    local ScrollFrame = Class("ScrollFrame", Frame)
    local StatusBar = Class("StatusBar", Frame)
    local Slider = Class("Slider", Frame)
    local Tooltip = Class("GameTooltip", Frame)
    local Font = Class("Font")
    local AnimGroup = Class("AnimationGroup")
    local Anim = Class("Animation")

    local FRAME_CLASS = { Button = Button, CheckButton = CheckButton, EditBox = EditBox, ScrollFrame = ScrollFrame,
                          StatusBar = StatusBar, Slider = Slider, GameTooltip = Tooltip, ItemButton = Button }
    local IS_A = {        -- IsObjectType: what else each type answers to
        Button = { Frame = true }, CheckButton = { Frame = true, Button = true }, EditBox = { Frame = true },
        ScrollFrame = { Frame = true }, StatusBar = { Frame = true }, Slider = { Frame = true },
        GameTooltip = { Frame = true }, ItemButton = { Frame = true, Button = true },
        Texture = { TextureBase = true }, MaskTexture = { TextureBase = true }, Line = { TextureBase = true },
    }

    local function New(cls, objType, name, parent)
        local o = setmetatable({}, cls.mt)
        o.__s = { type = objType, name = name, parent = parent, shown = true, points = {}, scripts = {},
                  alpha = 1, scale = 1 }
        o[0] = C.userdata      -- frames carry a userdata at [0]; some libraries test for it
        C.objectSeq = (C.objectSeq or 0) + 1
        o.__s.id = C.objectSeq
        return o
    end

    local function Touch() C.layoutGen = C.layoutGen + 1 end

    -- -----------------------------------------------------------------------
    -- Scripts
    -- -----------------------------------------------------------------------
    local function Fire(o, script, ...)
        local fn = o.__s.scripts[script]
        if fn then C:safecall(script, fn, o, ...) end
    end
    W.Fire = Fire

    local function Visible(o)
        while o do
            local s = o.__s
            if not s.shown then return false end
            o = s.parent
        end
        return true
    end

    local function CascadeShow(o)
        local s = o.__s
        Fire(o, "OnShow")
        local kids = s.children
        if kids then
            for i = 1, #kids do
                local k = kids[i]
                if k and k.__s.shown then CascadeShow(k) end
            end
        end
    end
    local function CascadeHide(o)
        local s = o.__s
        local kids = s.children
        if kids then
            for i = 1, #kids do
                local k = kids[i]
                if k and k.__s.shown then CascadeHide(k) end
            end
        end
        Fire(o, "OnHide")
    end

    local function SetShown(o, shown)
        local s = o.__s
        shown = shown and true or false
        if s.shown == shown then return end
        local parentVisible = (not s.parent) or Visible(s.parent)
        s.shown = shown
        if not s.isFrame or not parentVisible then return end
        if shown then CascadeShow(o) else CascadeHide(o) end
    end

    def(Region, "SetScript", function(self, name, fn)
        if fn ~= nil and type(fn) ~= "function" then
            error(("%s:SetScript(%q): a function or nil expected, got %s"):format(self.__s.type, tostring(name), type(fn)), 3)
        end
        local s = self.__s
        s.scripts[name] = fn
        if name == "OnUpdate" then C.updaters[self] = fn and true or nil end
        if name == "OnSizeChanged" then C.sizeWatch[self] = fn and true or nil end
    end)
    def(Region, "GetScript", function(self, name) return self.__s.scripts[name] end)
    def(Region, "HasScript", function() return true end)
    def(Region, "HookScript", function(self, name, fn)
        if type(fn) ~= "function" then error("HookScript: a function expected", 3) end
        local s = self.__s
        local old = s.scripts[name]
        if old then
            s.scripts[name] = function(...) old(...) return fn(...) end
        else
            s.scripts[name] = fn
        end
        if name == "OnUpdate" then C.updaters[self] = true end
        if name == "OnSizeChanged" then C.sizeWatch[self] = true end
    end)

    -- -----------------------------------------------------------------------
    -- Identity and tree
    -- -----------------------------------------------------------------------
    def(Region, "GetName", function(self) return self.__s.name end)
    def(Region, "GetDebugName", function(self) return self.__s.name or (self.__s.type .. " (unnamed)") end)
    def(Region, "GetObjectType", function(self) return self.__s.type end)
    def(Region, "IsObjectType", function(self, t)
        local mine = self.__s.type
        if mine == t or t == "Region" or t == "ScriptRegion" or t == "Object" or t == "FrameScriptObject" then return true end
        return (IS_A[mine] and IS_A[mine][t]) or false
    end)
    def(Region, "GetParent", function(self) return self.__s.parent end)
    def(Region, "IsForbidden", function() return false end)
    def(Region, "IsProtected", function() return false, false end)
    def(Region, "CanChangeProtectedState", function() return true end)
    def(Region, "IsAnchoringRestricted", function() return false end)

    local function Detach(o)
        local p = o.__s.parent
        if not p then return end
        local list = o.__s.isFrame and p.__s.children or p.__s.regions
        for i = #(list or {}), 1, -1 do
            if list[i] == o then table.remove(list, i) end
        end
    end
    local function Attach(o, parent)
        o.__s.parent = parent
        if not parent then return end
        local ps = parent.__s
        if o.__s.isFrame then
            ps.children = ps.children or {}
            ps.children[#ps.children + 1] = o
        else
            ps.regions = ps.regions or {}
            ps.regions[#ps.regions + 1] = o
        end
    end
    def(Region, "SetParent", function(self, parent)
        if type(parent) == "string" then parent = G[parent] end
        if parent == self.__s.parent then return end
        local was = Visible(self)
        Detach(self)
        Attach(self, parent)
        Touch()
        local now = Visible(self)
        if self.__s.isFrame and was ~= now then
            if now then CascadeShow(self) else CascadeHide(self) end
        end
    end)

    -- -----------------------------------------------------------------------
    -- Visibility
    -- -----------------------------------------------------------------------
    def(Region, "Show", function(self) SetShown(self, true) end)
    def(Region, "Hide", function(self) SetShown(self, false) end)
    def(Region, "SetShown", function(self, shown) SetShown(self, shown) end)
    def(Region, "IsShown", function(self) return self.__s.shown end)
    def(Region, "IsVisible", function(self) return Visible(self) end)
    def(Region, "SetAlpha", function(self, a) self.__s.alpha = tonumber(a) or 1 end)
    def(Region, "GetAlpha", function(self) return self.__s.alpha end)
    def(Region, "GetEffectiveAlpha", function(self)
        local a, o = 1, self
        while o do a = a * (o.__s.alpha or 1); o = o.__s.parent end
        return a
    end)
    def(Region, "SetScale", function(self, v) self.__s.scale = tonumber(v) or 1; Touch() end)
    def(Region, "GetScale", function(self) return self.__s.scale end)
    def(Region, "GetEffectiveScale", function(self)
        local v, o = 1, self
        while o do v = v * (o.__s.scale or 1); o = o.__s.parent end
        return v
    end)
    def(Region, "IsMouseOver", function(self) return C.mouseFocus == self end)
    def(Region, "IsMouseMotionFocus", function(self) return C.mouseFocus == self end)

    -- -----------------------------------------------------------------------
    -- Layout
    -- -----------------------------------------------------------------------
    local Measure       -- font strings: width, height of the text (defined with FontString)

    -- left, bottom, width, height. Left and bottom are nil while the anchors do not pin the region down.
    local function Rect(o)
        local s = o.__s
        if s.fixed then return 0, 0, s.w, s.h end
        if s.rectGen == C.layoutGen then return s.rl, s.rb, s.rw, s.rh end
        if s.resolving then return nil, nil, s.w or 0, s.h or 0 end      -- an anchor loop
        s.resolving = true
        local xl, xc, xr, yb, yc, yt
        local pts = s.points
        for i = 1, #pts do
            local p = pts[i]
            local rl, rb, rw, rh
            if p.rel == false then
                rl, rb, rw, rh = 0, 0, C.screenW, C.screenH
            elseif p.rel.__s then
                rl, rb, rw, rh = Rect(p.rel)
            end
            if rl and rb then
                local x = rl + rw * (HPART[p.relPoint] or 0.5) + p.x
                local y = rb + rh * (VPART[p.relPoint] or 0.5) + p.y
                local hp, vp = HPART[p.point], VPART[p.point]
                if hp == 0 then xl = xl or x elseif hp == 1 then xr = xr or x else xc = xc or x end
                if vp == 0 then yb = yb or y elseif vp == 1 then yt = yt or y else yc = yc or y end
            end
        end
        local w, h, l, b
        local ew, eh = s.w, s.h
        if xl and xr then
            w, l = xr - xl, xl
        else
            if ew and ew > 0 then w = ew elseif s.isText then w = (Measure(o, nil)) else w = 0 end
            if xl then l = xl elseif xr then l = xr - w elseif xc then l = xc - w / 2 end
        end
        if yb and yt then
            h, b = yt - yb, yb
        else
            if eh and eh > 0 then
                h = eh
            elseif s.isText then
                local _, th = Measure(o, ((xl and xr) or (ew and ew > 0)) and w or nil)
                h = th
            else
                h = 0
            end
            if yb then b = yb elseif yt then b = yt - h elseif yc then b = yc - h / 2 end
        end
        if w < 0 then w = 0 end
        if h < 0 then h = 0 end
        if not (l and b) then l, b = nil, nil end
        s.resolving = nil
        s.rectGen, s.rl, s.rb, s.rw, s.rh = C.layoutGen, l, b, w, h
        return l, b, w, h
    end
    W.Rect = Rect

    local function SizeChanged(o)
        if not C.sizeWatch[o] then return end
        local s = o.__s
        local _, _, w, h = Rect(o)
        if s.lastW ~= w or s.lastH ~= h then
            s.lastW, s.lastH = w, h
            Fire(o, "OnSizeChanged", w, h)
        end
    end
    W.SizeChanged = SizeChanged

    def(Region, "SetPoint", function(self, point, ...)
        if type(point) ~= "string" or not HPART[point] then
            error(("%s:SetPoint(): unknown point %s"):format(self.__s.type, tostring(point)), 3)
        end
        local n = select("#", ...)
        local a, b, c, d = ...
        local rel, relPoint, x, y
        if n == 0 then
            rel = nil
        elseif type(a) == "number" then                    -- (point, x, y)
            x, y = a, b
        else
            rel = a
            if n >= 1 and a == nil then rel = false end     -- an explicit nil: the screen
            if type(b) == "string" then                     -- (point, rel, relPoint [, x, y])
                relPoint, x, y = b, c, d
            else                                            -- (point, rel [, x, y])
                x, y = b, c
            end
        end
        if type(rel) == "string" then
            local named = G[rel]
            if not named then error(("SetPoint: no frame named %q"):format(rel), 3) end
            rel = named
        end
        local s = self.__s
        if rel == nil then rel = s.parent or false end
        if rel == self then error("SetPoint: a region cannot be anchored to itself", 3) end
        if rel ~= false and not (type(rel) == "table" and rel.__s) then
            error(("%s:SetPoint(%s): the relative frame is not a region (%s)"):format(s.type, point, type(rel)), 3)
        end
        relPoint = relPoint or point
        if not HPART[relPoint] then error(("SetPoint: unknown relative point %s"):format(tostring(relPoint)), 3) end
        local entry = { point = point, rel = rel, relPoint = relPoint, x = tonumber(x) or 0, y = tonumber(y) or 0 }
        local pts = s.points
        for i = 1, #pts do
            if pts[i].point == point then pts[i] = entry; Touch(); return end
        end
        pts[#pts + 1] = entry
        Touch()
    end)
    def(Region, "SetAllPoints", function(self, rel)
        if type(rel) == "string" then rel = G[rel] end
        local s = self.__s
        if rel == nil or rel == true then rel = s.parent or false end
        s.points = { { point = "TOPLEFT", rel = rel, relPoint = "TOPLEFT", x = 0, y = 0 },
                     { point = "BOTTOMRIGHT", rel = rel, relPoint = "BOTTOMRIGHT", x = 0, y = 0 } }
        Touch()
    end)
    def(Region, "ClearAllPoints", function(self) self.__s.points = {}; Touch() end)
    def(Region, "ClearPoint", function(self, point)
        local pts = self.__s.points
        for i = #pts, 1, -1 do if pts[i].point == point then table.remove(pts, i) end end
        Touch()
    end)
    def(Region, "GetNumPoints", function(self) return #self.__s.points end)
    def(Region, "GetPoint", function(self, i)
        local p = self.__s.points[i or 1]
        if not p then return nil end
        return p.point, p.rel or nil, p.relPoint, p.x, p.y
    end)
    def(Region, "GetPointByName", function(self, point)
        for _, p in ipairs(self.__s.points) do
            if p.point == point then return p.point, p.rel or nil, p.relPoint, p.x, p.y end
        end
    end)
    def(Region, "SetSize", function(self, w, h)
        local s = self.__s
        s.w, s.h = tonumber(w) or 0, tonumber(h) or 0
        Touch()
        SizeChanged(self)
    end)
    def(Region, "SetWidth", function(self, w) self.__s.w = tonumber(w) or 0; Touch(); SizeChanged(self) end)
    def(Region, "SetHeight", function(self, h) self.__s.h = tonumber(h) or 0; Touch(); SizeChanged(self) end)
    def(Region, "GetWidth", function(self) local _, _, w = Rect(self) return w end)
    def(Region, "GetHeight", function(self) local _, _, _, h = Rect(self) return h end)
    def(Region, "GetSize", function(self) local _, _, w, h = Rect(self) return w, h end)
    def(Region, "GetLeft", function(self) return (Rect(self)) end)
    def(Region, "GetBottom", function(self) local _, b = Rect(self) return b end)
    def(Region, "GetRight", function(self) local l, _, w = Rect(self) return l and l + w or nil end)
    def(Region, "GetTop", function(self) local _, b, _, h = Rect(self) return b and b + h or nil end)
    def(Region, "GetCenter", function(self)
        local l, b, w, h = Rect(self)
        if not l then return nil end
        return l + w / 2, b + h / 2
    end)
    def(Region, "GetRect", function(self)
        local l, b, w, h = Rect(self)
        if not l then return nil end
        return l, b, w, h
    end)
    def(Region, "GetScaledRect", function(self)
        local l, b, w, h = Rect(self)
        if not l then return nil end
        return l, b, w, h
    end)
    def(Region, "IsRectValid", function(self) return (Rect(self)) ~= nil end)
    def(Region, "IsObjectLoaded", function() return true end)

    prop(Region, "DrawLayer", "ARTWORK", 0)
    prop(Region, "VertexColor", 1, 1, 1, 1)
    noop(Region, [[SetIgnoreParentAlpha SetIgnoreParentScale SetPassThroughButtons SetMouseClickEnabled
        SetMouseMotionEnabled SetPropagateMouseClicks SetPropagateMouseMotion StopAnimating SetCollapsesLayout
        AdjustPointsOffset SetAlphaFromBoolean SetVertexColorFromBoolean SetShownFromBoolean]])
    def(Region, "EnableMouse", function(self, on) self.__s.mouse = on and true or false end)
    def(Region, "IsMouseEnabled", function(self) return self.__s.mouse or false end)
    def(Region, "IsMouseClickEnabled", function(self) return self.__s.mouse or false end)
    def(Region, "IsMouseMotionEnabled", function(self) return self.__s.mouse or false end)

    -- -----------------------------------------------------------------------
    -- Animation groups: Play marks it playing and OnFinished arrives when its animations are over
    -- -----------------------------------------------------------------------
    def(Region, "CreateAnimationGroup", function(self, name)
        local g = setmetatable({}, AnimGroup.mt)
        g.__s = { type = "AnimationGroup", name = name, parent = self, scripts = {}, anims = {} }
        self.__s.animGroups = self.__s.animGroups or {}
        table.insert(self.__s.animGroups, g)
        if type(name) == "string" then G[name] = g end
        return g
    end)
    def(Region, "GetAnimationGroups", function(self) return unpack(self.__s.animGroups or {}) end)
    for _, cls in ipairs({ AnimGroup, Anim }) do
        def(cls, "SetScript", function(self, name, fn) self.__s.scripts[name] = fn end)
        def(cls, "GetScript", function(self, name) return self.__s.scripts[name] end)
        def(cls, "HookScript", function(self, name, fn)
            local old = self.__s.scripts[name]
            self.__s.scripts[name] = old and function(...) old(...) return fn(...) end or fn
        end)
        def(cls, "GetParent", function(self) return self.__s.parent end)
        def(cls, "GetName", function(self) return self.__s.name end)
        def(cls, "GetObjectType", function(self) return self.__s.type end)
        def(cls, "IsObjectType", function(self, t) return t == self.__s.type end)
    end
    def(AnimGroup, "CreateAnimation", function(self, kind, name)
        local a = setmetatable({}, Anim.mt)
        a.__s = { type = kind or "Animation", name = name, parent = self, scripts = {}, duration = 0, delay = 0 }
        table.insert(self.__s.anims, a)
        return a
    end)
    def(AnimGroup, "GetAnimations", function(self) return unpack(self.__s.anims) end)
    def(AnimGroup, "Play", function(self)
        local s = self.__s
        if s.playing then return end
        s.playing, s.done = true, false
        s.token = (s.token or 0) + 1
        local token, total = s.token, 0
        for _, a in ipairs(s.anims) do total = max(total, (a.__s.delay or 0) + (a.__s.duration or 0)) end
        Fire(self, "OnPlay")
        if s.looping and s.looping ~= "NONE" then return end
        C:timer(total, function()
            if s.playing and s.token == token then
                s.playing, s.done = false, true
                Fire(self, "OnFinished", false)
            end
        end)
    end)
    def(AnimGroup, "Stop", function(self)
        local s = self.__s
        if not s.playing then return end
        s.playing = false
        Fire(self, "OnStop", true)
    end)
    def(AnimGroup, "Finish", function(self) self.__s.looping = "NONE" end)
    def(AnimGroup, "Pause", function(self) self.__s.playing = false end)
    def(AnimGroup, "IsPlaying", function(self) return self.__s.playing or false end)
    def(AnimGroup, "IsDone", function(self) return self.__s.done or false end)
    def(AnimGroup, "IsPaused", function() return false end)
    def(AnimGroup, "SetLooping", function(self, v) self.__s.looping = v end)
    def(AnimGroup, "GetLooping", function(self) return self.__s.looping or "NONE" end)
    noop(AnimGroup, "SetToFinalAlpha Restart SetPlaying RemoveAnimations")
    def(Anim, "SetDuration", function(self, v) self.__s.duration = tonumber(v) or 0 end)
    def(Anim, "GetDuration", function(self) return self.__s.duration end)
    def(Anim, "SetStartDelay", function(self, v) self.__s.delay = tonumber(v) or 0 end)
    def(Anim, "GetStartDelay", function(self) return self.__s.delay end)
    def(Anim, "IsPlaying", function(self) return self.__s.parent.__s.playing or false end)
    noop(Anim, [[SetOrder SetFromAlpha SetToAlpha SetSmoothing SetOffset SetScale SetScaleFrom SetScaleTo
        SetChange SetTarget SetChildKey SetTargetKey SetEndDelay SetDegrees SetRadians SetOrigin Play Stop
        SetFromScale SetToScale]])

    -- -----------------------------------------------------------------------
    -- Font objects
    -- -----------------------------------------------------------------------
    def(Font, "GetName", function(self) return self.__s.name end)
    def(Font, "GetObjectType", function() return "Font" end)
    def(Font, "IsObjectType", function(_, t) return t == "Font" or t == "FontInstance" end)
    def(Font, "SetFont", function(self, file, size, flags)
        local s = self.__s
        s.file, s.size, s.flags = file, tonumber(size) or s.size, flags or ""
        Touch()
        return true
    end)
    def(Font, "GetFont", function(self) return self.__s.file, self.__s.size, self.__s.flags end)
    def(Font, "SetFontObject", function(self, other)
        if type(other) == "string" then other = G[other] end
        if other and other.__s then
            local s, o = self.__s, other.__s
            s.file, s.size, s.flags = o.file, o.size, o.flags
        end
    end)
    def(Font, "CopyFontObject", function(self, other) return self:SetFontObject(other) end)
    def(Font, "GetFontObject", function(self) return self end)
    prop(Font, "TextColor", 1, 1, 1, 1)
    prop(Font, "ShadowColor", 0, 0, 0, 1)
    prop(Font, "ShadowOffset", 0, 0)
    prop(Font, "Spacing", 0)
    prop(Font, "JustifyH", "LEFT")
    prop(Font, "JustifyV", "MIDDLE")
    prop(Font, "IndentedWordWrap", false)
    noop(Font, "SetFontHeight")
    def(Font, "GetFontHeight", function(self) return self.__s.size end)

    local function NewFont(name, size)
        local f = setmetatable({}, Font.mt)
        f.__s = { type = "Font", name = name, file = "Fonts\\FRIZQT__.TTF", size = size or 12, flags = "" }
        if type(name) == "string" then G[name] = f end
        return f
    end
    for name, size in pairs(STANDARD_FONTS) do NewFont(name, size) end
    G.CreateFont = function(name)
        counts.CreateFont = (counts.CreateFont or 0) + 1
        if type(name) == "string" and type(G[name]) == "table" and G[name].__s and G[name].__s.type == "Font" then
            return G[name]          -- the client hands back the font of that name when there is one
        end
        return NewFont(name, 12)
    end

    -- -----------------------------------------------------------------------
    -- Textures
    -- -----------------------------------------------------------------------
    def(Texture, "SetTexture", function(self, tex) local s = self.__s; s.texture, s.atlas, s.color = tex, nil, nil; return true end)
    def(Texture, "GetTexture", function(self) return self.__s.texture end)
    def(Texture, "GetTextureFilePath", function(self) return self.__s.texture end)
    def(Texture, "GetTextureFileID", function(self) return type(self.__s.texture) == "number" and self.__s.texture or nil end)
    def(Texture, "SetAtlas", function(self, atlas) local s = self.__s; s.atlas, s.texture = atlas, nil; return true end)
    def(Texture, "GetAtlas", function(self) return self.__s.atlas end)
    def(Texture, "SetColorTexture", function(self, r, g, b, a)
        if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
            error("Texture:SetColorTexture(r, g, b [, a]): numbers expected", 3)
        end
        local s = self.__s
        s.color, s.texture, s.atlas = { r, g, b, a or 1 }, nil, nil
    end)
    prop(Texture, "TexCoord", 0, 0, 0, 1, 1, 0, 1, 1)
    prop(Texture, "BlendMode", "DISABLE")
    prop(Texture, "Rotation", 0)
    prop(Texture, "Desaturation", 0)
    def(Texture, "SetDesaturated", function(self, on) self.__s.desat = on and true or false end)
    def(Texture, "IsDesaturated", function(self) return self.__s.desat or false end)
    noop(Texture, [[SetGradient SetGradientAlpha SetMask AddMaskTexture RemoveMaskTexture SetHorizTile SetVertTile
        SetSnapToPixelGrid SetTexelSnappingBias SetNonBlocking SetTextureSliceMargins SetTextureSliceMode
        ClearTextureSlice SetBlockingLoadsRequested SetStartPoint SetEndPoint SetThickness SetColorTexture_
        ResetTexCoord SetSpriteSheetCell]])

    local function NewRegion(cls, kind, parent, name, layer, sublevel)
        local o = New(cls, kind, name, nil)
        Attach(o, parent)
        o.__s.p_DrawLayer = { n = 2, layer or "ARTWORK", sublevel or 0 }
        if type(name) == "string" then G[name] = o end
        return o
    end

    -- -----------------------------------------------------------------------
    -- Font strings
    -- -----------------------------------------------------------------------
    -- The text as it is drawn: colour codes gone, a texture or atlas escape as one wide character.
    local function Plain(text)
        if not text:find("|", 1, true) then return text end
        text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        text = text:gsub("|T.-|t", "MM"):gsub("|A.-|a", "MM")
        text = text:gsub("|H.-|h(.-)|h", "%1"):gsub("|n", "\n"):gsub("||", "|")
        return text
    end
    local function Chars(s)
        local _, n = s:gsub("[^\128-\191]", "")
        return n
    end
    local function FontSize(s)
        if s.fontSize then return s.fontSize end
        local fo = s.fontObject
        return (fo and fo.__s.size) or 12
    end
    -- width and height of a font string's text; wrapWidth is the width it has to fit in, when there is one
    function Measure(o, wrapWidth)
        local s = o.__s
        local text = s.text
        if not text or text == "" then return 0, 0 end
        local m = s.measured
        if not m then
            m = {}
            local plain = Plain(text)
            for line in (plain .. "\n"):gmatch("(.-)\n") do m[#m + 1] = Chars(line) end
            s.measured = m
        end
        local size = FontSize(s)
        local per = size * 0.55
        local widest, lines = 0, 0
        local wrap = s.wordWrap ~= false and wrapWidth and wrapWidth > 0
        for i = 1, #m do
            local w = m[i] * per
            if wrap and w > wrapWidth then
                lines = lines + ceil(w / wrapWidth)
                widest = max(widest, wrapWidth)
            else
                lines = lines + 1
                widest = max(widest, w)
            end
        end
        if s.maxLines and s.maxLines > 0 and lines > s.maxLines then lines = s.maxLines end
        local spacing = (s.p_Spacing and s.p_Spacing[1]) or 0
        return widest, lines * size + (lines - 1) * spacing, lines
    end
    local function WrapWidth(o)
        local s = o.__s
        if s.w and s.w > 0 then return s.w end
        local hasL, hasR
        for _, p in ipairs(s.points) do
            local hp = HPART[p.point]
            if hp == 0 then hasL = true elseif hp == 1 then hasR = true end
        end
        if hasL and hasR then local _, _, w = Rect(o) return w end
        return nil
    end
    local function SetTextRaw(o, text)
        local s = o.__s
        if text ~= nil then text = tostring(text) end
        if s.text == text then return end
        s.text, s.measured = text, nil
        Touch()
    end
    W.SetTextRaw = SetTextRaw

    def(FontString, "SetText", function(self, text) SetTextRaw(self, text) end)
    def(FontString, "SetFormattedText", function(self, fmt, ...) SetTextRaw(self, fmt:format(...)) end)
    def(FontString, "SetTextToFit", function(self, text) SetTextRaw(self, text) end)
    def(FontString, "GetText", function(self) return self.__s.text end)
    def(FontString, "SetFont", function(self, file, size, flags)
        local s = self.__s
        s.fontFile, s.fontSize, s.fontFlags = file, tonumber(size), flags or ""
        Touch()
        return true
    end)
    def(FontString, "GetFont", function(self)
        local s = self.__s
        local fo = s.fontObject
        return s.fontFile or (fo and fo.__s.file) or "Fonts\\FRIZQT__.TTF", FontSize(s), s.fontFlags or ""
    end)
    def(FontString, "SetFontObject", function(self, font)
        if type(font) == "string" then
            local named = G[font]
            if not (type(named) == "table" and named.__s and named.__s.type == "Font") then
                error(("FontString:SetFontObject(): no font object named %q"):format(font), 3)
            end
            font = named
        end
        local s = self.__s
        s.fontObject, s.fontFile, s.fontSize = font, nil, nil
        Touch()
    end)
    def(FontString, "GetFontObject", function(self) return self.__s.fontObject end)
    def(FontString, "SetWordWrap", function(self, on) self.__s.wordWrap = on and true or false; Touch() end)
    def(FontString, "CanWordWrap", function(self) return self.__s.wordWrap ~= false end)
    def(FontString, "SetNonSpaceWrap", function() end)
    def(FontString, "SetMaxLines", function(self, n) self.__s.maxLines = tonumber(n) or 0; Touch() end)
    def(FontString, "GetMaxLines", function(self) return self.__s.maxLines or 0 end)
    def(FontString, "GetStringWidth", function(self) return (Measure(self, WrapWidth(self))) end)
    def(FontString, "GetUnboundedStringWidth", function(self) return (Measure(self, nil)) end)
    def(FontString, "GetWrappedWidth", function(self) return (Measure(self, WrapWidth(self))) end)
    def(FontString, "GetStringHeight", function(self) local _, h = Measure(self, WrapWidth(self)) return h end)
    def(FontString, "GetLineHeight", function(self) return FontSize(self.__s) end)
    def(FontString, "GetNumLines", function(self) local _, _, n = Measure(self, WrapWidth(self)) return n or 0 end)
    def(FontString, "IsTruncated", function(self)
        local s = self.__s
        local limit = WrapWidth(self)
        if not limit then return false end
        if s.wordWrap ~= false and not (s.maxLines and s.maxLines > 0) then return false end
        return (Measure(self, nil)) > limit * max(1, s.maxLines or 1)
    end)
    prop(FontString, "TextColor", 1, 1, 1, 1)
    prop(FontString, "ShadowColor", 0, 0, 0, 1)
    prop(FontString, "ShadowOffset", 0, 0)
    prop(FontString, "Spacing", 0)
    prop(FontString, "JustifyH", "CENTER")
    prop(FontString, "JustifyV", "MIDDLE")
    prop(FontString, "IndentedWordWrap", false)
    prop(FontString, "TextScale", 1)
    prop(FontString, "Rotation", 0)
    noop(FontString, "SetAlphaGradient SetFixedColor SetTextHeight SetWidthToFit")

    local function NewFontString(parent, name, layer, inherits)
        local fs = NewRegion(FontString, "FontString", parent, name, layer or "ARTWORK")
        fs.__s.isText = true
        if inherits then
            local font = type(inherits) == "string" and G[inherits] or inherits
            if not (type(font) == "table" and font.__s and font.__s.type == "Font") then
                error(("CreateFontString: no font object named %q"):format(tostring(inherits)), 3)
            end
            fs.__s.fontObject = font
        end
        return fs
    end

    -- -----------------------------------------------------------------------
    -- Frames
    -- -----------------------------------------------------------------------
    def(Frame, "CreateTexture", function(self, name, layer, _, sublevel)
        return NewRegion(Texture, "Texture", self, name, layer, sublevel)
    end)
    def(Frame, "CreateMaskTexture", function(self, name, layer) return NewRegion(Texture, "MaskTexture", self, name, layer) end)
    def(Frame, "CreateLine", function(self, name, layer) return NewRegion(Texture, "Line", self, name, layer) end)
    def(Frame, "CreateFontString", function(self, name, layer, inherits) return NewFontString(self, name, layer, inherits) end)
    def(Frame, "GetChildren", function(self) return unpack(self.__s.children or {}) end)
    def(Frame, "GetNumChildren", function(self) return #(self.__s.children or {}) end)
    def(Frame, "GetRegions", function(self) return unpack(self.__s.regions or {}) end)
    def(Frame, "GetNumRegions", function(self) return #(self.__s.regions or {}) end)

    def(Frame, "RegisterEvent", function(self, event)
        if type(event) ~= "string" then error("Frame:RegisterEvent(): an event name expected", 3) end
        return C.registerEvent(self, event)
    end)
    def(Frame, "RegisterUnitEvent", function(self, event, ...)
        C.registerEvent(self, event, { ... })
        return true
    end)
    def(Frame, "UnregisterEvent", function(self, event) C.unregisterEvent(self, event) end)
    def(Frame, "UnregisterAllEvents", function(self) C.unregisterEvent(self, nil) end)
    def(Frame, "IsEventRegistered", function(self, event) return C.isRegistered(self, event) end)
    def(Frame, "RegisterAllEvents", function(self) C.registerEvent(self, "*") end)
    noop(Frame, "RegisterEventCallback UnregisterEventCallback")

    prop(Frame, "FrameStrata", "MEDIUM")
    prop(Frame, "ID", 0)
    def(Frame, "SetFrameLevel", function(self, n) self.__s.level = tonumber(n) or 0 end)
    def(Frame, "GetFrameLevel", function(self)
        local s = self.__s
        if s.level then return s.level end
        local depth, o = 0, s.parent
        while o do depth = depth + 1; o = o.__s.parent end
        return depth
    end)
    def(Frame, "SetAttribute", function(self, key, value)
        local s = self.__s
        s.attributes = s.attributes or {}
        s.attributes[key] = value
        Fire(self, "OnAttributeChanged", key, value)
    end)
    def(Frame, "GetAttribute", function(self, key) return self.__s.attributes and self.__s.attributes[key] end)
    for _, flag in ipairs({ "Movable", "Resizable", "Toplevel", "ClampedToScreen", "UserPlaced", "MouseWheelEnabled" }) do
        local key = "f_" .. flag
        local setter = (flag == "MouseWheelEnabled") and "EnableMouseWheel" or ("Set" .. flag)
        def(Frame, setter, function(self, on) self.__s[key] = on and true or false end)
        def(Frame, "Is" .. flag, function(self) return self.__s[key] or false end)
    end
    def(Frame, "StartMoving", function(self) self.__s.moving = true end)
    def(Frame, "StartSizing", function(self) self.__s.sizing = true end)
    def(Frame, "StopMovingOrSizing", function(self) self.__s.moving, self.__s.sizing = nil, nil end)
    def(Frame, "Raise", function(self) self.__s.raised = (self.__s.raised or 0) + 1 end)
    def(Frame, "Lower", function() end)
    prop(Frame, "ClampRectInsets", 0, 0, 0, 0)
    prop(Frame, "ResizeBounds", 0, 0, 0, 0)
    prop(Frame, "HitRectInsets", 0, 0, 0, 0)
    prop(Frame, "Backdrop")
    prop(Frame, "BackdropColor", 1, 1, 1, 1)
    prop(Frame, "BackdropBorderColor", 1, 1, 1, 1)
    noop(Frame, [[SetMinResize SetMaxResize RegisterForDrag EnableKeyboard SetPropagateKeyboardInput
        SetFixedFrameStrata SetFixedFrameLevel SetClipsChildren SetFlattensRenderLayers SetDontSavePosition
        EnableGamePadButton EnableGamePadStick SetHyperlinksEnabled SetIsFrameBuffer ApplyBackdrop
        ClearBackdrop SetBackdropInfo SetupTextureCoordinates SetDepth SetResizeBounds_ SetWindow
        InterceptStartDrag ExecuteAttribute RotateTextures SetDrawLayerEnabled SetFrameBuffer
        SetToplevel_ AbortDrag SetHighlightLocked]])
    def(Frame, "IsKeyboardEnabled", function() return false end)
    def(Frame, "DoesClipChildren", function() return false end)
    def(Frame, "GetFrameBuffer", function() return nil end)

    -- -----------------------------------------------------------------------
    -- Buttons
    -- -----------------------------------------------------------------------
    local function ButtonText(self, create)
        local s = self.__s
        if not s.fontString and create then
            s.fontString = NewFontString(self, nil, "ARTWORK")
            s.fontString.__s.points = { { point = "CENTER", rel = self, relPoint = "CENTER", x = 0, y = 0 } }
            if s.normalFont then s.fontString.__s.fontObject = s.normalFont end
        end
        return s.fontString
    end
    def(Button, "SetText", function(self, text) SetTextRaw(ButtonText(self, true), text) end)
    def(Button, "SetFormattedText", function(self, fmt, ...) SetTextRaw(ButtonText(self, true), fmt:format(...)) end)
    def(Button, "GetText", function(self) local fs = ButtonText(self) return fs and fs.__s.text or nil end)
    def(Button, "GetFontString", function(self) return ButtonText(self, true) end)
    def(Button, "SetFontString", function(self, fs) self.__s.fontString = fs end)
    def(Button, "GetTextWidth", function(self) local fs = ButtonText(self) return fs and (Measure(fs, nil)) or 0 end)
    def(Button, "GetTextHeight", function(self) local fs = ButtonText(self) if not fs then return 0 end local _, h = Measure(fs, nil) return h end)
    local function FontArg(font)
        if type(font) == "string" then font = G[font] end
        return font
    end
    def(Button, "SetNormalFontObject", function(self, font)
        local s = self.__s
        s.normalFont = FontArg(font)
        if s.fontString then s.fontString.__s.fontObject = s.normalFont; Touch() end
    end)
    def(Button, "GetNormalFontObject", function(self) return self.__s.normalFont end)
    def(Button, "SetHighlightFontObject", function(self, font) self.__s.highlightFont = FontArg(font) end)
    def(Button, "GetHighlightFontObject", function(self) return self.__s.highlightFont end)
    def(Button, "SetDisabledFontObject", function(self, font) self.__s.disabledFont = FontArg(font) end)
    def(Button, "GetDisabledFontObject", function(self) return self.__s.disabledFont end)
    for _, which in ipairs({ "Normal", "Pushed", "Highlight", "Disabled", "Checked", "DisabledChecked" }) do
        local key = "tex" .. which
        def(Button, "Set" .. which .. "Texture", function(self, tex)
            local s = self.__s
            if type(tex) == "table" and tex.__s then
                s[key] = tex
            else
                if not s[key] then s[key] = NewRegion(Texture, "Texture", self, nil, "ARTWORK") end
                s[key].__s.texture = tex
            end
        end)
        def(Button, "Set" .. which .. "Atlas", function(self, atlas)
            local s = self.__s
            if not s[key] then s[key] = NewRegion(Texture, "Texture", self, nil, "ARTWORK") end
            s[key].__s.atlas = atlas
        end)
        def(Button, "Get" .. which .. "Texture", function(self) return self.__s[key] end)
        def(Button, "Clear" .. which .. "Texture", function(self) self.__s[key] = nil end)
    end
    local function SetEnabled(self, on)
        local s = self.__s
        on = on and true or false
        if (s.disabled ~= true) == on then return end
        s.disabled = not on
        Fire(self, on and "OnEnable" or "OnDisable")
    end
    def(Button, "Enable", function(self) SetEnabled(self, true) end)
    def(Button, "Disable", function(self) SetEnabled(self, false) end)
    def(Button, "SetEnabled", function(self, on) SetEnabled(self, on) end)
    def(Button, "IsEnabled", function(self) return self.__s.disabled ~= true end)
    def(Button, "Click", function(self, button, down)
        if self.__s.disabled then return end
        button = button or "LeftButton"
        Fire(self, "PreClick", button, down or false)
        Fire(self, "OnClick", button, down or false)
        Fire(self, "PostClick", button, down or false)
    end)
    def(Button, "RegisterForClicks", function(self, ...) self.__s.clicks = { ... } end)
    def(Button, "LockHighlight", function(self) self.__s.highlightLocked = true end)
    def(Button, "UnlockHighlight", function(self) self.__s.highlightLocked = nil end)
    prop(Button, "PushedTextOffset", 0, 0)
    prop(Button, "ButtonState", "NORMAL")
    noop(Button, "SetMotionScriptsWhileDisabled RegisterForMouse SetHighlightAtlas_")
    def(Button, "GetMotionScriptsWhileDisabled", function() return false end)

    def(CheckButton, "SetChecked", function(self, on) self.__s.checked = on and true or false end)
    def(CheckButton, "GetChecked", function(self) return self.__s.checked or false end)
    -- a real click on a check button flips it before OnClick reads it
    def(CheckButton, "Click", function(self, button, down)
        if self.__s.disabled then return end
        self.__s.checked = not self.__s.checked
        button = button or "LeftButton"
        Fire(self, "PreClick", button, down or false)
        Fire(self, "OnClick", button, down or false)
        Fire(self, "PostClick", button, down or false)
    end)

    -- -----------------------------------------------------------------------
    -- Edit boxes
    -- -----------------------------------------------------------------------
    local function EditSet(self, text, user)
        local s = self.__s
        text = tostring(text == nil and "" or text)
        if s.numeric then text = text:gsub("[^%d]", "") end
        if s.maxLetters and s.maxLetters > 0 and #text > s.maxLetters then text = text:sub(1, s.maxLetters) end
        if s.text == text then return end
        s.text = text
        Fire(self, "OnTextChanged", user and true or false)
    end
    W.EditSet = EditSet
    def(EditBox, "SetText", function(self, text) EditSet(self, text, false) end)
    def(EditBox, "GetText", function(self) return self.__s.text or "" end)
    def(EditBox, "SetNumber", function(self, n) EditSet(self, tostring(n), false) end)
    def(EditBox, "GetNumber", function(self) return tonumber(self.__s.text) or 0 end)
    def(EditBox, "Insert", function(self, text) EditSet(self, (self.__s.text or "") .. tostring(text), false) end)
    def(EditBox, "GetNumLetters", function(self) return #(self.__s.text or "") end)
    def(EditBox, "SetFocus", function(self)
        if C.focus == self then return end
        if C.focus then C.focus:ClearFocus() end
        C.focus = self
        Fire(self, "OnEditFocusGained")
    end)
    def(EditBox, "ClearFocus", function(self)
        if C.focus ~= self then return end
        C.focus = nil
        Fire(self, "OnEditFocusLost")
    end)
    def(EditBox, "HasFocus", function(self) return C.focus == self end)
    def(EditBox, "SetNumeric", function(self, on) self.__s.numeric = on and true or false end)
    def(EditBox, "IsNumeric", function(self) return self.__s.numeric or false end)
    def(EditBox, "SetMaxLetters", function(self, n) self.__s.maxLetters = tonumber(n) or 0 end)
    def(EditBox, "GetMaxLetters", function(self) return self.__s.maxLetters or 0 end)
    def(EditBox, "SetAutoFocus", function(self, on) self.__s.autoFocus = on and true or false end)
    def(EditBox, "IsAutoFocus", function(self) return self.__s.autoFocus or false end)
    def(EditBox, "SetEnabled", function(self, on) self.__s.disabled = not on end)
    def(EditBox, "Enable", function(self) self.__s.disabled = false end)
    def(EditBox, "Disable", function(self) self.__s.disabled = true end)
    def(EditBox, "IsEnabled", function(self) return self.__s.disabled ~= true end)
    def(EditBox, "SetFontObject", function(self, font) self.__s.fontObject = FontArg(font) end)
    def(EditBox, "GetFontObject", function(self) return self.__s.fontObject end)
    def(EditBox, "SetFont", function(self, file, size, flags) self.__s.font = { file, size, flags } return true end)
    def(EditBox, "GetFont", function(self) local f = self.__s.font or {} return f[1] or "Fonts\\FRIZQT__.TTF", f[2] or 12, f[3] or "" end)
    prop(EditBox, "TextColor", 1, 1, 1, 1)
    prop(EditBox, "TextInsets", 0, 0, 0, 0)
    prop(EditBox, "JustifyH", "LEFT")
    prop(EditBox, "JustifyV", "MIDDLE")
    prop(EditBox, "CursorPosition", 0)
    prop(EditBox, "HistoryLines", 0)
    prop(EditBox, "ShadowColor", 0, 0, 0, 1)
    prop(EditBox, "ShadowOffset", 0, 0)
    prop(EditBox, "Spacing", 0)
    noop(EditBox, [[HighlightText SetMultiLine SetAltArrowKeyMode SetBlinkSpeed AddHistoryLine ClearHistory
        SetCountInvisibleLetters SetPassword SetMaxBytes ToggleInputLanguage SetSecurityDisablePaste
        SetSecurityDisableSetText SetSecureText SetVisibleTextByteLimit ResetInputMode]])
    def(EditBox, "IsMultiLine", function() return false end)

    -- -----------------------------------------------------------------------
    -- Scroll frames, status bars, sliders
    -- -----------------------------------------------------------------------
    def(ScrollFrame, "SetScrollChild", function(self, child)
        self.__s.scrollChild = child
        if child and child.__s.parent ~= self then
            Detach(child)
            Attach(child, self)
        end
        if child and #child.__s.points == 0 then
            child.__s.points = { { point = "TOPLEFT", rel = self, relPoint = "TOPLEFT", x = 0, y = 0 } }
        end
        Touch()
    end)
    def(ScrollFrame, "GetScrollChild", function(self) return self.__s.scrollChild end)
    def(ScrollFrame, "SetVerticalScroll", function(self, v)
        v = tonumber(v) or 0
        if self.__s.vscroll == v then return end
        self.__s.vscroll = v
        Fire(self, "OnVerticalScroll", v)
    end)
    def(ScrollFrame, "GetVerticalScroll", function(self) return self.__s.vscroll or 0 end)
    def(ScrollFrame, "GetVerticalScrollRange", function(self)
        local child = self.__s.scrollChild
        if not child then return 0 end
        local _, _, _, ch = Rect(child)
        local _, _, _, h = Rect(self)
        return max(0, ch - h)
    end)
    def(ScrollFrame, "SetHorizontalScroll", function(self, v) self.__s.hscroll = tonumber(v) or 0 end)
    def(ScrollFrame, "GetHorizontalScroll", function(self) return self.__s.hscroll or 0 end)
    def(ScrollFrame, "GetHorizontalScrollRange", function() return 0 end)
    noop(ScrollFrame, "UpdateScrollChildRect")

    for _, cls in ipairs({ StatusBar, Slider }) do
        def(cls, "SetMinMaxValues", function(self, lo, hi) self.__s.lo, self.__s.hi = tonumber(lo) or 0, tonumber(hi) or 0 end)
        def(cls, "GetMinMaxValues", function(self) return self.__s.lo or 0, self.__s.hi or 1 end)
        def(cls, "SetValue", function(self, v)
            v = tonumber(v) or 0
            if self.__s.value == v then return end
            self.__s.value = v
            Fire(self, "OnValueChanged", v, false)
        end)
        def(cls, "GetValue", function(self) return self.__s.value or 0 end)
        prop(cls, "Orientation", "HORIZONTAL")
    end
    def(StatusBar, "SetStatusBarTexture", function(self, tex)
        local s = self.__s
        if type(tex) == "table" and tex.__s then s.barTexture = tex return end
        if not s.barTexture then s.barTexture = NewRegion(Texture, "Texture", self, nil, "ARTWORK") end
        s.barTexture.__s.texture = tex
    end)
    def(StatusBar, "GetStatusBarTexture", function(self) return self.__s.barTexture end)
    prop(StatusBar, "StatusBarColor", 1, 1, 1, 1)
    noop(StatusBar, "SetReverseFill SetFillStyle SetRotatesTexture SetStatusBarDesaturated SetStatusBarAtlas")
    prop(Slider, "ValueStep", 1)
    prop(Slider, "StepsPerPage", 1)
    def(Slider, "SetThumbTexture", function(self, tex)
        local s = self.__s
        if not s.thumb then s.thumb = NewRegion(Texture, "Texture", self, nil, "ARTWORK") end
        s.thumb.__s.texture = tex
    end)
    def(Slider, "GetThumbTexture", function(self) return self.__s.thumb end)
    def(Slider, "SetEnabled", function(self, on) self.__s.disabled = not on end)
    def(Slider, "Enable", function(self) self.__s.disabled = false end)
    def(Slider, "Disable", function(self) self.__s.disabled = true end)
    def(Slider, "IsEnabled", function(self) return self.__s.disabled ~= true end)
    noop(Slider, "SetObeyStepOnDrag")

    -- -----------------------------------------------------------------------
    -- Tooltips: the lines are kept (tip.__s.lines), so a test can read what a hover wrote
    -- -----------------------------------------------------------------------
    local function TipClear(self)
        local s = self.__s
        s.lines, s.item, s.spell = {}, nil, nil
    end
    local function TipLine(self, left, right)
        local s = self.__s
        s.lines = s.lines or {}
        s.lines[#s.lines + 1] = { left = left ~= nil and tostring(left) or nil, right = right ~= nil and tostring(right) or nil }
    end
    def(Tooltip, "SetOwner", function(self, owner, anchor)
        if not (type(owner) == "table" and owner.__s) then
            error("GameTooltip:SetOwner(): the owner is not a frame", 3)
        end
        TipClear(self)
        self.__s.owner, self.__s.anchor = owner, anchor
        SetShown(self, true)
    end)
    def(Tooltip, "GetOwner", function(self) return self.__s.owner end)
    def(Tooltip, "IsOwned", function(self, frame) return self.__s.owner == frame end)
    def(Tooltip, "ClearLines", function(self) TipClear(self) end)
    def(Tooltip, "NumLines", function(self) return #(self.__s.lines or {}) end)
    def(Tooltip, "AddLine", function(self, text) TipLine(self, text) end)
    def(Tooltip, "AddDoubleLine", function(self, left, right) TipLine(self, left, right) end)
    def(Tooltip, "SetText", function(self, text) TipClear(self); TipLine(self, text) end)
    def(Tooltip, "AppendText", function(self, text)
        local lines = self.__s.lines or {}
        if lines[#lines] then lines[#lines].left = (lines[#lines].left or "") .. tostring(text) end
    end)
    def(Tooltip, "Hide", function(self)
        self.__s.owner = nil
        SetShown(self, false)
        Fire(self, "OnTooltipCleared")
    end)
    local function TipItem(self, id)
        TipClear(self)
        id = tonumber(id)
        self.__s.item = id
        TipLine(self, C.itemName and C.itemName(id) or ("item " .. tostring(id)))
        SetShown(self, true)
        if C.tooltipPostCall then C.tooltipPostCall(self, "Item", { id = id, type = 0 }) end
    end
    local function TipSpell(self, id)
        TipClear(self)
        id = tonumber(id)
        self.__s.spell = id
        TipLine(self, C.spellName and C.spellName(id) or ("spell " .. tostring(id)))
        SetShown(self, true)
        if C.tooltipPostCall then C.tooltipPostCall(self, "Spell", { id = id, type = 1 }) end
    end
    def(Tooltip, "SetItemByID", TipItem)
    def(Tooltip, "SetSpellByID", TipSpell)
    def(Tooltip, "SetHyperlink", function(self, link)
        local kind, id = tostring(link):match("(%a+):(%d+)")
        if kind == "item" then TipItem(self, id) elseif kind == "spell" or kind == "enchant" then TipSpell(self, id)
        else TipClear(self); TipLine(self, tostring(link)); SetShown(self, true) end
    end)
    def(Tooltip, "GetItem", function(self)
        local id = self.__s.item
        if not id then return nil end
        return C.itemName and C.itemName(id), C.itemLink and C.itemLink(id), id
    end)
    def(Tooltip, "GetSpell", function(self)
        local id = self.__s.spell
        if not id then return nil end
        return C.spellName and C.spellName(id), id
    end)
    def(Tooltip, "GetUnit", function() return nil end)
    prop(Tooltip, "MinimumWidth", 0)
    prop(Tooltip, "Padding", 0, 0, 0, 0)
    prop(Tooltip, "AnchorType", "ANCHOR_NONE")
    noop(Tooltip, [[AddTexture FadeOut SetBagItem SetInventoryItem SetMerchantItem SetUnit SetAction
        SetTradeSkillItem SetRecipeResultItem SetRecipeReagentItem SetCurrencyByID SetQuestItem SetLootItem
        SetOwnedItemByID SetItemKey SetToyByItemID AddAtlas SetCustomLineSpacing SetShrinkToFitWrapped
        ProcessInfo ClearHandlerInfo SetWorldCursor SetText_ SetBackdropStyle AddSpellByID SetTrainerService]])

    -- -----------------------------------------------------------------------
    -- Templates: the child keys and scripts the XML would have given the frame
    -- -----------------------------------------------------------------------
    local CreateFrame
    local function Tex(f, key, layer)
        local t = NewRegion(Texture, "Texture", f, nil, layer or "BACKGROUND")
        if key then f[key] = t end
        return t
    end
    local TEMPLATES = {}
    local function ButtonArt(f)
        f:SetNormalTexture("Interface\\Buttons\\UI-Panel-Button-Up")
        f:SetPushedTexture("Interface\\Buttons\\UI-Panel-Button-Down")
        f:SetHighlightTexture("Interface\\Buttons\\UI-Panel-Button-Highlight")
        f:SetDisabledTexture("Interface\\Buttons\\UI-Panel-Button-Disabled")
    end
    TEMPLATES.BackdropTemplate = function() end
    TEMPLATES.SecureActionButtonTemplate = function(f) f.__s.secure = true end
    TEMPLATES.SecureHandlerBaseTemplate = function() end
    TEMPLATES.GameTooltipTemplate = function(f) f.__s.shown = false; f.__s.lines = {} end
    TEMPLATES.UIPanelCloseButtonNoScripts = function(f) f:SetSize(24, 24); ButtonArt(f) end
    TEMPLATES.UIPanelCloseButton = function(f)
        f:SetSize(24, 24)
        ButtonArt(f)
        f:SetScript("OnClick", G.UIPanelCloseButton_OnClick)
    end
    TEMPLATES.UIPanelButtonTemplate = function(f)
        f:SetSize(40, 22)
        f.Left, f.Middle, f.Right = Tex(f), Tex(f), Tex(f)
        f.Text = f:GetFontString()
        f:SetNormalFontObject("GameFontNormal")
        f:SetHighlightFontObject("GameFontHighlight")
        f:SetDisabledFontObject("GameFontDisable")
    end
    TEMPLATES.UIPanelButtonNoTooltipTemplate = TEMPLATES.UIPanelButtonTemplate
    TEMPLATES.UICheckButtonTemplate = function(f)
        f:SetSize(32, 32)
        ButtonArt(f)
        f:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
        f.Text = NewFontString(f, nil, "ARTWORK", "GameFontNormalSmall")
        f.Text:SetPoint("LEFT", f, "RIGHT", 0, 1)
        f.text = f.Text
    end
    TEMPLATES.InputBoxTemplate = function(f)
        f.Left, f.Middle, f.Right = Tex(f), Tex(f), Tex(f)
        f.__s.autoFocus = true
        f.__s.fontObject = G.ChatFontNormal
    end
    TEMPLATES.UIPanelScrollFrameTemplate = function(f)
        local bar = CreateFrame("Slider", nil, f)
        bar:SetWidth(16)
        bar:SetPoint("TOPLEFT", f, "TOPRIGHT", 6, -16)
        bar:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 6, 16)
        bar.ScrollUpButton = CreateFrame("Button", nil, bar)
        bar.ScrollDownButton = CreateFrame("Button", nil, bar)
        f.ScrollBar = bar
    end
    TEMPLATES.ScrollFrameTemplate = function(f)
        local bar = CreateFrame("Frame", nil, f)        -- the modern MinimalScrollBar is an EventFrame
        bar:SetWidth(8)
        bar:SetPoint("TOPLEFT", f, "TOPRIGHT", 6, 0)
        bar:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 6, 0)
        bar.Track, bar.Back, bar.Forward = CreateFrame("Frame", nil, bar), CreateFrame("Button", nil, bar), CreateFrame("Button", nil, bar)
        f.ScrollBar = bar
    end
    -- The bronze frame of the Options window: a NineSlice with the title in it, a background and an X.
    TEMPLATES.SettingsFrameTemplate = function(f)
        local nine = CreateFrame("Frame", nil, f)
        nine:SetAllPoints(f)
        for _ = 1, 8 do Tex(nine, nil, "BORDER") end
        nine.Text = NewFontString(nine, nil, "OVERLAY", "GameFontNormal")
        nine.Text:SetPoint("TOP", nine, "TOP", 0, -5)
        f.NineSlice = nine
        f.Bg = Tex(f, nil, "BACKGROUND")
        f.Bg:SetAllPoints(f)
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
        f.ClosePanelButton = close
    end
    TEMPLATES.ButtonFrameTemplate = TEMPLATES.SettingsFrameTemplate
    TEMPLATES.PortraitFrameTemplate = TEMPLATES.SettingsFrameTemplate
    TEMPLATES.BasicFrameTemplate = function(f)
        f.TitleText = NewFontString(f, nil, "OVERLAY", "GameFontNormal")
        f.Bg = Tex(f)
        f.CloseButton = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    end
    TEMPLATES.BasicFrameTemplateWithInset = TEMPLATES.BasicFrameTemplate
    -- A side tab of the profession window (Blizzard_Professions). Its OnClick is a METHOD on the tab, which
    -- is what the addon has to replace to keep Blizzard's handler off its own frame.
    TEMPLATES.ProfessionsFrameRightTabTemplateWrapper = function(f)
        f:SetSize(32, 32)
        f.Icon = Tex(f, nil, "ARTWORK")
        f.Icon:SetAllPoints(f)
        f.OnClick = function(self) self.__s.blizzardOnClick = (self.__s.blizzardOnClick or 0) + 1 end
    end

    -- The stub's own frames (template children, UIParent, the Blizzard windows of wowstub_api.lua) come
    -- from here and are not counted: C.counts.CreateFrame is what the ADDON asked for (G.CreateFrame below).
    function CreateFrame(frameType, name, parent, template, id, level)
        level = level or 2
        if type(frameType) ~= "string" or not FRAME_TYPES[frameType] then
            error(("CreateFrame: Unknown frame type '%s'"):format(tostring(frameType)), level)
        end
        if type(parent) == "string" then
            local named = G[parent]
            if not named then error(("CreateFrame: no parent frame named %q"):format(parent), level) end
            parent = named
        end
        if parent ~= nil and not (type(parent) == "table" and parent.__s) then
            error("CreateFrame: the parent is not a frame", level)
        end
        local applied = {}
        if template ~= nil then
            if type(template) ~= "string" then error("CreateFrame: the template must be a string", level) end
            for t in template:gmatch("[^,%s]+") do
                if not TEMPLATES[t] then
                    error(("CreateFrame: Couldn't find inherited node: %s"):format(t), level)
                end
                applied[#applied + 1] = t
            end
        end
        if type(name) == "string" and parent then
            name = name:gsub("%$parent", parent.__s.name or "")
        end
        local f = New(FRAME_CLASS[frameType] or Frame, frameType, type(name) == "string" and name or nil, nil)
        f.__s.isFrame = true
        f.__s.templates = template
        Attach(f, parent)
        if id then f.__s.p_ID = { n = 1, id } end
        C.frames[#C.frames + 1] = f
        C.byType[frameType] = (C.byType[frameType] or 0) + 1
        for _, t in ipairs(applied) do TEMPLATES[t](f) end
        if f.__s.name then G[f.__s.name] = f end
        return f
    end
    G.CreateFrame = function(frameType, name, parent, template, id)
        counts.CreateFrame = (counts.CreateFrame or 0) + 1
        local f = CreateFrame(frameType, name, parent, template, id, 3)     -- 3: an error names the addon's line
        return f
    end
    W.CreateFrame = CreateFrame          -- uncounted, for the stub's own frames
    W.TEMPLATES = TEMPLATES
    W.classes = classes
    W.NewFont = NewFont

    -- -----------------------------------------------------------------------
    -- The frames every UI has
    -- -----------------------------------------------------------------------
    G.UIPanelCloseButton_OnClick = function(self)
        local parent = self:GetParent()
        if parent then parent:Hide() end
    end
    local ui = CreateFrame("Frame", "UIParent")
    ui.__s.fixed, ui.__s.w, ui.__s.h = true, C.screenW, C.screenH
    local world = CreateFrame("Frame", "WorldFrame")
    world.__s.fixed, world.__s.w, world.__s.h = true, C.screenW, C.screenH
    local mini = CreateFrame("Frame", "Minimap", ui)
    mini:SetSize(140, 140)
    mini:SetPoint("TOPRIGHT", ui, "TOPRIGHT", -20, -20)
    CreateFrame("Frame", "MinimapCluster", ui)
    CreateFrame("GameTooltip", "GameTooltip", ui, "GameTooltipTemplate")
    CreateFrame("GameTooltip", "ItemRefTooltip", ui, "GameTooltipTemplate")
    local errors = CreateFrame("MessageFrame", "UIErrorsFrame", ui)
    errors.AddMessage = function(_, text) C.uiErrors[#C.uiErrors + 1] = tostring(text) end
    local chat = CreateFrame("ScrollingMessageFrame", "ChatFrame1", ui)
    chat.AddMessage = function(_, text) C.chat[#C.chat + 1] = tostring(text) end
    G.DEFAULT_CHAT_FRAME = chat

    return W
end

return M
